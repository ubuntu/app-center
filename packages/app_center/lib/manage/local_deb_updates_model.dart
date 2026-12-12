import 'dart:async';

import 'package:app_center/appstream/appstream.dart';
import 'package:app_center/manage/app_providers.dart';
import 'package:app_center/manage/local_deb_providers.dart';
import 'package:app_center/manage/logger.dart';
import 'package:app_center/packagekit/packagekit.dart';
import 'package:app_center/providers/error_stream_provider.dart';
import 'package:collection/collection.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:ubuntu_service/ubuntu_service.dart';

part 'local_deb_updates_model.g.dart';

/// Manages the list of locally-installed deb packages that have available
/// updates, and exposes actions to update or cancel individual or bulk updates
/// via PackageKit.
@Riverpod(keepAlive: true)
class LocalDebUpdatesModel extends _$LocalDebUpdatesModel {
  late final _packageKit = getService<PackageKitService>();

  bool _isPreparing(String debId) =>
      ref.read(preparingDebUpdatesProvider).contains(debId);

  void _setPreparing(String debId, {required bool preparing}) {
    final notifier = ref.read(preparingDebUpdatesProvider.notifier);
    final next = {...notifier.state};
    if (preparing ? !next.add(debId) : !next.remove(debId)) return;
    notifier.state = next;
  }

  /// Debs whose update must not start once their trust check finishes.
  final _cancelRequested = <String>{};

  /// Set by [cancelAll] while a batch runs, reset when [updateAll] starts and
  /// ends.
  bool _batchCancelled = false;

  /// Builds the initial state by filtering local debs to only those with
  /// pending updates.
  @override
  Future<List<LocalDebInfo>> build() async {
    final debs = await ref.watch(localDebsProvider.future);
    return debs.where((deb) => deb.hasUpdate).toList();
  }

  /// Removes a deb from the update list (e.g. after it has been updated).
  void removeFromList(String debId) {
    if (!state.hasValue) return;
    state = AsyncData(state.value!.where((d) => d.id != debId).toList());
  }

  /// Silently checks for deb updates without invalidating the UI.
  /// Only updates the state if the list of updates has changed.
  Future<void> silentUpdatesCheck() async {
    await _packageKit.activateService();
    if (!_packageKit.isAvailable) return;
    ref.read(isSilentlyCheckingDebUpdatesProvider.notifier).state = true;
    try {
      final updatesMap = await _packageKit.getUpdates();
      final installed = await ref.read(installedPackagesProvider.future);
      final componentsByPkg = await ref.read(
        componentsByPackageProvider.future,
      );

      // Build map of package name -> update package ID
      final newUpdatesMap = {
        for (final u in updatesMap) u.packageId.name: u.packageId,
      };

      // Filter to packages with Appstream entries that have updates
      final guiPackagesWithUpdates = installed
          .where(
            (pkg) =>
                componentsByPkg.containsKey(pkg.packageId.name) &&
                newUpdatesMap.containsKey(pkg.packageId.name),
          )
          .toList();

      final packageIds = guiPackagesWithUpdates
          .map((p) => p.packageId)
          .toList();
      final details = packageIds.isNotEmpty
          ? await _packageKit.getDetails(packageIds)
          : <String, PackageKitPackageDetails>{};

      final newDebsList = guiPackagesWithUpdates.map((pkg) {
        final name = pkg.packageId.name;
        final component = componentsByPkg[name];
        return LocalDebInfo(
          id: component?.id ?? name,
          packageInfo: pkg,
          component: component,
          details: details[name],
          updatePackageId: newUpdatesMap[name],
        );
      }).toList();

      // Only update if list changed
      final currentIds = state.value?.map((d) => d.id).toSet() ?? {};
      final newIds = newDebsList.map((d) => d.id).toSet();
      if (!const SetEquality<String>().equals(currentIds, newIds)) {
        state = AsyncData(newDebsList);
      }
    } finally {
      ref.read(isSilentlyCheckingDebUpdatesProvider.notifier).state = false;
    }
  }

