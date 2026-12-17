import 'package:app_center/apps/app_details_entry.dart';
import 'package:app_center/apps/app_details_state.dart';
import 'package:app_center/apps/apps_utils.dart';
import 'package:app_center/apps/package_details_backend.dart';
import 'package:app_center/apps/package_operation_coordinator.dart';
import 'package:app_center/mapping/package_source_descriptor.dart';
import 'package:app_center/system_kind/system_kind.dart';
import 'package:collection/collection.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

class AppDetailsPolicyInput {
  const AppDetailsPolicyInput({
    required this.identity,
    required this.snapshots,
    this.operations = const [],
    this.ratings,
    this.acknowledgedIssues = const {},
    this.checkingUninstall = false,
    this.identityPending = false,
    this.systemKind = SystemKind.classic,
  });

  final ResolvedAppIdentity identity;
  final Map<SourceKey, AsyncValue<PackageSourceSnapshot>> snapshots;
  final List<TrackedOperation> operations;
  // Null when no ratings are known for the app-metadata owner.
  final AsyncValue<RatingsSummary?>? ratings;
  final Set<IssueId> acknowledgedIssues;
  // Whether an uninstall is being checked for dependents.
  final bool checkingUninstall;
  // Counterpart sources are not known yet.
  final bool identityPending;
  final SystemKind systemKind;
}

/// The composed page state; bindings and issues travel inside [state].
class AppDetailsComposition {
  const AppDetailsComposition(this.state);

  final AppDetailsViewState state;

  Map<ActionId, ActionBinding> get bindings => state.bindings;
  Map<IssueId, OperationId> get operationIssues => state.operationIssues;
  bool get decided => state.decided;
}

/// Pure rules turning source snapshots and operations into page state.
class AppDetailsPolicy {
  const AppDetailsPolicy();

  AppDetailsComposition compose(AppDetailsPolicyInput input) =>
      _Composer(input).compose();
}

class _Composer {
  _Composer(this.input) : keys = input.identity.sourceKeys, bindings = {} {
    snapKey = keys.firstWhereOrNull((k) => k.format == PackageFormat.snap);
    debKey = keys.firstWhereOrNull((k) => k.format == PackageFormat.deb);
    operations = input.operations
        .where((op) => keys.contains(op.source))
        .toList();
    ownedActive = operations.firstWhereOrNull((op) => op.isActive);
  }

  final AppDetailsPolicyInput input;
  final List<SourceKey> keys;
  final Map<ActionId, ActionBinding> bindings;
  late final SourceKey? snapKey;
  late final SourceKey? debKey;
  late final List<TrackedOperation> operations;
  late final TrackedOperation? ownedActive;

  AsyncValue<PackageSourceSnapshot>? _async(SourceKey? key) =>
      key == null ? null : input.snapshots[key];

  PackageSourceSnapshot? _snapshot(SourceKey? key) => _async(key)?.value;

  InstallState _installState(SourceKey? key) =>
      _snapshot(key)?.installState ?? InstallState.unknown;

  (SourceKey, ObservedOperation)? get _observed {
    for (final key in keys) {
      final op = _snapshot(key)?.activeOperation;
      if (op != null) return (key, op);
    }
    return null;
  }

  bool get _busy => ownedActive != null || _observed != null;

  bool _installable(PackageRelease? candidate) => input.systemKind.canInstall(
    classic: candidate?.confinement == AppConfinement.classic,
  );

  // On core, a classic default falls back to the first installable target.
  PackageRelease? _installCandidate(PackageSourceSnapshot snapshot) {
    final candidate = snapshot.installCandidate;
    if (_installable(candidate)) return candidate;
    return snapshot.targets
            .map((t) => t.candidate)
            .firstWhereOrNull((c) => c != null && _installable(c)) ??
        candidate;
  }

  bool _isOtherFormatInstalled(SourceKey key) => keys.any(
    (other) => other != key && _installState(other) == InstallState.installed,
  );

  // Whether a later snapshot can no longer change the active package.
  bool get _decided {
    if (operations.any((op) => op.isInstallIntent)) return true;
    if (_installState(snapKey) == InstallState.installed) return true;
    if (input.identityPending) return false;
    if (snapKey == null || debKey == null) return true;
    return _settled(snapKey!) && _settled(debKey!);
  }

