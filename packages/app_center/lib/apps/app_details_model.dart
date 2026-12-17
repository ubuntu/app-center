import 'package:app_center/apps/app_details_entry.dart';
import 'package:app_center/apps/app_details_policy.dart';
import 'package:app_center/apps/app_details_state.dart';
import 'package:app_center/apps/package_details_backend.dart';
import 'package:app_center/apps/package_operation_coordinator.dart';
import 'package:app_center/mapping/package_source_descriptor.dart';
import 'package:app_center/providers/error_stream_provider.dart';
import 'package:app_center/providers/uninstall_check_provider.dart';
import 'package:app_center/ratings/ratings_model.dart';
import 'package:app_center/system_kind/system_kind.dart';
import 'package:collection/collection.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:ubuntu_service/ubuntu_service.dart';

part 'app_details_model.g.dart';

/// Read-only ratings summary of a snap.
@riverpod
AsyncValue<RatingsSummary?> appDetailsRatings(Ref ref, String snapName) =>
    mapAsyncValue(
      ref.watch(ratingsModelProvider(snapName)),
      (data) => data.rating == null
          ? null
          : RatingsSummary(
              band: data.rating!.ratingsBand,
              totalVotes: data.rating!.totalVotes,
            ),
    );

/// Format-agnostic ViewModel of the unified app details page.
@riverpod
class AppDetailsModel extends _$AppDetailsModel {
  static const _policy = AppDetailsPolicy();

  @override
  AsyncValue<AppDetailsViewState> build(AppDetailsEntry entry) {
    final last = stateOrNull?.value;
    if (!entry.isValid) {
      return AsyncError(InvalidAppDetailsEntry(entry), StackTrace.current);
    }

    final resolved = ref.watch(appDetailsIdentityProvider(entry));
    if (resolved.hasError && !resolved.hasValue) {
      return AsyncError(
        resolved.error!,
        resolved.stackTrace ?? StackTrace.empty,
      );
    }
    final known = ref.read(knownAppIdentitiesProvider)[entry.sourceKey];
    final result = resolved.value;
    // A failed lookup is no proof that previously found sources are gone.
    final identity = result != null && result.discoveryFailed && known != null
        ? known.copyWith(discoveryFailed: true)
        : result ?? known ?? entry.provisionalIdentity;
    final identityPending =
        !resolved.hasValue && known == null && entry is! IdentityEntry;
    final keys = identity.sourceKeys;
    if (keys.isEmpty) {
      return AsyncError(InvalidAppDetailsEntry(entry), StackTrace.current);
    }

    final backends = ref.watch(packageDetailsBackendsProvider);
    final snapshots = <SourceKey, AsyncValue<PackageSourceSnapshot>>{
      for (final key in keys)
        if (backends[key.format] case final backend?)
          key: ref.watch(backend.snapshot(key)),
    };
    final operations = ref.watch(packageOperationCoordinatorProvider);
    final checkingUninstall = ref.watch(uninstallCheckProvider);
    // The lookup may still find a counterpart that exists.
    if (!identityPending &&
        snapshots.isNotEmpty &&
        snapshots.values.every((s) => s.error is PackageSourceNotFound)) {
      return AsyncError(AppNotFound(entry), StackTrace.current);
    }
    final snapKey = keys.firstWhereOrNull(
      (key) => key.format == PackageFormat.snap,
    );
    final ratings = snapKey == null
        ? null
        : ref.watch(appDetailsRatingsProvider(snapKey.id));

    // Publish nothing until every source reports, to avoid a default flash.
    final settled = snapshots.values.every((s) => s.hasValue || s.hasError);
    if (!settled && last == null) {
      return const AsyncLoading();
    }

    final composition = _policy.compose(
      AppDetailsPolicyInput(
        identity: identity,
        snapshots: snapshots,
        operations: operations,
        ratings: ratings,
        acknowledgedIssues: last?.acknowledgedIssues ?? const {},
        checkingUninstall: checkingUninstall,
        identityPending: identityPending,
        systemKind: getService<SystemKind>(),
      ),
    );
    return AsyncData(composition.state);
  }