  /// Updates a single deb package by starting a PackageKit transaction,
  /// waiting for it to complete, then moving the deb from the updates list
  /// to the installed apps list. Failures are reported to the error stream
  /// and clear the transaction state so the UI doesn't get stuck.
  Future<void> updateDeb(String debId) async {
    if (!state.hasValue) return;
    // A reload during the batch (e.g. another package was removed) can rebuild
    // the list without a deb that no longer has an update to install.
    final deb = state.value!.where((d) => d.id == debId).firstOrNull;
    if (deb == null || deb.updatePackageId == null) return;
    // A second request while this deb is being prepared or updated does
    // nothing, e.g. Update All pressed during a single update.
    if (_isPreparing(debId) || deb.activeTransactionId != null) return;
    int? transactionId;
    _cancelRequested.remove(debId);
    _setPreparing(debId, preparing: true);
    try {
      final updateId = deb.updatePackageId!;
      final onlyTrusted = await _packageKit.isTrusted([updateId]);
      /* The trust check runs before the transaction exists, so a cancel that
         arrives meanwhile has no transaction id to act on. */
      if (_batchCancelled || _cancelRequested.remove(debId)) {
        log.info('Update cancelled before it started for $debId');
        throw PackageKitTransactionCancelled('Cancelled before it started');
      }
      transactionId = await _packageKit.update(
        updateId,
        onlyTrusted: onlyTrusted,
      );
      // Cancelled while the transaction was being created.
      if (_batchCancelled || _cancelRequested.remove(debId)) {
        await _packageKit.cancelTransaction(transactionId);
        throw PackageKitTransactionCancelled('Cancelled before it started');
      }
      _setPreparing(debId, preparing: false);
      log.info('Update transaction started: $transactionId for $debId');
      _updateTransactionId([debId], transactionId);
      await _packageKit.waitTransaction(transactionId);
      log.info('Update transaction completed: $transactionId for $debId');
      removeFromList(debId);
      // Add the updated deb to the installed apps list (with update cleared)
      final updatedDeb = deb.copyWith(
        updatePackageId: null,
        activeTransactionId: null,
        activeTransactionKind: null,
      );
      ref.read(installedAppsProvider.notifier).addDebToList(updatedDeb);
    } on PackageKitTransactionCancelled {
      /* User cancelled (e.g. dismissed the polkit dialog) — not an error,
         but propagate it so callers can tell it apart from a completed
         update. */
      log.info('Update transaction cancelled: $transactionId for $debId');
      rethrow;
    } on Exception catch (e) {
      log.warning('Update transaction failed: $transactionId for $debId: $e');
      final failure = transactionFailureError(_packageKit, transactionId, e);
      ref.read(errorStreamControllerProvider).add(failure);
    } finally {
      // Always clear the transaction state, even if cancelled or failed
      _setPreparing(debId, preparing: false);
      _cancelRequested.remove(debId);
      _updateTransactionId([debId], null);
    }
  }

  /// Cancels an in-progress PackageKit transaction for the given deb.
  Future<void> cancelTransaction(String debId) async {
    if (!state.hasValue) return;
    final deb = state.value!.where((d) => d.id == debId).firstOrNull;
    if (deb?.activeTransactionId == null) {
      if (!_isPreparing(debId)) return;
      // A deb of the running batch has no transaction of its own to cancel.
      if (ref.read(currentlyUpdatingAllDebsProvider).contains(debId)) {
        _batchCancelled = true;
      } else {
        _cancelRequested.add(debId);
      }
      return;
    }
    final cancelled = await _cancel(deb!.activeTransactionId!);
    // A batch keeps running for a while after being cancelled, so its rows stay
    // busy until [updateAll] clears them.
    if (cancelled &&
        !ref.read(currentlyUpdatingAllDebsProvider).contains(debId)) {
      _updateTransactionId([debId], null);
    }
  }

  /// Requests the cancellation of a transaction. PackageKit rejects it once the
  /// transaction can no longer be cancelled, e.g. it is already cancelling,
  /// which is not worth an error dialog.
  Future<bool> _cancel(int transactionId) async {
    try {
      await _packageKit.cancelTransaction(transactionId);
      return true;
    } on Exception catch (e) {
      log.warning('Failed to cancel transaction $transactionId: $e');
      return false;
    }
  }

