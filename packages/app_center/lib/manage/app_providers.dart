import 'package:app_center/l10n.dart';
import 'package:app_center/manage/local_deb_providers.dart';
import 'package:app_center/manage/local_deb_updates_model.dart';
import 'package:app_center/manage/local_snap_providers.dart';
import 'package:app_center/manage/logger.dart';
import 'package:app_center/manage/manage_app_data.dart';
import 'package:app_center/manage/snap_updates_model.dart';
import 'package:app_center/manage/third_party_deb_providers.dart';
import 'package:app_center/packagekit/packagekit.dart';
import 'package:app_center/providers/error_stream_provider.dart';
import 'package:app_center/system_kind/system_kind.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:snapd/snapd.dart';
import 'package:ubuntu_service/ubuntu_service.dart';

part 'app_providers.g.dart';

/// Filter for showing apps by package type.
enum PackageTypeFilter {
  all,
  snap,
  deb;

  String localize(AppLocalizations l10n) {
    return switch (this) {
      PackageTypeFilter.all => l10n.managePagePackageTypeAll,
      PackageTypeFilter.snap => l10n.managePagePackageTypeSnap,
      PackageTypeFilter.deb => l10n.managePagePackageTypeDeb,
    };
  }
}

/// Controls the package type filter for the installed apps list.
final packageTypeFilterProvider = StateProvider<PackageTypeFilter>(
  (_) => PackageTypeFilter.all,
);

/// Controls the sort order for the installed apps list.
final appSortOrderProvider = StateProvider<AppSortOrder>(
  (_) => AppSortOrder.alphabeticalAsc,
);

/// Snaps that finished updating, each with the cached local snap list that
/// does not know about it yet, keyed by snap name.
///
/// Rebuilding [InstalledApps] reads that cached list, so without this an
/// updated snap would go back to its old version. Invalidating the list
/// instead would reload it and make the page flicker. An entry only applies to
/// the very list it was recorded against, so it is dropped once the list is
/// reloaded.
final refreshedSnapsProvider =
    StateProvider<Map<String, ({SnapListState cache, Snap snap})>>((_) => {});

/// Replaces the snaps of [cached] that [refreshedSnapsProvider] knows are
/// stale.
SnapListState withRefreshedSnaps(
  SnapListState cached,
  Map<String, ({SnapListState cache, Snap snap})> refreshed,
) => cached.copyWith(
  snaps: cached.snaps.map((snap) {
    final fresh = refreshed[snap.name];
    return fresh != null && identical(fresh.cache, cached) ? fresh.snap : snap;
  }),
);