  // Failed sources count as settled so they cannot block the page.
  bool _settled(SourceKey key) {
    final source = _async(key);
    return source == null ||
        !source.isLoading ||
        _installState(key) != InstallState.unknown;
  }

  AppDetailsComposition compose() {
    final (activeKey, reason) = _selectActive();
    final active = _async(activeKey);
    final snapshot = active?.value;
    final installState = _installState(activeKey);
    final (release, releaseKind) = _displayedRelease(
      activeKey,
      reason,
      snapshot,
    );

    final releaseSection = ReleaseSection(
      kind: releaseKind,
      version: _releaseField(
        active,
        release,
        (r) => r.version == null
            ? FieldState<String>.unavailable()
            : FieldState<String>.value(r.version!),
      ),
      size:
          installState == InstallState.installed &&
              releaseKind != ReleaseKind.update
          ? snapshot?.installed?.size ?? FieldState<ByteSize>.unavailable()
          : _releaseField(active, release, (r) => r.size),
      releaseDate: _releaseField(active, release, (r) => r.releaseDate),
    );
    final publisher = _field(active, (s) => s.publisher);

    final state = AppDetailsViewState(
      app: _appSection(),
      activePackage: ActivePackageSection(
        sourceId: activeKey.value,
        format: activeKey.format,
        installState: installState,
        reason: reason,
        publisher: publisher,
        categories: _field(active, (s) => s.categories),
        confinement: release?.confinement != null
            ? FieldState.value(release!.confinement!)
            : _field(active, (s) => s.confinement),
        channel: release?.channel,
        installedChannel: snapshot?.installed?.channel,
      ),
      release: releaseSection,
      footer: FooterSection(
        publisher: publisher,
        lastUpdated: releaseSection.releaseDate,
        license: _field(active, (s) => s.license),
        ageRating: _field(active, (s) => s.ageRating),
        languages: _field(active, (s) => s.languages),
        links: _field(active, (s) => s.links),
        terms: _field(active, (s) => s.terms),
        installDate: installState == InstallState.installed
            ? _field(active, (s) => s.installDate)
            : FieldState<DateTime>.unavailable(),
      ),
      actions: _actions(activeKey, snapshot),
      targets: _targets(),
      formats: _formats(),
      operation: _operation(),
      issues: [],
    );

    final (issues, operationIssues) = _issues();
    return AppDetailsComposition(
      state.copyWith(
        issues: issues,
        decided: _decided,
        identity: input.identity,
        bindings: bindings,
        operationIssues: operationIssues,
        acknowledgedIssues: input.acknowledgedIssues,
      ),
    );
  }

  (SourceKey, ActiveReason) _selectActive() {
    final intent = operations.firstWhereOrNull((op) => op.isInstallIntent);
    if (intent != null) return (intent.source, ActiveReason.installIntent);

    final snapState = snapKey == null
        ? InstallState.notInstalled
        : _installState(snapKey);
    if (debKey != null &&
        snapState == InstallState.notInstalled &&
        _snapshot(debKey)?.activeOperation?.kind == OperationKind.install) {
      return (debKey!, ActiveReason.observedInstall);
    }

    if (snapKey == null) return (debKey!, ActiveReason.installedState);
    if (debKey == null) return (snapKey!, ActiveReason.installedState);
    if (_installState(debKey) == InstallState.installed &&
        snapState == InstallState.notInstalled) {
      return (debKey!, ActiveReason.installedState);
    }
    return (snapKey!, ActiveReason.installedState);
  }

  (PackageRelease?, ReleaseKind?) _displayedRelease(
    SourceKey key,
    ActiveReason reason,
    PackageSourceSnapshot? snapshot,
  ) {
    switch (reason) {
      case ActiveReason.installIntent:
        final intent = operations.firstWhere((op) => op.isInstallIntent);
        return (intent.targetCandidate, ReleaseKind.operationTarget);
      case ActiveReason.observedInstall:
        final targetId = snapshot?.activeOperation?.targetId;
        return (
          targetId == null ? null : snapshot?.target(targetId)?.candidate,
          ReleaseKind.operationTarget,
        );
      case ActiveReason.installedState:
        if (snapshot == null) return (null, null);
        return switch (snapshot.installState) {
          InstallState.installed when snapshot.updateCandidate != null => (
            snapshot.updateCandidate,
            ReleaseKind.update,
          ),
          InstallState.installed => (snapshot.installed, ReleaseKind.installed),
          InstallState.notInstalled => (
            _installCandidate(snapshot),
            ReleaseKind.installCandidate,
          ),
          InstallState.unknown => (null, null),
        };
    }
  }

