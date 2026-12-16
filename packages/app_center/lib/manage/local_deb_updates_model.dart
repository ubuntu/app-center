import 'dart:async';

import 'package:app_center/appstream/appstream.dart';
import 'package:app_center/manage/app_providers.dart';
import 'package:app_center/manage/local_deb_providers.dart';
import 'package:app_center/manage/logger.dart';
import 'package:app_center/packagekit/packagekit.dart';
import 'package:app_center/providers/error_stream_provider.dart';
import 'package:app_center/system_kind/system_kind.dart';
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
    if (ref.read(systemKindProvider) == SystemKind.core) return;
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
      final onlyTrusted = await _packageKit.isTrusted(updateId);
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
      _updateTransactionId(debId, transactionId);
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
         but propagate it so callers like [updateAll] can stop the batch
         instead of triggering another authentication prompt. */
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
      _updateTransactionId(debId, null);
    }
  }

  /// Cancels an in-progress PackageKit transaction for the given deb.
  Future<void> cancelTransaction(String debId) async {
    if (!state.hasValue) return;
    final deb = state.value!.where((d) => d.id == debId).firstOrNull;
    if (deb?.activeTransactionId == null) {
      if (_isPreparing(debId)) _cancelRequested.add(debId);
      return;
    }
    await _packageKit.cancelTransaction(deb!.activeTransactionId!);
    _updateTransactionId(debId, null);
  }

  /// Updates all debs with pending updates sequentially. Collects any errors
  /// per-deb and reports them to the error stream after all updates complete.
  /// A user-initiated cancellation stops the whole batch.
  Future<void> updateAll() async {
    if (!state.hasValue) return;
    final debIds = state.value!
        .where((d) => d.hasUpdate)
        .map((d) => d.id)
        .toList();
    if (debIds.isEmpty) return;

    final errors = <String, Exception>{};
    _batchCancelled = false;
    ref.read(currentlyUpdatingAllDebsProvider.notifier).state = debIds;

    for (final debId in debIds) {
      if (_batchCancelled) break;
      try {
        await updateDeb(debId);
      } on PackageKitTransactionCancelled {
        /* The user cancelled the batch — starting the next deb's transaction
           would prompt for authentication again. */
        break;
      } on Exception catch (e) {
        errors[debId] = e;
      }
    }

    _batchCancelled = false;
    ref.read(currentlyUpdatingAllDebsProvider.notifier).state = [];
    if (errors.isNotEmpty) {
      for (final error in errors.values) {
        ref.read(errorStreamControllerProvider).add(error);
      }
    }
    // Update transactions ending mid-batch don't reload these, see
    // [reloadsInstalledPackages].
    ref.invalidate(installedPackagesProvider);
    ref.invalidate(debsWithUpdatesProvider);
  }

  /// Cancels all in-progress transactions for the current bulk update.
  /// Logs warnings for any cancellations that fail.
  Future<void> cancelAll() async {
    final debIds = ref.read(currentlyUpdatingAllDebsProvider);
    if (debIds.isEmpty) return;

    _batchCancelled = true;
    for (final debId in debIds) {
      try {
        await cancelTransaction(debId);
      } on Exception catch (e) {
        log.warning('Failed to cancel transaction for $debId: $e');
      }
    }

    ref.read(currentlyUpdatingAllDebsProvider.notifier).state = [];
  }

  /// Updates the active transaction for a deb in the current state,
  /// used to track which PackageKit update is running for a given deb.
  void _updateTransactionId(String debId, int? transactionId) {
    if (!state.hasValue) return;
    state = AsyncData(
      state.value!.map((d) {
        if (d.id == debId) {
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
