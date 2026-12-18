import 'dart:async';
import 'dart:io' as io;

import 'package:app_center/packagekit/logger.dart';
import 'package:collection/collection.dart';
import 'package:dbus/dbus.dart';
import 'package:file/file.dart';
import 'package:file/local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:packagekit/packagekit.dart';
import 'package:path/path.dart' as p;
import 'package:ubuntu_service/ubuntu_service.dart';
import 'package:xdg_desktop_portal/xdg_desktop_portal.dart';

export 'package:packagekit/packagekit.dart' show PackageKitTransaction;

const _packageKitBusName = 'org.freedesktop.PackageKit';

/* Packages from the archive are signed, so installs and updates ask the daemon
   to accept trusted packages only. Without this flag PackageKit falls back to
   the `package-install-untrusted` polkit action, which tells the user the
   software is not from a trusted source and, being deliberately not retained,
   asks for a password once per transaction. A local file is the one case where
   an unsigned package is expected, so `installLocal` leaves the flag off, and
   so do installs and updates of packages that [PackageKitService.isTrusted]
   reports as coming from an untrusted source (e.g. a repo that apt only
   reaches with `allow-insecure=yes` or `Acquire::AllowInsecureRepositories`,
   which the daemon rejects when the flag is set). Repos marked
   `[trusted=yes]` are treated as trusted by apt and keep the flag. */
const _onlyTrusted = {PackageKitTransactionFlag.onlyTrusted};

typedef PackageKitPackageInfo = PackageKitPackageEvent;
typedef PackageKitServiceError = PackageKitErrorCodeEvent;
typedef PackageKitPackageDetails = PackageKitDetailsEvent;

/// A [PackageKitServiceError] tagged with the internal transaction id that
/// produced it.
typedef PackageKitTaggedError = ({int id, PackageKitServiceError error});

class PackageKitTransactionError implements Exception {
  PackageKitTransactionError(this.message, {this.exit});
  final String message;

  /// The exit reason, if known. Distinguishes a user-initiated cancellation
  /// ([PackageKitExit.cancelled]) from a genuine failure.
  final PackageKitExit? exit;

  @override
  String toString() => 'PackageKitTransactionError: $message';
}

/// Thrown when a transaction is cancelled by the user (e.g. by dismissing
/// the polkit dialog). Callers should treat this as a no-op, not an error.
class PackageKitTransactionCancelled extends PackageKitTransactionError {
  PackageKitTransactionCancelled(super.message);
}

/* PackageKit reports a dismissed polkit dialog as ErrorCode(notAuthorized)
   followed by Finished(exit=failed) — there is no cancelled exit code for it
   (pk-transaction.c: pk_transaction_authorize_actions_cb). Both user-driven
   codes must be treated as cancellations everywhere, so callers never
   surface a dialog for an action the user declined. */
bool _isUserCancellation(PackageKitError code) =>
    code == PackageKitError.notAuthorized ||
    code == PackageKitError.transactionCancelled;

/// The error to report when a transaction fails: the error PackageKit itself
/// reported for [transactionId], since that carries the failure code and
/// details, falling back to [error] when PackageKit reported none.
///
/// Failures that started before a transaction existed (D-Bus, activation) are
/// wrapped in a [PackageKitServiceError], the only shape the error dialog can
/// describe — other types would surface as a bare "unknown error".
Object transactionFailureError(
  PackageKitService packageKit,
  int? transactionId,
  Exception error,
) {
  final lastError = transactionId == null
      ? null
      : packageKit.lastErrorFor(transactionId);
  if (lastError != null) return lastError;
  return switch (error) {
    PackageKitServiceError() || PackageKitTransactionError() => error,
    _ => PackageKitServiceError(
      code: PackageKitError.internalError,
      details: error.toString(),
    ),
  };
}

enum PackageKitMutationKind { install, remove, update, installLocal }

enum PackageKitMutationOutcome { success, failed, cancelled }

/// Lifecycle snapshot of one package-mutating transaction.
@immutable
class PackageKitMutation {
  const PackageKitMutation({
    required this.transactionId,
    required this.kind,
    required this.packageIds,
    this.percentage,
    this.outcome,
    this.cancellable = true,
  });