/// Combines snap and deb updates into a single sorted list of apps with
/// pending updates, used to populate the "Updates" section of the manage page.
@riverpod
Future<List<ManageAppData>> appUpdates(Ref ref) async {
  final snapUpdates = await ref.watch(snapUpdatesModelProvider.future);
  final cachedLocalSnaps = await ref.watch(localSnapsProvider.future);
  final debUpdates = await ref.watch(localDebUpdatesModelProvider.future);
  final localSnaps = withRefreshedSnaps(
    cachedLocalSnaps,
    ref.read(refreshedSnapsProvider),
  );

  // `snapUpdatesModelProvider` lists the refresh candidates from the store, so
  // each of those carries the version on offer, not the one installed. Pair it
  // with the local snap so the tile can show installed → available. Using the
  // store snap for both sides prints the new version twice.
  final snapApps = snapUpdates.snaps.map((storeSnap) {
    final installed = localSnaps.getSnap(storeSnap.name);
    return ManageAppData.snap(
      snap: installed ?? storeSnap,
      updateVersion: storeSnap.version,
    );
  });

  final debApps = debUpdates.map((deb) => ManageAppData.localDeb(debInfo: deb));

  return [...snapApps, ...debApps]..sort(
    (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
  );
}

/// Manages the list of installed apps (snaps and debs) that do not have
/// pending updates. Supports filtering by name, toggling system app visibility,
/// sorting, and removing deb packages via PackageKit.
@riverpod
class InstalledApps extends _$InstalledApps {
  /// Unfiltered list of all installed apps. Filtering is applied on top of this.
  late List<ManageAppData> _allApps;
  PackageKitService get _packageKit => getService<PackageKitService>();

  /// Builds the installed apps list by combining local snaps (excluding those
  /// with pending refreshes) and local debs (excluding those with updates).
  /// Third-party debs are merged in once their own, separate load is ready.
  /// Registers listeners to re-apply filters when filter/sort state changes.
  @override
  Future<List<ManageAppData>> build() async {
    final cachedLocalSnaps = await ref.watch(localSnapsProvider.future);
    final debs = await ref.watch(localDebsProvider.future);
    final refreshableSnaps = (await ref.read(
      snapUpdatesModelProvider.future,
    )).snaps.map((s) => s.name);
    // Read after the last await: an update that finishes while this rebuild is
    // running patches the list before the rebuild replaces it.
    final snapListState = withRefreshedSnaps(
      cachedLocalSnaps,
      ref.read(refreshedSnapsProvider),
    );

    final snapApps = snapListState.snaps
        .where((s) => !refreshableSnaps.contains(s.name))
        .map(
          (snap) => ManageAppData.snap(
            snap: snap,
            updateVersion: ref.watch(updateVersionProvider(snap.name)),
          ),
        );

    // Not awaited: the list shows up first and the third-party debs are
    // merged in once they are discovered. Only data changes rebuild this list,
    // so the third-party load arriving later doesn't blank the existing apps.
    final thirdPartyDebs =
        ref.watch(thirdPartyDebsProvider.select((s) => s.value)) ?? const [];
    final debApps = [
      ...debs.where((deb) => !deb.hasUpdate),
      ...thirdPartyDebs,
    ].map((deb) => ManageAppData.localDeb(debInfo: deb));

    _allApps = [...snapApps, ...debApps];

    void refreshFunction(_, _) => _applyFilters();
    ref.listen(localSnapFilterProvider, refreshFunction);
    ref.listen(showLocalSystemAppsProvider, refreshFunction);
    ref.listen(appSortOrderProvider, refreshFunction);
    ref.listen(packageTypeFilterProvider, refreshFunction);

    return _applyFilters(updateState: false);
  }

  /// Filters [_allApps] by search text, package type, system app visibility,
  /// and sort order.
  /// When [updateState] is true, also pushes the result to the provider state.
  List<ManageAppData> _applyFilters({bool updateState = true}) {
    final filter = ref.read(localSnapFilterProvider).toLowerCase();
    final showSystemApps = ref.read(showLocalSystemAppsProvider);
    final sortOrder = ref.read(appSortOrderProvider);
    final packageType = ref.read(systemKindProvider) == SystemKind.core
        ? PackageTypeFilter.all
        : ref.read(packageTypeFilterProvider);

    final filtered = _allApps
        .where(
          (app) => filter.isEmpty || app.name.toLowerCase().contains(filter),
        )
        .where(
          (app) => switch (packageType) {
            PackageTypeFilter.all => true,
            PackageTypeFilter.snap => app is ManageSnapData,
            PackageTypeFilter.deb => app is ManageDebData,
          },
        )
        .where((app) => showSystemApps || app.isLaunchable)
        .sortedApps(sortOrder);

    if (updateState) {
      state = AsyncData(filtered);
    }

    return filtered;
  }

  // Deb lifecycle actions (remove, cancel, add) live here because there is no
  // per-deb notifier equivalent to `SnapModel`. Since `InstalledApps` owns the
  // list that these actions mutate, it also handles the PackageKit transactions.

  /// Adds an updated deb to the installed apps list without reloading the
  /// whole provider. Used when a deb finishes updating to move it from the
  /// updates list to the installed list.
  void addDebToList(LocalDebInfo debInfo) {
    _allApps = [..._allApps, ManageAppData.localDeb(debInfo: debInfo)];
    _applyFilters();
  }

  /// Removes a deb package via PackageKit, tracks the transaction in state,
  /// and removes the app from the list once the transaction completes.
  /// Failures are reported to the error stream and clear the transaction state
  /// so the UI doesn't get stuck.
  Future<void> removeDeb(String debId) async {
    if (!state.hasValue) return;
    final app = _allApps.firstWhere((a) => a.id == debId);
    final debInfo = (app as ManageDebData).debInfo;
    int? transactionId;
    try {
      transactionId = await _packageKit.remove(
        debInfo.packageInfo.packageId,
        allowDeps: true,
      );
      log.info('Remove transaction started: $transactionId for $debId');
      _updateDebTransactionId(debId, transactionId);
      await _packageKit.waitTransaction(transactionId);
      log.info('Remove transaction completed: $transactionId for $debId');
      _removeDebFromList(debId);
    } on PackageKitTransactionCancelled {
      // Dismissing the polkit prompt is not an error.
    } on Exception catch (e) {
      log.warning('Remove transaction failed: $transactionId for $debId: $e');
      final failure = transactionFailureError(_packageKit, transactionId, e);
      ref.read(errorStreamControllerProvider).add(failure);
    } finally {
      // Always clear the transaction state, even if cancelled or failed
      _updateDebTransactionId(debId, null);
    }
  }

  /// Cancels an in-progress PackageKit removal transaction for the given deb.
  Future<void> cancelDebTransaction(String debId) async {
    if (!state.hasValue) return;
    final app = _allApps.firstWhere((a) => a.id == debId);
    final debInfo = (app as ManageDebData).debInfo;
    if (debInfo.activeTransactionId == null) return;
    await _packageKit.cancelTransaction(debInfo.activeTransactionId!);
    _updateDebTransactionId(debId, null);
  }

  /// Adds a freshly updated snap to the installed list without reloading, and
  /// remembers it so that a later rebuild doesn't bring back the old version.
  void addSnapToList(Snap snap) {
    if (!state.hasValue) return;
    final cache = ref.read(localSnapsProvider).value;
    if (cache != null) {
      ref.read(refreshedSnapsProvider.notifier).state = {
        ...ref.read(refreshedSnapsProvider),
        snap.name: (cache: cache, snap: snap),
      };
    }
    _allApps = [
      ..._allApps.where(
        (app) => app is! ManageSnapData || app.snap.name != snap.name,
      ),
      ManageAppData.snap(snap: snap),
    ];
    _applyFilters();
  }

  /// Removes a deb from [_allApps] and re-applies filters.
  void _removeDebFromList(String debId) {
    _allApps = _allApps.where((app) => app.id != debId).toList();
    _applyFilters();
  }

  /// Updates the active transaction for a deb in [_allApps] and re-applies
  /// filters, used to track which PackageKit removal is running.
  void _updateDebTransactionId(String debId, int? transactionId) {
    _allApps = _allApps.map((app) {
      if (app.id == debId && app is ManageDebData) {
        return ManageAppData.localDeb(
          debInfo: app.debInfo.copyWith(
            activeTransactionId: transactionId,
            activeTransactionKind: transactionId == null
                ? null
                : PackageKitMutationKind.remove,
          ),
        );
      }
      return app;
    }).toList();
    _applyFilters();
  }
}