  FieldState<T> _releaseField<T>(
    AsyncValue<PackageSourceSnapshot>? source,
    PackageRelease? release,
    FieldState<T> Function(PackageRelease release) pick,
  ) {
    if (release != null) return pick(release);
    if (source == null) return FieldState<T>.unavailable();
    if (!source.hasValue) {
      return source.hasError ? FieldState<T>.failed() : FieldState<T>.loading();
    }
    return source.value!.installState == InstallState.unknown
        ? FieldState<T>.loading()
        : FieldState<T>.unavailable();
  }

  FieldState<T> _field<T>(
    AsyncValue<PackageSourceSnapshot>? source,
    FieldState<T> Function(PackageSourceSnapshot snapshot) pick,
  ) {
    if (source == null) return FieldState<T>.unavailable();
    final snapshot = source.value;
    if (snapshot != null) {
      final field = pick(snapshot);
      return source.hasError ? field.asStale() : field;
    }
    return source.hasError ? FieldState<T>.failed() : FieldState<T>.loading();
  }

  AppSection _appSection() {
    // Snap owns app-wide metadata whenever a Snap source is known.
    final owner = _async(snapKey ?? debKey);
    return AppSection(
      appId: input.identity.identity.unifiedId,
      name: _field(owner, (s) => s.appName),
      icon: _field(owner, (s) => s.icon),
      summary: _field(owner, (s) => s.summary),
      description: _field(owner, (s) => s.description),
      screenshots: _field(owner, (s) => s.screenshots),
      ratings: _ratings(),
    );
  }

  FieldState<RatingsSummary> _ratings() {
    final ratings = input.ratings;
    if (snapKey == null || ratings == null) {
      return FieldState<RatingsSummary>.unavailable();
    }
    final value = ratings.value;
    if (value != null) {
      return ratings.hasError
          ? FieldState.value(value, stale: true)
          : FieldState.value(value);
    }
    if (ratings.hasError) return FieldState<RatingsSummary>.failed();
    if (ratings.isLoading) return FieldState<RatingsSummary>.loading();
    return FieldState<RatingsSummary>.unavailable();
  }

  ActionDescriptor _bind(ActionBinding binding) {
    // execute() refuses every command until the active package is decided.
    final bound = binding.disabledReason == null && !_decided
        ? binding.copyWith(disabledReason: DisabledReason.busy)
        : binding;
    final command = binding.command;
    final id = ActionId(
      switch (binding.kind) {
        ActionKind.cancel => ['cancel', binding.operationId!.value],
        ActionKind.open => [
          'open',
          binding.source.value,
          binding.targetCandidate?.candidateId ?? '',
        ],
        _ => [
          binding.kind.name,
          binding.source.value,
          command?.targetId ?? '',
          command?.candidateId ?? '',
        ],
      }.join('|'),
    );
    bindings[id] = bound;
    return ActionDescriptor(
      id: id,
      kind: bound.kind,
      enabled: bound.disabledReason == null,
      disabledReason: bound.disabledReason,
    );
  }

  String _installedLabel(SourceKey key, PackageSourceSnapshot snapshot) =>
      snapshot.targets.firstWhereOrNull((t) => t.isInstalled)?.label ??
      snapshot.installed?.channel ??
      key.id;

  ActionDescriptor _uninstall(SourceKey key, PackageSourceSnapshot snapshot) =>
      _bind(
        ActionBinding(
          source: key,
          kind: ActionKind.uninstall,
          targetLabel: _installedLabel(key, snapshot),
          command: PackageCommand(
            kind: OperationKind.remove,
            targetId: snapshot.installed?.channel,
          ),
          disabledReason: _busy || input.checkingUninstall
              ? DisabledReason.busy
              : snapshot.capabilities.removeBlocked,
        ),
      );