  final int transactionId;
  final PackageKitMutationKind kind;
  final List<PackageKitPackageId> packageIds;
  // 0..100, or null while unknown.
  final int? percentage;
  final PackageKitMutationOutcome? outcome;
  // False once PackageKit reports that cancelling is not safe.
  final bool cancellable;

  bool get isTerminal => outcome != null;

  bool affects(String packageName) =>
      packageIds.any((id) => id.name == packageName);

  PackageKitMutation _copyWith({
    int? percentage,
    PackageKitMutationOutcome? outcome,
    bool? cancellable,
  }) => PackageKitMutation(
    transactionId: transactionId,
    kind: kind,
    packageIds: packageIds,
    percentage: percentage ?? this.percentage,
    outcome: outcome ?? this.outcome,
    cancellable: cancellable ?? this.cancellable,
  );

  @override
  bool operator ==(Object other) =>
      other is PackageKitMutation &&
      other.transactionId == transactionId &&
      other.kind == kind &&
      const ListEquality<PackageKitPackageId>().equals(
        other.packageIds,
        packageIds,
      ) &&
      other.percentage == percentage &&
      other.outcome == outcome &&
      other.cancellable == cancellable;

  @override
  int get hashCode => Object.hash(
    transactionId,
    kind,
    Object.hashAll(packageIds),
    percentage,
    outcome,
    cancellable,
  );

  @override
  String toString() =>
      'PackageKitMutation($transactionId, $kind, $packageIds, '
      '$percentage, $outcome, $cancellable)';
}

typedef _MutationSpec = ({
  PackageKitMutationKind kind,
  List<PackageKitPackageId> packageIds,
});

const _maxRetainedMutations = 20;

class PackageKitService {
  PackageKitService({
    @visibleForTesting PackageKitClient? client,
    @visibleForTesting DBusClient? dbus,
    @visibleForTesting this._documentsPortal,
    @visibleForTesting FileSystem? fs,
    @visibleForTesting this._runtimeDir,
  }) : _client = client ?? getService<PackageKitClient>(),
       _dbus = dbus ?? DBusClient.system(),
       _fs = fs ?? const LocalFileSystem() {
    _nameOwnerSubscription = _dbus.nameOwnerChanged.listen((event) {
      if (event.name == _packageKitBusName && event.newOwner == null) {
        _isAvailable = false;
      }
    });
  }

  final PackageKitClient _client;
  final DBusClient _dbus;
  final XdgDocumentsPortal? _documentsPortal;
  final FileSystem _fs;
  final String? _runtimeDir;
  XdgDesktopPortalClient? _desktopPortalClient;
  io.Directory? _mountPoint;
  late final StreamSubscription<DBusNameOwnerChangedEvent>
  _nameOwnerSubscription;

  bool get isAvailable => _isAvailable;
  bool _isAvailable = false;

  /// Errors from every transaction, without attribution to a specific
  /// transaction. Prefer [errorsFor] when the caller knows its transaction id.
  Stream<PackageKitServiceError> get errorStream =>
      taggedErrorStream.map((tagged) => tagged.error);

  /// Errors from every transaction, tagged with the internal transaction id
  /// that produced them.
  Stream<PackageKitTaggedError> get taggedErrorStream =>
      _taggedErrorStreamController.stream;
  final StreamController<PackageKitTaggedError> _taggedErrorStreamController =
      StreamController.broadcast();

  /// Errors produced by the transaction identified by [id].
  Stream<PackageKitServiceError> errorsFor(int id) => taggedErrorStream
      .where((tagged) => tagged.id == id)
      .map((tagged) => tagged.error);

  /// The last error reported by the transaction identified by [id], if any.
  /// Unlike [errorsFor], safe to call after the transaction has finished.
  ///
  /// Entries are never removed (same as [_restartRequired]) - bounded by the
  /// number of transactions created in a session.
  PackageKitServiceError? lastErrorFor(int id) => _lastErrors[id];
  final Map<int, PackageKitServiceError> _lastErrors = {};

  /// Whether the transaction identified by [id] required a restart to take
  /// effect. Only meaningful after the transaction has finished.
  bool requiresRestartFor(int id) => _restartRequired[id] ?? false;
  final Map<int, bool> _restartRequired = {};

  // Keep track of active transactions.
  // TODO: Implement `GetTransactionList` in packagekit.dart instead.
  int _nextId = 0;
  final Map<int, PackageKitTransaction> _transactions = {};

