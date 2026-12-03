import 'package:app_center/apps/app_details_entry.dart';
import 'package:app_center/apps/app_details_policy.dart';
import 'package:app_center/apps/app_details_state.dart';
import 'package:app_center/apps/package_details_backend.dart';
import 'package:app_center/apps/package_operation_coordinator.dart';
import 'package:app_center/mapping/package_source_descriptor.dart';
import 'package:app_center/providers/error_stream_provider.dart';
import 'package:app_center/providers/uninstall_check_provider.dart';
import 'package:app_center/ratings/ratings_model.dart';
import 'package:collection/collection.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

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
    final view = state.value;
    if (view != null && !view.decided) {
      return const CommandReceipt.rejected(CommandRejection.busy);
    }
    final binding = view?.bindings[actionId];
    if (binding == null) {
      return const CommandReceipt.rejected(CommandRejection.staleAction);
    }
    if (binding.disabledReason != null) {
      return CommandReceipt.rejected(
        binding.disabledReason == DisabledReason.busy
            ? CommandRejection.busy
            : CommandRejection.disabled,
      );
    }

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
        if (binding.kind == ActionKind.uninstall) {
          final check = ref.read(uninstallCheckProvider.notifier);
          if (!check.begin()) {
            return const CommandReceipt.rejected(CommandRejection.busy);
          }
          try {
            final List<String> dependents;
            try {
              dependents =
                  await ref
                      .read(
                        packageDetailsBackendsProvider,
                      )[binding.source.format]
                      ?.listDependents(ref, binding.source) ??
                  const <String>[];
            } on Exception catch (error) {
              ref.read(errorStreamControllerProvider).add(error);
              return const CommandReceipt.rejected(CommandRejection.failed);
            }
            if (dependents.isNotEmpty &&
                !(await confirmUninstall?.call(dependents) ?? false)) {
              return const CommandReceipt.completed();
            }
          } finally {
            check.end();
          }
        }
        return coordinator.accept(
          OperationRequest(
            source: binding.source,
            command: binding.command!,
            targetLabel: binding.targetLabel,
            targetCandidate: binding.targetCandidate,
            lockKeys: _lockKeys(),
          ),
        );
    }
  }

  /// Runs [actionIds] one after the other, waiting for each to finish.
  ///
  /// The coordinator locks every source of an identity, so the operations
  /// cannot overlap. Execution stops if one of them is rejected or fails.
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

    var previous = const CommandReceipt.completed();
    for (final id in actionIds) {
      final receipt = await execute(id, confirmUninstall: confirmUninstall);
      if (receipt is! AcceptedCommand) {
        // The first rejection or failure aborts the remaining uninstalls.
        return receipt;
      }
      if (!await _waitForOperation(receipt.operationId)) {
        return const CommandReceipt.rejected(CommandRejection.failed);
      }
      previous = receipt;
    }
    return previous;
  }

  /// Whether the tracked operation reached its terminal phase.
  Future<bool> _waitForOperation(OperationId id) async {
    // The coordinator notifies listeners but does not expose a stream, so
    // poll its published state until the operation settles.
    final deadline = DateTime.now().add(kReconcileTimeout);
    while (DateTime.now().isBefore(deadline)) {
      final coordinator = ref.read(packageOperationCoordinatorProvider);
      for (final op in coordinator) {
        if (op.id != id) continue;
        if (op.phase != OperationPhase.done) break;
        return op.outcome == OperationOutcome.success;
      }
      await Future<void>.delayed(Duration.zero);
    }
    return false;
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