  /// Runs the action rendered with [actionId], if it is still valid.
  ///
  /// [confirmUninstall] is asked, with the names of other packages an uninstall
  /// would also remove, when there are any; declining, or not providing it,
  /// skips the uninstall.
  Future<CommandReceipt> execute(
    ActionId actionId, {
    Future<bool> Function(List<String> dependents)? confirmUninstall,
  }) async {
    final (binding, rejection) = _bindingOf(actionId);
    if (binding == null) return rejection!;

    final coordinator = ref.read(packageOperationCoordinatorProvider.notifier);
    switch (binding.kind) {
      case ActionKind.open:
        final backend = ref.read(
          packageDetailsBackendsProvider,
        )[binding.source.format];
        try {
          await backend?.open(ref, binding.source);
          return const CommandReceipt.completed();
        } on Exception {
          return const CommandReceipt.rejected(CommandRejection.failed);
        }
      case ActionKind.cancel:
        final id = binding.operationId!;
        return await coordinator.cancel(id)
            ? CommandReceipt.accepted(id)
            : const CommandReceipt.rejected(CommandRejection.failed);
      case ActionKind.install:
      case ActionKind.update:
      case ActionKind.uninstall:
      case ActionKind.switchChannel:
        final (request, failure) = await _prepare(
          binding,
          confirmUninstall: confirmUninstall,
        );
        return request == null ? failure! : coordinator.accept(request);
    }
  }

  /// Runs [actionIds] one after the other.
  ///
  /// Every action is validated, and its uninstall confirmed, before anything
  /// starts. The sequence is then handed to the coordinator, which locks every
  /// source of the identity, waits for each operation to finish and stops at
  /// the first one that fails or is cancelled. Because the coordinator outlives
  /// the page, leaving it does not abort the remaining operations.
  /// Used to uninstall both package formats of an app.
  Future<CommandReceipt> executeSeveral(
    List<ActionId> actionIds, {
    Future<bool> Function(List<String> dependents)? confirmUninstall,
  }) async {
    if (actionIds.length <= 1) {
      return actionIds.isEmpty
          ? const CommandReceipt.completed()
          : execute(actionIds.single, confirmUninstall: confirmUninstall);
    }

    final requests = <OperationRequest>[];
    for (final id in actionIds) {
      // The page may have been left while dependents were being confirmed.
      if (!ref.mounted) {
        return const CommandReceipt.rejected(CommandRejection.failed);
      }
      final (binding, rejection) = _bindingOf(id);
      if (binding == null) return rejection!;
      if (binding.command == null) {
        return const CommandReceipt.rejected(CommandRejection.staleAction);
      }
      final (request, failure) = await _prepare(
        binding,
        confirmUninstall: confirmUninstall,
      );
      if (request == null) return failure!;
      requests.add(request);
    }
    if (!ref.mounted) {
      return const CommandReceipt.rejected(CommandRejection.failed);
    }
    return ref
        .read(packageOperationCoordinatorProvider.notifier)
        .acceptSequence(requests);
  }

  /// The binding of [actionId], or the reason it cannot be run.
  (ActionBinding?, CommandReceipt?) _bindingOf(ActionId actionId) {
    final view = state.value;
    if (view != null && !view.decided) {
      return (null, const CommandReceipt.rejected(CommandRejection.busy));
    }
    final binding = view?.bindings[actionId];
    if (binding == null) {
      return (
        null,
        const CommandReceipt.rejected(CommandRejection.staleAction),
      );
    }
    if (binding.disabledReason != null) {
      return (
        null,
        CommandReceipt.rejected(
          binding.disabledReason == DisabledReason.busy
              ? CommandRejection.busy
              : CommandRejection.disabled,
        ),
      );
    }
    return (binding, null);
  }