  // To be used to access the transaction properties (e.g. progress) of transactions
  // that run in the background for longer (e.g. installing a package).
  // The respective methods will return a transaction ID, similar to how methods
  // in the snap client return change IDs.
  PackageKitTransaction? getTransaction(int id) => _transactions[id];

  /// Lifecycle events of install/remove/update transactions, including batch
  /// transactions started elsewhere in App Center.
  Stream<PackageKitMutation> get mutationEvents => _mutationController.stream;
  final StreamController<PackageKitMutation> _mutationController =
      StreamController.broadcast();
  final Map<int, PackageKitMutation> _mutations = {};

  /// Latest state of a mutation; terminal results are retained for a while.
  PackageKitMutation? mutation(int id) => _mutations[id];

  List<PackageKitMutation> get activeMutations =>
      _mutations.values.where((m) => !m.isTerminal).toList();

  /// Package last reported for [name] by [resolve] or [getInstalledPackages];
  /// null if [resolve] found nothing. See [isPackageCached].
  PackageKitPackageInfo? cachedPackage(String name) => _knownPackages[name];

  bool isPackageCached(String name) => _knownPackages.containsKey(name);

  final Map<String, PackageKitPackageInfo?> _knownPackages = {};
  // Bumped on every mutation so queries started before it are not recorded.
  int _knownPackagesGeneration = 0;

  void _publishMutation(PackageKitMutation mutation) {
    final previous = _mutations[mutation.transactionId];
    if (previous == mutation || (previous?.isTerminal ?? false)) return;
    // Any mutation can change other packages too, e.g. dependencies.
    _knownPackages.clear();
    _knownPackagesGeneration++;
    _pendingResolves.clear();
    _mutations[mutation.transactionId] = mutation;
    if (mutation.isTerminal) {
      final terminal = _mutations.values.where((m) => m.isTerminal).toList();
      final excess = terminal.length - _maxRetainedMutations;
      for (final old in terminal.take(excess > 0 ? excess : 0)) {
        _mutations.remove(old.transactionId);
      }
    }
    _mutationController.add(mutation);
  }

  /// Explicitly activates the PackageKit service in case it is not running.
  /// Prevents AppArmor denials when trying to call a well-known method while
  /// the daemon is inactive.
  /// See https://github.com/ubuntu/app-center/issues/1215
  /// and https://forum.snapcraft.io/t/apparmor-denial-in-new-snap-store-despite-connected-packagekit-control-interface/35290
  Future<void> activateService() {
    if (_isAvailable) return Future.value();
    // Concurrent callers share one activation.
    return _activation ??= _activate().whenComplete(() => _activation = null);
  }

  Future<void>? _activation;

  Future<void> _activate() async {
    final object = DBusRemoteObject(
      _dbus,
      name: 'org.freedesktop.DBus',
      path: DBusObjectPath('/org/freedesktop/DBus'),
    );
    try {
      await object.callMethod(
        'org.freedesktop.DBus',
        'StartServiceByName',
        const [DBusString(_packageKitBusName), DBusUint32(0)],
      );
      await _client.connect();
      _isAvailable = true;
    } on DBusServiceUnknownException catch (_) {
      log.info(
        'Could not connect to PackageKit - marking service as unavailable',
      );
    }
  }