  ActionDescriptor _install(
    SourceKey key,
    PackageSourceSnapshot snapshot,
    PackageTarget? target,
  ) {
    final candidate = target?.candidate;
    final installed = snapshot.installState == InstallState.installed;
    return _bind(
      ActionBinding(
        source: key,
        kind: installed ? ActionKind.switchChannel : ActionKind.install,
        targetLabel: target?.label ?? key.id,
        targetCandidate: candidate,
        command: PackageCommand(
          kind: installed ? OperationKind.switchChannel : OperationKind.install,
          targetId: target?.id,
          candidateId: candidate?.candidateId,
        ),
        disabledReason: switch (snapshot.installState) {
          _ when _busy || input.checkingUninstall => DisabledReason.busy,
          InstallState.unknown => DisabledReason.installStateUnknown,
          InstallState.notInstalled when _isOtherFormatInstalled(key) =>
            DisabledReason.otherFormatInstalled,
          _ when candidate == null => DisabledReason.targetUnavailable,
          _ when !_installable(candidate) => DisabledReason.classicConfinement,
          _ => null,
        },
      ),
    );
  }

  ActionDescriptor _defaultInstall(
    SourceKey key,
    PackageSourceSnapshot snapshot,
  ) {
    final candidate = _installCandidate(snapshot);
    final target = snapshot.targets.firstWhereOrNull(
      (t) => candidate != null && t.candidate == candidate,
    );
    return _install(key, snapshot, target);
  }

  ActionsSection _actions(SourceKey key, PackageSourceSnapshot? snapshot) {
    final hasMoreActions =
        keys.map((k) => _snapshot(k)?.targets.length ?? 0).sum > 1;
    if (snapshot == null) return ActionsSection(hasMoreActions: hasMoreActions);

    final cancel = _cancelAction();
    final installed = snapshot.installState == InstallState.installed;
    final open = installed && snapshot.capabilities.canLaunch
        ? _bind(
            ActionBinding(
              source: key,
              kind: ActionKind.open,
              targetLabel: _installedLabel(key, snapshot),
              targetCandidate: snapshot.installed,
            ),
          )
        : null;
    final update = installed && snapshot.updateCandidate != null
        ? _bind(
            ActionBinding(
              source: key,
              kind: ActionKind.update,
              targetLabel: _installedLabel(key, snapshot),
              targetCandidate: snapshot.updateCandidate,
              command: PackageCommand(
                kind: OperationKind.update,
                targetId: snapshot.installed?.channel,
                candidateId: snapshot.updateCandidate!.candidateId,
              ),
              disabledReason: _busy
                  ? DisabledReason.busy
                  : snapshot.capabilities.updateBlocked,
            ),
          )
        : null;
    final uninstall = installed ? _uninstall(key, snapshot) : null;

    if (_busy) {
      return ActionsSection(
        primary: cancel,
        secondary: [?open, ?update, ?uninstall],
        hasMoreActions: hasMoreActions,
      );
    }

    switch (snapshot.installState) {
      case InstallState.unknown:
        return ActionsSection(hasMoreActions: hasMoreActions);
      case InstallState.notInstalled:
        return ActionsSection(
          primary: _defaultInstall(key, snapshot),
          hasMoreActions: hasMoreActions,
        );
      case InstallState.installed:
        final primary = (update?.enabled ?? false)
            ? update
            : open ?? ((uninstall?.enabled ?? false) ? uninstall : null);
        return ActionsSection(
          primary: primary,
          secondary: [
            for (final action in [open, update, uninstall])
              if (action != null && action != primary) action,
          ],
          hasMoreActions: hasMoreActions,
        );
    }
  }

  ActionDescriptor? _cancelAction() {
    final op = ownedActive;
    if (op == null) return null;
    final observed = _snapshot(op.source)?.activeOperation;
    final cancellable =
        (op.phase == OperationPhase.starting ||
            op.phase == OperationPhase.running) &&
        (observed?.cancellable ?? false);
    if (!cancellable) return null;
    return _bind(
      ActionBinding(
        source: op.source,
        kind: ActionKind.cancel,
        targetLabel: op.targetLabel,
        operationId: op.id,
      ),
    );
  }

  List<TargetGroup> _targets() => [
    for (final key in keys)
      if (_snapshot(key) case final snapshot?)
        TargetGroup(
          sourceId: key.value,
          format: key.format,
          options: [
            for (final target in snapshot.targets)
              if (_installable(target.candidate))
                TargetOption(
                  label: target.label,
                  isInstalled: target.isInstalled,
                  version: FieldState.fromNullable(target.candidate?.version),
                  size:
                      target.candidate?.size ??
                      FieldState<ByteSize>.unavailable(),
                  releaseDate:
                      target.candidate?.releaseDate ??
                      FieldState<DateTime>.unavailable(),
                  confinement: target.candidate?.confinement,
                  action: target.isInstalled
                      ? _uninstall(key, snapshot)
                      : _install(key, snapshot, target),
                ),
          ],
        ),
  ];

