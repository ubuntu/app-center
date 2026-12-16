import 'package:app_center/appstream/appstream.dart';
import 'package:app_center/manage/local_deb_providers.dart';
import 'package:app_center/manage/logger.dart';
import 'package:app_center/packagekit/packagekit.dart';
import 'package:app_center/system_kind/system_kind.dart';
import 'package:collection/collection.dart';
import 'package:packagekit/packagekit.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:ubuntu_service/ubuntu_service.dart';

part 'third_party_deb_providers.g.dart';

// Package ID data is `<auto|manual>:<origin>`, e.g. `manual:local`.
// Ubuntu origins are skipped so they can't bypass the compulsory check.
bool _isManualThirdPartyInstall(PackageKitPackageId id) {
  const prefix = 'manual:';
  return id.data.startsWith(prefix) &&
      !id.data.substring(prefix.length).startsWith('ubuntu');
}

bool _hasInstallReason(PackageKitPackageId id) =>
    id.data.startsWith('manual:') || id.data.startsWith('auto:');

// Must stay a path check: the confined snap can't read the host's files.
bool _isDesktopEntry(String path) =>
    path.startsWith('/usr/share/applications/') && path.endsWith('.desktop');

/// Whether a package (by name and version) ships a desktop entry. File lists
/// only change with the version, so lookups are kept for the app's lifetime.
@Riverpod(keepAlive: true)
Map<(String, String), bool> desktopEntryCache(Ref ref) => {};

/// Manually installed third-party packages that have no Appstream component
/// but ship a desktop entry, e.g. Google Chrome, with their PackageKit details.
///
/// Waits for [localDebsProvider] so its PackageKit calls run after those of
/// the regular list, which never waits for this one.
@riverpod
Future<List<LocalDebInfo>> thirdPartyDebPackages(Ref ref) async {
  if (ref.watch(systemKindProvider) == SystemKind.core) return [];
  final packageKit = getService<PackageKitService>();
  // Watch before awaiting: `ref` can't be used once this is disposed.
  final cache = ref.watch(desktopEntryCacheProvider);
  final installedFuture = ref.watch(installedPackagesProvider.future);
  final componentsFuture = ref.watch(componentsByPackageProvider.future);
  await ref.watch(localDebsProvider.future);
  final installed = await installedFuture;
  final componentsByPkg = await componentsFuture;

  if (installed.isNotEmpty &&
      !installed.any((pkg) => _hasInstallReason(pkg.packageId))) {
    log.warning(
      'No installed package ID has a manual:/auto: prefix, '
      'third-party debs are not listed',
    );
  }

  (String, String) key(PackageKitPackageId id) => (id.name, id.version);
  final candidates = installed
      .where(
        (pkg) =>
            _isManualThirdPartyInstall(pkg.packageId) &&
            !componentsByPkg.containsKey(pkg.packageId.name),
      )
      .toList();
  final unknown = candidates
      .map((pkg) => pkg.packageId)
      .where((id) => !cache.containsKey(key(id)))
      .toList();
  if (unknown.isNotEmpty) {
    try {
      final files = await packageKit.getFiles(unknown);
      for (final id in unknown) {
        cache[key(id)] = files[id.name]?.any(_isDesktopEntry) ?? false;
      }
    } on Exception catch (e) {
      log.warning('Could not list files of installed packages: $e');
    }
  }

  final apps = candidates
      .where((pkg) => cache[key(pkg.packageId)] ?? false)
      .toList();
  final details = apps.isEmpty
      ? const <String, PackageKitDetailsEvent>{}
      : await packageKit.getDetails(
          apps.map((pkg) => pkg.packageId).toList(),
        );
  return [
    for (final pkg in apps)
      LocalDebInfo(
        id: pkg.packageId.name,
        packageInfo: pkg,
        details: details[pkg.packageId.name],
      ),
  ];
}

/// [thirdPartyDebPackagesProvider] with the PackageKit transaction running
/// for each package. The installed apps list merges these in once they are
/// ready and rebuilds to show a running transaction's progress.
///
/// Refresh of the installed packages is handled by [localDebsProvider], which
/// also keeps this provider up to date through [thirdPartyDebPackagesProvider].
/// This only rebuilds when a transaction on a package it shows ends without
/// changing the installed set, e.g. a removal cancelled before it did anything.
@riverpod
Future<List<LocalDebInfo>> thirdPartyDebs(Ref ref) async {
  if (ref.watch(systemKindProvider) == SystemKind.core) return [];
  final packageKit = getService<PackageKitService>();
  var debs = const <LocalDebInfo>[];
  // Subscribe before awaiting so the cleanup is registered even if this
  // provider is disposed while the packages are still being discovered.
  final subscription = packageKit.mutationEvents
      .where((m) => m.isTerminal)
      .listen((m) {
        final shown = debs.any(
          (deb) => m.packageIds.any(
            (id) => id.name == deb.packageInfo.packageId.name,
          ),
        );
        if (shown) {
          ref.invalidateSelf();
        }
      });
  ref.onDispose(subscription.cancel);
  debs = await ref.watch(thirdPartyDebPackagesProvider.future);
  final activeMutations = packageKit.activeMutations;

  return debs.map((deb) {
    final mutation = activeMutations.firstWhereOrNull(
      (m) => m.affects(deb.packageInfo.packageId.name),
    );
    return deb.copyWith(
      activeTransactionId: mutation?.transactionId,
      activeTransactionKind: mutation?.kind,
    );
  }).toList();
}