  /// Creates a new `PackageKitTransaction` and invokes `action` on it, if
  /// provided. If a `listener` is provided it will receive the `PackageKitEvent`s
  /// from the transaction. [onDone] is called once the transaction finishes or
  /// is destroyed (useful for cleanup).
  /// Returns an internal transaction id.
  Future<int> _createTransaction({
    Future<void> Function(PackageKitTransaction transaction)? action,
    void Function(PackageKitEvent event)? listener,
    void Function()? onDone,
    _MutationSpec? mutation,
    bool publishErrors = true,
  }) async {
    await activateService();
    final transaction = await _client.createTransaction();
    final id = _nextId++;
    _transactions[id] = transaction;

    var tracked = mutation == null
        ? null
        : PackageKitMutation(
            transactionId: id,
            kind: mutation.kind,
            packageIds: List.unmodifiable(mutation.packageIds),
          );
    var cancelledByUser = false;
    void publish(PackageKitMutation Function(PackageKitMutation m) update) {
      if (tracked == null) return;
      tracked = update(tracked!);
      _publishMutation(tracked!);
    }

    if (tracked != null) _publishMutation(tracked!);

    final progressSubscription = tracked == null
        ? null
        : transaction.propertiesChanged.listen((changed) {
            /* Only trust a reported value: the property is also false before
               the transaction runs, when cancelling is fine. */
            if (changed.contains('AllowCancel')) {
              publish(
                (m) => m._copyWith(cancellable: transaction.allowCancel),
              );
            }
            if (!changed.contains('Percentage')) return;
            final percentage = transaction.percentage;
            // PackageKit reports 101 while progress is unknown.
            if (percentage <= 100) {
              publish((m) => m._copyWith(percentage: percentage));
            }
          });

    late final StreamSubscription<PackageKitEvent> subscription;
    subscription = transaction.events.listen((event) {
      listener?.call(event);
      if (event is PackageKitFinishedEvent) {
        publish(
          (m) => m._copyWith(
            outcome: event.exit == PackageKitExit.success
                ? PackageKitMutationOutcome.success
                : event.exit == PackageKitExit.cancelled || cancelledByUser
                ? PackageKitMutationOutcome.cancelled
                : PackageKitMutationOutcome.failed,
          ),
        );
      } else if (event is PackageKitDestroyEvent) {
        publish(
          (m) => m.isTerminal
              ? m
              : m._copyWith(outcome: PackageKitMutationOutcome.failed),
        );
      }
      if (event is PackageKitFinishedEvent || event is PackageKitDestroyEvent) {
        _transactions.remove(id);
        subscription.cancel();
        progressSubscription?.cancel();
        try {
          onDone?.call();
        } on Exception catch (e) {
          log.warning('onDone callback threw during transaction cleanup: $e');
        }
      } else if (event is PackageKitErrorCodeEvent) {
        if (_isUserCancellation(event.code)) {
          cancelledByUser = true;
          log.info(
            'Transaction cancelled by user (${event.code}): ${event.details}',
          );
        } else {
          _lastErrors[id] = event;
          if (publishErrors) {
            _taggedErrorStreamController.add((id: id, error: event));
          }
          log.error(
            'Received PackageKitErrorCodeEvent (${event.code}): ${event.details}',
          );
        }
      } else if (event is PackageKitRequireRestartEvent) {
        if (event.type != PackageKitRestart.none &&
            event.type != PackageKitRestart.unknown) {
          _restartRequired[id] = true;
        }
      }
    });
    try {
      await action?.call(transaction);
    } on Exception {
      await subscription.cancel();
      await progressSubscription?.cancel();
      _transactions.remove(id);
      publish((m) => m._copyWith(outcome: PackageKitMutationOutcome.failed));
      try {
        onDone?.call();
      } on Exception catch (e) {
        log.warning('onDone callback threw during transaction cleanup: $e');
      }
      rethrow;
    }
    return id;
  }

  /// Waits until the transaction specified by the internal `id` has finished.
  /// Throws a [PackageKitTransactionCancelled] if the transaction was
  /// cancelled by the user — explicitly, or by dismissing the polkit dialog,
  /// which the daemon reports as a failed exit with a `notAuthorized` error
  /// code. Throws a [PackageKitTransactionError] for any other failure or if
  /// the transaction is destroyed before finishing.
  Future<void> waitTransaction(int id) async {
    if (!_transactions.keys.contains(id)) {
      throw PackageKitTransactionError('Transaction $id not found');
    }

    var cancelledByUser = false;
    final completer = Completer();
    final subscription = _transactions[id]!.events.listen(
      (event) {
        if (event is PackageKitFinishedEvent) {
          if (event.exit == PackageKitExit.success) {
            completer.complete();
          } else if (event.exit == PackageKitExit.cancelled ||
              cancelledByUser) {
            completer.completeError(
              PackageKitTransactionCancelled('Transaction $id was cancelled'),
            );
          } else {
            completer.completeError(
              PackageKitTransactionError(
                'Transaction $id finished with exit code: ${event.exit}',
                exit: event.exit,
              ),
            );
          }
        } else if (event is PackageKitErrorCodeEvent) {
          if (_isUserCancellation(event.code)) {
            cancelledByUser = true;
          }
        } else if (event is PackageKitDestroyEvent) {
          completer.completeError(
            PackageKitTransactionError('Transaction $id was destroyed'),
          );
        }
      },
      onDone: () {
        if (!completer.isCompleted) {
          completer.completeError(
            PackageKitTransactionError(
              'Transaction $id stream closed unexpectedly',
            ),
          );
        }
      },
    );
    await completer.future.whenComplete(subscription.cancel);
  }

