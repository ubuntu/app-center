import 'package:app_center/appstream/appstream.dart';
import 'package:app_center/packagekit/packagekit.dart';
import 'package:app_center/system_kind/system_kind.dart';
import 'package:appstream/appstream.dart';
import 'package:collection/collection.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:freezed_annotation/freezed_annotation.dart';
import 'package:packagekit/packagekit.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:ubuntu_service/ubuntu_service.dart';

part 'local_deb_providers.freezed.dart';
part 'local_deb_providers.g.dart';

/// Tracks the IDs of debs currently being updated by
/// `LocalDebUpdatesModel.updateAll`. Empty when no bulk update is in progress.
///
/// Lives here rather than in `local_deb_updates_model.dart` so the providers
/// below can read it without importing that model back, which would be a cycle.
final currentlyUpdatingAllDebsProvider = StateProvider<List<String>>((_) => []);

/// Debs whose update was requested but has no transaction yet, e.g. while its
/// trust is being checked.
final preparingDebUpdatesProvider = StateProvider<Set<String>>((_) => {});

/// Tracks whether a silent deb updates check is in progress.
final isSilentlyCheckingDebUpdatesProvider = StateProvider<bool>((_) => false);

/// Information about a locally installed deb package.
///
/// This local representation batches data fetching for all installed debs,
/// avoiding the per-package API calls that the deb model would require.
///
/// Combines data from multiple sources:
/// - [component]: Appstream metadata (name, icon, description), null for
///   third-party debs
/// - [packageInfo]: PackageKit package info (version, architecture)
/// - [details]: PackageKit details (size, description) - fetched separately
/// - [updateVersion]: Available update version, if any
/// - [activeTransactionId] and [activeTransactionKind]: Track an ongoing
///   install/remove/update operation
@freezed
abstract class LocalDebInfo with _$LocalDebInfo {
  factory LocalDebInfo({
    required String id,
    required PackageKitPackageEvent packageInfo,
    AppstreamComponent? component,
    PackageKitPackageId? updatePackageId,
    PackageKitDetailsEvent? details,
    int? activeTransactionId,
    PackageKitMutationKind? activeTransactionKind,
  }) = _LocalDebInfo;

  const LocalDebInfo._();

  bool get hasUpdate => updatePackageId != null;
  String? get updateVersion => updatePackageId?.version;

  /// Whether this deb has an Appstream entry (user-facing app vs system package).
  bool get hasAppstreamEntry => component != null;

  /// Returns true if this package is compulsory for any of the given [desktops].
  bool isCompulsoryFor(List<String> desktops) =>
      component?.isCompulsoryFor(desktops) ?? false;

  /// Returns the release date for the currently installed version from
  /// AppStream metadata, or the most recent release date if no exact match.
  DateTime? get releaseDate {
    final installedVersion = packageInfo.packageId.version;
    // Try to find exact version match
    final matchingRelease = component?.releases.firstWhereOrNull(
      (r) => r.version == installedVersion,
    );
    if (matchingRelease?.date != null) {
      return matchingRelease!.date;
    }
    // Fall back to most recent release date
    return component?.releases
        .map((r) => r.date)
        .whereType<DateTime>()
        .maxOrNull;
  }
}

/// Returns all installed packages from PackageKit.
@riverpod
Future<List<PackageKitPackageEvent>> installedPackages(Ref ref) async {
  final packageKit = getService<PackageKitService>();
  await packageKit.activateService();
  if (!packageKit.isAvailable) return [];
  return packageKit.getInstalledPackages();
}

/// Returns a map of package name -> update package ID.
@riverpod
Future<Map<String, PackageKitPackageId>> debsWithUpdates(Ref ref) async {
  final packageKit = getService<PackageKitService>();
  await packageKit.activateService();
  if (!packageKit.isAvailable) return {};
  final updates = await packageKit.getUpdates();
  return {for (final u in updates) u.packageId.name: u.packageId};
}

/// Whether the end of [mutation] should reload [installedPackagesProvider]
/// and [debsWithUpdatesProvider]. A cancelled transaction changed nothing, and
/// `LocalDebUpdatesModel.updateAll` reloads once its own batch of updates is
/// done — only update transactions are held back that long. A removal or an
/// install ending mid-batch changed the installed set, so the lists must
/// follow it right away instead of rebuilding from stale data.
bool reloadsInstalledPackages(Ref ref, PackageKitMutation mutation) =>
    mutation.isTerminal &&
    mutation.outcome != PackageKitMutationOutcome.cancelled &&
    (mutation.kind != PackageKitMutationKind.update ||
        ref.read(currentlyUpdatingAllDebsProvider).isEmpty);

/// Aggregates installed deb packages, filtered to only those with Appstream
/// entries. Third-party debs are listed separately, see
/// `thirdPartyDebsProvider`.
///
/// Combines data from:
/// 1. [installedPackagesProvider] - all installed packages
/// 2. [componentsByPackageProvider] - filters to packages with Appstream entries
/// 3. [debsWithUpdatesProvider] - update version info
/// 4. PackageKit details - size and description
///
/// Refreshes when any PackageKit transaction ends, wherever in App Center it
/// was started.
@riverpod
Future<List<LocalDebInfo>> localDebs(Ref ref) async {
  if (ref.watch(systemKindProvider) == SystemKind.core) return [];
  final packageKit = getService<PackageKitService>();
  var debs = const <LocalDebInfo>[];
  // Subscribe before awaiting so a transaction ending mid-build isn't missed.
  final subscription = packageKit.mutationEvents
      .where((m) => m.isTerminal)
      .listen((m) {
        if (reloadsInstalledPackages(ref, m)) {
          ref.invalidate(installedPackagesProvider);
          ref.invalidate(debsWithUpdatesProvider);
        } else if (debs.any((d) => d.activeTransactionId == m.transactionId)) {
          // Nothing changed, but the list still shows the transaction.
          ref.invalidateSelf();
        }
      });
  ref.onDispose(subscription.cancel);
  final installedFuture = ref.watch(installedPackagesProvider.future);
  final componentsFuture = ref.watch(componentsByPackageProvider.future);
  final updatesFuture = ref.watch(debsWithUpdatesProvider.future);
  final installed = await installedFuture;
  final componentsByPkg = await componentsFuture;
  final updatesMap = await updatesFuture;

  final guiPackages = installed
      .where((pkg) => componentsByPkg.containsKey(pkg.packageId.name))
      .toList();
  final details = await packageKit.getDetails(
    guiPackages.map((p) => p.packageId).toList(),
  );
  // A rebuild mid-transaction must keep the progress and Cancel controls.
  final activeMutations = packageKit.activeMutations;

  debs = guiPackages.map((pkg) {
    final name = pkg.packageId.name;
    final component = componentsByPkg[name]!;
    final mutation = activeMutations.firstWhereOrNull((m) => m.affects(name));
    return LocalDebInfo(
      id: component.id,
      packageInfo: pkg,
      component: component,
      details: details[name],
      updatePackageId: updatesMap[name],
      activeTransactionId: mutation?.transactionId,
      activeTransactionKind: mutation?.kind,
    );
  }).toList();
  return debs;
}