  /// Builds the coordinator request of a mutating [binding], after checking
  /// what an uninstall would also remove.
  ///
  /// The model may be disposed while the dependents are listed or confirmed,
  /// so everything it needs is read first and [Ref.mounted] is checked after
  /// each await.
  Future<(OperationRequest?, CommandReceipt?)> _prepare(
    ActionBinding binding, {
    Future<bool> Function(List<String> dependents)? confirmUninstall,
  }) async {
    const failed = CommandReceipt.rejected(CommandRejection.failed);
    final request = OperationRequest(
      source: binding.source,
      command: binding.command!,
      targetLabel: binding.targetLabel,
      targetCandidate: binding.targetCandidate,
      lockKeys: _lockKeys(),
    );
    if (binding.kind != ActionKind.uninstall) return (request, null);

    final check = ref.read(uninstallCheckProvider.notifier);
    if (!check.begin()) {
      return (null, const CommandReceipt.rejected(CommandRejection.busy));
    }
    try {
      final backend = ref.read(
        packageDetailsBackendsProvider,
      )[binding.source.format];
      final List<String> dependents;
      try {
        dependents =
            await backend?.listDependents(ref, binding.source) ??
            const <String>[];
      } on Exception catch (error) {
        if (!ref.mounted) return (null, failed);
        ref.read(errorStreamControllerProvider).add(error);
        return (null, failed);
      }
      if (!ref.mounted) return (null, failed);
      if (dependents.isNotEmpty &&
          !(await confirmUninstall?.call(dependents) ?? false)) {
        return (null, const CommandReceipt.completed());
      }
      if (!ref.mounted) return (null, failed);
    } finally {
      check.end();
    }
    return (request, null);
  }

  Future<void> cancel(OperationId operationId) async {
    await ref
        .read(packageOperationCoordinatorProvider.notifier)
        .cancel(operationId);
  }

  /// Re-reads authoritative state of every idle source.
  Future<void> refresh() async {
    final identity = state.value?.identity;
    if (identity == null) {
      ref.invalidate(appDetailsIdentityProvider(entry));
      return;
    }
    if (ref
        .read(packageOperationCoordinatorProvider.notifier)
        .isLocked(_lockKeys())) {
      return;
    }
    await Future.wait(identity.sourceKeys.map(_reconcile));
  }

  Future<void> retry(IssueId issueId) async {
    final value = issueId.value;
    if (value == 'discovery') {
      ref.invalidate(appDetailsIdentityProvider(entry));
    } else if (value == 'ratings') {
      final snapKey = state.value?.identity?.sourceKeys.firstWhereOrNull(
        (key) => key.format == PackageFormat.snap,
      );
      if (snapKey != null) ref.invalidate(ratingsModelProvider(snapKey.id));
    } else if (value.startsWith('source:')) {
      final key = state.value?.identity?.sourceKeys.firstWhereOrNull(
        (key) => 'source:${key.value}' == value,
      );
      if (key != null) await _reconcile(key);
    }
  }

  void acknowledge(IssueId issueId) {
    final view = state.value;
    if (view == null) return;
    final operationId = view.operationIssues[issueId];
    if (operationId != null) {
      ref
          .read(packageOperationCoordinatorProvider.notifier)
          .acknowledge(operationId);
      return;
    }
    if (view.acknowledgedIssues.contains(issueId)) return;
    state = AsyncData(
      view.copyWith(acknowledgedIssues: {...view.acknowledgedIssues, issueId}),
    );
    ref.invalidateSelf();
  }

  Future<void> _reconcile(SourceKey key) async {
    final backend = ref.read(packageDetailsBackendsProvider)[key.format];
    try {
      await backend?.reconcile(ref, key);
    } on Exception {
      // Failure surfaces as a source issue through the watched snapshot.
    }
  }

  Set<String> _lockKeys() => {
    for (final source
        in state.value?.identity?.identity.sources ??
            const <PackageSourceDescriptor>[])
      if (SourceKey.fromDescriptor(source) case final key?) ...[
        key.value,
        if (source.format == PackageFormat.deb)
          'deb-package:${source.packageName ?? source.packageId}',
      ],
  };
}