  /// Whether the transaction can be cancelled. The daemon doesn't enforce
  /// this, and cancelling during installation leaves dpkg interrupted.
  bool canCancel(int id) => _mutations[id]?.cancellable ?? true;

  /// Requests the cancellation of a transaction. Returns false, without
  /// requesting it, if the transaction can't be cancelled now.
  Future<bool> cancelTransaction(int id) async {
    if (!canCancel(id)) return false;
    await _transactions[id]?.cancel();
    return true;
  }

  /// Creates a transaction that installs the package given by `packageId` and
  /// returns the transaction ID. Pass `onlyTrusted: false` for packages that
  /// [isTrusted] reports as untrusted.
  Future<int> install(
    PackageKitPackageId packageId, {
    bool onlyTrusted = true,
  }) async => _createTransaction(
    action: (transaction) => transaction.installPackages(
      [packageId],
      transactionFlags: onlyTrusted ? _onlyTrusted : const {},
    ),
    mutation: (
      kind: PackageKitMutationKind.install,
      packageIds: [packageId],
    ),
  );

  /// Creates a transaction that installs all of the given packages by
  /// `packageId` and returns the transaction ID.
  Future<int> installAll(Iterable<PackageKitPackageId> packageId) async =>
      _createTransaction(
        action: (transaction) => transaction.installPackages(
          packageId,
          transactionFlags: _onlyTrusted,
        ),
        mutation: (
          kind: PackageKitMutationKind.install,
          packageIds: packageId.toList(),
        ),
      );

  /// Whether installing or updating to `packageId` pulls in only trusted
  /// packages. Simulated transactions report untrusted packages instead of
  /// failing, so this is the only way to find out before the real transaction.
  /// Returns true when the simulation itself fails, so the safer flag is kept.
  Future<bool> isTrusted(PackageKitPackageId packageId) async {
    try {
      final planned = await simulateInstall(
        [packageId],
        publishErrors: false,
      );
      return !planned.any((info) => info.info == PackageKitInfo.untrusted);
    } on Exception catch (error) {
      log.warning('Could not simulate installing $packageId: $error');
      return true;
    }
  }

  /// Returns packages an install would add or replace, without installing
  /// them, including those the daemon flags as untrusted.
  ///
  /// Failures are published to [errorStream] unless [publishErrors] is false.
  Future<List<PackageKitPackageInfo>> simulateInstall(
    Iterable<PackageKitPackageId> packageIds, {
    bool publishErrors = true,
  }) async {
    if (packageIds.isEmpty) return [];

    final packages = <PackageKitPackageInfo>[];
    await _createTransaction(
      action: (transaction) => transaction.installPackages(
        packageIds,
        transactionFlags: {PackageKitTransactionFlag.simulate},
      ),
      listener: (event) {
        if (event is PackageKitPackageEvent &&
            {
              PackageKitInfo.installing,
              PackageKitInfo.updating,
              PackageKitInfo.downgrading,
              PackageKitInfo.reinstalling,
              PackageKitInfo.untrusted,
            }.contains(event.info)) {
          packages.add(event);
        }
      },
      publishErrors: publishErrors,
    ).then(waitTransaction);
    return packages;
  }

  /// Creates a transaction that installs the local package given by `path` and
  /// returns the transaction ID.
  Future<int> installLocal(String path) async {
    final (resolvedPath: resolvedPath, tempCopy: tempCopy) =
        await _resolveLocalPath(path);
    try {
      return await _createTransaction(
        action: (transaction) => transaction.installFiles([resolvedPath]),
        onDone: tempCopy != null ? () => _deleteTempCopy(tempCopy) : null,
        mutation: (kind: PackageKitMutationKind.installLocal, packageIds: []),
      );
    } on Exception catch (_) {
      if (tempCopy != null) await _deleteTempCopy(tempCopy);
      rethrow;
    }
  }