  /// Updates all debs with pending updates in a single PackageKit transaction,
  /// so apt runs once and at most one untrusted prompt is shown. Progress and
  /// errors are per batch rather than per deb: a failure is reported once and
  /// leaves every deb of the batch in the updates list.
  Future<void> updateAll() async {
    if (!state.hasValue) return;
    // A deb that is already being updated keeps its own transaction.
    final debs = state.value!
        .where(
          (d) =>
              d.hasUpdate &&
              d.updatePackageId != null &&
              d.activeTransactionId == null &&
              !_isPreparing(d.id),
        )
        .toList();
    if (debs.isEmpty) return;

    final debIds = debs.map((d) => d.id).toList();
    final packageIds = debs.map((d) => d.updatePackageId!).toList();
    _batchCancelled = false;
    ref.read(currentlyUpdatingAllDebsProvider.notifier).state = debIds;
    for (final debId in debIds) {
      _setPreparing(debId, preparing: true);
    }

    int? transactionId;
    try {
      final onlyTrusted = await _packageKit.isTrusted(packageIds);
      if (_batchCancelled) {
        log.info('Update batch cancelled before it started: $debIds');
        return;
      }
      transactionId = await _packageKit.updateAllPackages(
        packageIds,
        onlyTrusted: onlyTrusted,
      );
      if (_batchCancelled) await _cancel(transactionId);
      log.info('Update transaction started: $transactionId for $debIds');
      _updateTransactionId(debIds, transactionId);
      for (final debId in debIds) {
        _setPreparing(debId, preparing: false);
      }
      await _packageKit.waitTransaction(transactionId);
      log.info('Update transaction completed: $transactionId for $debIds');
      for (final deb in debs) {
        removeFromList(deb.id);
        // Add the updated deb to the installed apps list (update cleared)
        ref
            .read(installedAppsProvider.notifier)
            .addDebToList(
              deb.copyWith(
                updatePackageId: null,
                activeTransactionId: null,
                activeTransactionKind: null,
              ),
            );
      }
    } on PackageKitTransactionCancelled {
      log.info('Update transaction cancelled: $transactionId for $debIds');
    } on Exception catch (e) {
      log.warning('Update transaction failed: $transactionId for $debIds: $e');
      ref
          .read(errorStreamControllerProvider)
          .add(transactionFailureError(_packageKit, transactionId, e));
    } finally {
      for (final debId in debIds) {
        _setPreparing(debId, preparing: false);
      }
      _updateTransactionId(debIds, null);
      _batchCancelled = false;
      ref.read(currentlyUpdatingAllDebsProvider.notifier).state = [];
      // Update transactions ending mid-batch don't reload these, see
      // [reloadsInstalledPackages].
      ref.invalidate(installedPackagesProvider);
      ref.invalidate(debsWithUpdatesProvider);
    }
  }

  /// Cancels the in-progress transaction of the current bulk update.
  ///
  /// The transaction is looked up among PackageKit's active mutations rather
  /// than on the tiles: it exists, and can be cancelled, before
  /// `updateAllPackages` returns its id (e.g. while the authentication prompt
  /// is open). If it does not exist yet, [updateAll] sees [_batchCancelled].
  Future<void> cancelAll() async {
    final debIds = ref.read(currentlyUpdatingAllDebsProvider);
    if (debIds.isEmpty || !state.hasValue) return;
    _batchCancelled = true;

    final names = state.value!
        .where((d) => debIds.contains(d.id))
        .map((d) => d.updatePackageId?.name)
        .nonNulls
        .toSet();
    final transactionIds = {
      ..._packageKit.activeMutations
          .where(
            (m) =>
                m.kind == PackageKitMutationKind.update &&
                !m.isTerminal &&
                names.any(m.affects),
          )
          .map((m) => m.transactionId),
      ...state.value!
          .where((d) => debIds.contains(d.id))
          .map((d) => d.activeTransactionId)
          .nonNulls,
    };
    // [updateAll] clears the batch once its transaction ends.
    for (final transactionId in transactionIds) {
      await _cancel(transactionId);
    }
  }

  /// Updates the active transaction for a deb in the current state,
  /// used to track which PackageKit update is running for a given deb.
  void _updateTransactionId(Iterable<String> debIds, int? transactionId) {
    if (!state.hasValue) return;
    state = AsyncData(
      state.value!.map((d) {
        if (debIds.contains(d.id)) {
          return d.copyWith(
            activeTransactionId: transactionId,
            activeTransactionKind: transactionId == null
                ? null
                : PackageKitMutationKind.update,
          );
        }
        return d;
      }).toList(),
    );
  }
}