  List<FormatOption> _formats() => [
    for (final key in keys)
      if (_snapshot(key) case final snapshot?) _formatOption(key, snapshot),
  ];

  FormatOption _formatOption(SourceKey key, PackageSourceSnapshot snapshot) {
    final source = _async(key);
    final release = switch (snapshot.installState) {
      InstallState.installed => snapshot.installed,
      InstallState.notInstalled => _installCandidate(snapshot),
      InstallState.unknown => null,
    };
    return FormatOption(
      sourceId: key.value,
      format: key.format,
      installState: snapshot.installState,
      publisher: _field(source, (s) => s.publisher),
      channel: release?.channel,
      packageName: switch (input.identity.identity
          .getSource(key.format)
          ?.packageName) {
        final name? when name.isNotEmpty => name,
        _ => switch (key.format) {
          PackageFormat.snap => key.id,
          PackageFormat.deb => snapshot.targets.firstOrNull?.id,
        },
      },
      version: FieldState.fromNullable(release?.version),
      confinement: release?.confinement != null
          ? FieldState.value(release!.confinement!)
          : _field(source, (s) => s.confinement),
      size: release?.size ?? FieldState<ByteSize>.unavailable(),
      releaseDate: release?.releaseDate ?? FieldState<DateTime>.unavailable(),
      action: switch (snapshot.installState) {
        InstallState.installed => _uninstall(key, snapshot),
        InstallState.notInstalled => _defaultInstall(key, snapshot),
        InstallState.unknown => null,
      },
    );
  }

  OperationView? _operation() {
    final owned = ownedActive;
    if (owned != null) {
      final observed = _snapshot(owned.source)?.activeOperation;
      return OperationView(
        id: owned.id,
        sourceId: owned.source.value,
        format: owned.source.format,
        targetLabel: owned.targetLabel,
        kind: owned.command.kind,
        phase: owned.phase == OperationPhase.starting && observed != null
            ? OperationPhase.running
            : owned.phase,
        progress: observed?.progress,
        canCancel: _cancelAction() != null,
      );
    }
    final (key, observed) = _observed ?? (null, null);
    if (key == null || observed == null) return null;
    return OperationView(
      id: OperationId('observed:${key.value}'),
      sourceId: key.value,
      format: key.format,
      targetLabel: _snapshot(key)?.target(observed.targetId)?.label ?? key.id,
      kind: observed.kind,
      phase: OperationPhase.running,
      progress: observed.progress,
    );
  }

  (List<AppDetailsIssue>, Map<IssueId, OperationId>) _issues() {
    final issues = <AppDetailsIssue>[
      if (input.identity.discoveryFailed)
        const AppDetailsIssue(
          id: IssueId('discovery'),
          scope: IssueScope.discovery,
          kind: IssueKind.lookupFailed,
          retryable: true,
        ),
      for (final key in keys)
        if (_async(key) case final source? when source.hasError)
          AppDetailsIssue(
            id: IssueId('source:${key.value}'),
            scope: IssueScope.source,
            kind: source.hasValue
                ? IssueKind.loadFailed
                : IssueKind.sourceUnavailable,
            retryable: true,
            sourceId: key.value,
          ),
      if (snapKey != null && (input.ratings?.hasError ?? false))
        const AppDetailsIssue(
          id: IssueId('ratings'),
          scope: IssueScope.ratings,
          kind: IssueKind.loadFailed,
          retryable: true,
        ),
    ];
    final operationIssues = <IssueId, OperationId>{};
    for (final op in operations) {
      if (op.isActive || op.outcome != OperationOutcome.failed) continue;
      final id = IssueId('operation:${op.id.value}');
      operationIssues[id] = op.id;
      issues.add(
        AppDetailsIssue(
          id: id,
          scope: IssueScope.operation,
          kind: IssueKind.operationFailed,
          sourceId: op.source.value,
        ),
      );
    }
    return (
      issues
          .where((issue) => !input.acknowledgedIssues.contains(issue.id))
          .toList(),
      operationIssues,
    );
  }
}