  /// Get the packages that provide the given id (usually a codec string).
  Future<Iterable<PackageKitPackageInfo>> whatProvides(String id) async {
    final info = <PackageKitPackageInfo>[];
    await _createTransaction(
      action: (transaction) => transaction.whatProvides([id]),
      listener: (event) {
        if (event is PackageKitPackageEvent) {
          info.add(event);
        }
      },
    ).then(waitTransaction);
    return info;
  }

  /// Creates a transaction that removes the package given by `packageId` and
  /// returns the transaction ID.
  ///
  /// Packages that depend on it are only removed too if `allowDeps` is set,
  /// which callers must do only once the user has confirmed (see
  /// `confirmPackageKitRemoval`).
  Future<int> remove(
    PackageKitPackageId packageId, {
    bool allowDeps = false,
  }) async => _createTransaction(
    action: (transaction) =>
        transaction.removePackages([packageId], allowDeps: allowDeps),
    mutation: (kind: PackageKitMutationKind.remove, packageIds: [packageId]),
  );

  /// Creates a transaction that removes all of the given packages by
  /// `packageId` and returns the transaction ID. See [remove] for `allowDeps`.
  Future<int> removeAll(
    Iterable<PackageKitPackageId> packageIds, {
    bool allowDeps = false,
  }) async => _createTransaction(
    action: (transaction) =>
        transaction.removePackages(packageIds, allowDeps: allowDeps),
    mutation: (
      kind: PackageKitMutationKind.remove,
      packageIds: packageIds.toList(),
    ),
  );

  /// Returns the other packages that removing `packageIds` would also remove,
  /// without removing anything.
  Future<List<PackageKitPackageInfo>> simulateRemove(
    Iterable<PackageKitPackageId> packageIds,
  ) async {
    if (packageIds.isEmpty) return [];

    final requested = packageIds.map((id) => id.name).toSet();
    final dependents = <PackageKitPackageInfo>[];
    // Errors are not published on the shared error stream: the caller gets
    // them as a thrown exception and reports them once.
    final id = await _createTransaction(
      action: (transaction) => transaction.removePackages(
        packageIds,
        allowDeps: true,
        transactionFlags: {PackageKitTransactionFlag.simulate},
      ),
      listener: (event) {
        if (event is PackageKitPackageEvent &&
            event.info == PackageKitInfo.removing &&
            !requested.contains(event.packageId.name)) {
          dependents.add(event);
        }
      },
      publishErrors: false,
    );
    try {
      await waitTransaction(id);
    } on PackageKitTransactionCancelled {
      rethrow;
    } on PackageKitTransactionError catch (error) {
      final details = lastErrorFor(id)?.details;
      if (details == null) rethrow;
      throw PackageKitTransactionError(details, exit: error.exit);
    }
    return dependents;
  }

  /// Creates a transaction that updates `packageId`. Pass `onlyTrusted: false`
  /// for packages that [isTrusted] reports as untrusted.
  Future<int> update(
    PackageKitPackageId packageId, {
    bool onlyTrusted = true,
  }) async => _createTransaction(
    action: (transaction) => transaction.updatePackages(
      [packageId],
      transactionFlags: onlyTrusted ? _onlyTrusted : const {},
    ),
    mutation: (kind: PackageKitMutationKind.update, packageIds: [packageId]),
  );

  /// Creates a transaction that updates all of the given packages by
  /// `packageId` and returns the transaction ID.
  Future<int> updateAllPackages(
    Iterable<PackageKitPackageId> packageIds,
  ) async => _createTransaction(
    action: (transaction) =>
        transaction.updatePackages(packageIds, transactionFlags: _onlyTrusted),
    mutation: (
      kind: PackageKitMutationKind.update,
      packageIds: packageIds.toList(),
    ),
  );

  static Future<String> _getNativeArchitecture() async {
    final snapArch = io.Platform.environment['SNAP_ARCH'];
    if (snapArch != null) {
      return snapArch;
    }

    final result = await io.Process.run('/usr/bin/dpkg', [
      '--print-architecture',
    ]);
    return (result.stdout as String).trim();
  }

  String _getAbsolutePath(String path) => _fs.file(path).absolute.path;

  XdgDocumentsPortal get _portal =>
      _documentsPortal ??
      (_desktopPortalClient ??= XdgDesktopPortalClient()).documents;

  Future<io.Directory> _getMountPoint() async {
    return _mountPoint ??= await _portal.getMountPoint();
  }

  Future<bool> _isPortalPath(String path) async {
    try {
      final mountPoint = await _getMountPoint();
      return p.isWithin(mountPoint.path, path);
    } on Exception catch (e) {
      log.warning('Failed to check if $path is a portal path: $e');
      return false;
    }
  }

  Future<String?> _resolvePortalPath(String path) async {
    await _getMountPoint();
    final docId = p.basename(p.dirname(path));
    try {
      final hostPaths = await _portal.getHostPaths([docId]);
      final file = hostPaths[docId];
      if (file != null) return file.path;
      log.warning(
        'Documents portal returned no path for $docId. Falling back to original path.',
      );
      return null;
    } on DBusUnknownMethodException catch (e) {
      log.warning(
        'Failed to resolve portal path $path via Documents portal '
        '(${e.runtimeType}): $e — triggering copy fallback.',
      );
      rethrow;
    }
  }

  /// Resolves a local file path for use with PackageKit. For portal FUSE paths,
  /// attempts GetHostPaths first; falls back to copying the file to a
  /// PackageKit-accessible location if the method is unavailable (old glib).
  /// Returns the resolved path and, if a temp copy was made, its path for cleanup.
  Future<({String resolvedPath, String? tempCopy})> _resolveLocalPath(
    String path,
  ) async {
    if (!await _isPortalPath(path)) {
      return (resolvedPath: _getAbsolutePath(path), tempCopy: null);
    }
    try {
      final resolved = await _resolvePortalPath(path);
      return (
        resolvedPath: resolved ?? _getAbsolutePath(path),
        tempCopy: null,
      );
    } on DBusUnknownMethodException catch (_) {
      final copyPath = await _copyToRuntime(path);
      return (resolvedPath: copyPath, tempCopy: copyPath);
    }
  }

  Future<String> _copyToRuntime(String path) async {
    final baseDir = _fs.directory(
      _runtimeDir ??
          io.Platform.environment['XDG_RUNTIME_DIR'] ??
          io.Directory.systemTemp.path,
    );
    final tempDir = await baseDir.createTemp('packagekit-');
    final dest = p.join(tempDir.path, p.basename(path));
    await _fs.file(path).copy(dest);
    return dest;
  }

  Future<void> _deleteTempCopy(String path) async {
    try {
      await _fs.directory(p.dirname(path)).delete(recursive: true);
    } on Exception catch (e) {
      log.warning('Failed to delete temporary file $path: $e');
    }
  }

  /// Resolves package names in a single transaction.
  /// Returns a map of package name to package info.
  /// If [installedOnly] is true, only installed packages are returned.
  Future<Map<String, PackageKitPackageInfo?>> resolve(
    List<String> names, {
    bool installedOnly = false,
    @visibleForTesting String? architecture,
  }) {
    if (names.isEmpty) return Future.value({});
    // Identical requests already running share one transaction.
    final key = '$installedOnly|$architecture|${names.join(',')}';
    var pending = _pendingResolves[key];
    if (pending == null) {
      final started = _resolve(
        names,
        installedOnly: installedOnly,
        architecture: architecture,
      );
      pending = _pendingResolves[key] = started;
      unawaited(
        started
            .then<void>(
              (_) {},
              onError: (_) {},
            )
            .whenComplete(() {
              if (identical(_pendingResolves[key], started)) {
                _pendingResolves.remove(key);
              }
            }),
      );
    }
    return pending.then(Map.of);
  }

  final _pendingResolves =
      <String, Future<Map<String, PackageKitPackageInfo?>>>{};

  Future<Map<String, PackageKitPackageInfo?>> _resolve(
    List<String> names, {
    required bool installedOnly,
    required String? architecture,
  }) async {
    final possibleArchs = [
      architecture ?? await _getNativeArchitecture(),
      'all',
    ];
    final results = {
      for (final name in names) name: null as PackageKitPackageInfo?,
    };
    final generation = _knownPackagesGeneration;

    await _createTransaction(
      action: (transaction) => transaction.resolve(names),
      listener: (event) {
        if (event is PackageKitPackageEvent &&
            possibleArchs.contains(event.packageId.arch) &&
            (!installedOnly || event.info == PackageKitInfo.installed) &&
            // Newer available versions of installed packages are also listed.
            results[event.packageId.name]?.info != PackageKitInfo.installed) {
          results[event.packageId.name] = event;
        }
      },
    ).then(waitTransaction);

    if (!installedOnly && generation == _knownPackagesGeneration) {
      _knownPackages.addAll(results);
    }
    return results;
  }

  Future<PackageKitUpdateDetailEvent?> getUpdateDetails(
    PackageKitPackageId packageId,
  ) async {
    PackageKitUpdateDetailEvent? details;
    await _createTransaction(
      action: (transaction) => transaction.getUpdateDetail([packageId]),
      listener: (event) {
        if (event is PackageKitUpdateDetailEvent) {
          details = event;
        }
      },
    ).then(waitTransaction);
    if (details == null) {
      log.error('Couldn\'t get update details for package $packageId');
    }
    return details;
  }

  /// Returns all packages that have updates available.
  Future<List<PackageKitPackageInfo>> getUpdates() async {
    final updates = <PackageKitPackageInfo>[];
    await _createTransaction(
      action: (transaction) => transaction.getUpdates(),
      listener: (event) {
        /* Skip blocked (e.g. phased) updates — they are not installable
           candidates and attempting to update them fails with
           PackageKitError.packageNotFound. */
        if (event is PackageKitPackageEvent &&
            event.info != PackageKitInfo.blocked) {
          updates.add(event);
        }
      },
    ).then(waitTransaction);
    return updates;
  }

  Future<PackageKitPackageDetails?> getDetailsLocal(String path) async {
    PackageKitPackageDetails? details;
    final (resolvedPath: resolvedPath, tempCopy: tempCopy) =
        await _resolveLocalPath(path);
    try {
      await _createTransaction(
        action: (transaction) => transaction.getDetailsLocal([resolvedPath]),
        listener: (event) {
          if (event is PackageKitDetailsEvent) {
            details = event;
          }
        },
      ).then(waitTransaction);
    } finally {
      if (tempCopy != null) await _deleteTempCopy(tempCopy);
    }
    if (details == null) {
      log.error('Couldn\'t get details for local package $resolvedPath');
    }
    return details;
  }

  /// Returns details for multiple packages in a single transaction.
  Future<Map<String, PackageKitPackageDetails>> getDetails(
    List<PackageKitPackageId> packageIds,
  ) async {
    if (packageIds.isEmpty) return {};

    final results = <String, PackageKitPackageDetails>{};
    await _createTransaction(
      action: (transaction) => transaction.getDetails(packageIds),
      listener: (event) {
        if (event is PackageKitDetailsEvent) {
          results[event.packageId.name] = event;
        }
      },
    ).then(waitTransaction);
    return results;
  }

  /// Returns the files shipped by each of the given packages, keyed by name.
  Future<Map<String, List<String>>> getFiles(
    Iterable<PackageKitPackageId> packageIds,
  ) async {
    if (packageIds.isEmpty) return {};

    final results = <String, List<String>>{};
    await _createTransaction(
      action: (transaction) => transaction.getFiles(packageIds),
      listener: (event) {
        if (event is PackageKitFilesEvent) {
          results[event.packageId.name] = event.fileList;
        }
      },
    ).then(waitTransaction);
    return results;
  }

  /// Returns all installed packages on the system.
  Future<List<PackageKitPackageInfo>> getInstalledPackages({
    @visibleForTesting String? architecture,
  }) async {
    final possibleArchs = [
      architecture ?? await _getNativeArchitecture(),
      'all',
    ];
    final generation = _knownPackagesGeneration;
    final packages = <PackageKitPackageInfo>[];
    await _createTransaction(
      action: (transaction) => transaction.getPackages(
        filter: {PackageKitFilter.installed},
      ),
      listener: (event) {
        if (event is PackageKitPackageEvent) {
          packages.add(event);
        }
      },
    ).then(waitTransaction);
    if (generation == _knownPackagesGeneration) {
      for (final package in packages) {
        if (possibleArchs.contains(package.packageId.arch)) {
          _knownPackages[package.packageId.name] = package;
        }
      }
    }
    return packages;
  }

  Future<void> dispose() async {
    await _nameOwnerSubscription.cancel();
    await _dbus.close();
    await _client.close();
    await _taggedErrorStreamController.close();
    await _mutationController.close();
    await _desktopPortalClient?.close();
  }
}
