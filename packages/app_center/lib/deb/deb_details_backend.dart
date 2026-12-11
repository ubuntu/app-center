import 'package:app_center/apps/app_details_entry.dart';
import 'package:app_center/apps/app_details_state.dart';
import 'package:app_center/apps/apps_utils.dart';
import 'package:app_center/apps/package_details_backend.dart';
import 'package:app_center/appstream/appstream.dart';
import 'package:app_center/deb/deb_model.dart';
import 'package:app_center/mapping/package_source_descriptor.dart';
import 'package:app_center/packagekit/packagekit.dart';
import 'package:app_center/packagekit/packagekit_remove_dialog.dart';
import 'package:app_center/providers/current_desktops_provider.dart';
import 'package:app_center/providers/error_stream_provider.dart';
import 'package:appstream/appstream.dart';
import 'package:collection/collection.dart';
import 'package:flutter/foundation.dart';
import 'package:packagekit/packagekit.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:ubuntu_logger/ubuntu_logger.dart';
import 'package:ubuntu_service/ubuntu_service.dart';

part 'deb_details_backend.g.dart';

final _log = Logger('deb_details_backend');

/// Live PackageKit mutations, including those started elsewhere in the app.
@riverpod
Stream<List<PackageKitMutation>> packageKitMutations(Ref ref) async* {
  final packageKit = getService<PackageKitService>();
  yield packageKit.activeMutations;
  await for (final _ in packageKit.mutationEvents) {
    yield packageKit.activeMutations;
  }
}

@riverpod
Future<ImageRef?> debIcon(Ref ref, String componentId) async {
  final appstream = getService<AppstreamService>();
  await appstream.init();
  final icon = await appstream.getFromId(componentId).iconAsync;
  if (icon == null) return null;
  final uri = Uri.tryParse(icon);
  return uri != null && (uri.scheme == 'http' || uri.scheme == 'https')
      ? ImageRef.network(icon)
      : ImageRef.file(icon);
}

/// Details of exactly [packageId]; `getDetails` keys results by name only.
@riverpod
Future<PackageKitDetailsEvent?> debPackageDetails(
  Ref ref,
  PackageKitPackageId packageId,
) async {
  final details = await getService<PackageKitService>().getDetails([
    packageId,
  ]);
  final match = details[packageId.name];
  return match?.packageId == packageId ? match : null;
}

/// Download size of installing [packageId], including the dependencies it adds.
@riverpod
Future<ByteSize?> debInstallSize(
  Ref ref,
  PackageKitPackageId packageId,
) async {
  final packageKit = getService<PackageKitService>();
  var ids = [packageId];
  try {
    final planned = await packageKit.simulateInstall([packageId]);
    if (planned.isNotEmpty) {
      ids = planned.map((info) => info.packageId).toSet().toList();
    }
  } on Exception catch (error) {
    _log.warning('Could not simulate installing $packageId: $error');
  }

  var bytes = 0;
  // Details are keyed by name, so query architectures separately.
  for (final group in ids.groupListsBy((id) => id.arch).values) {
    final details = await packageKit.getDetails(group);
    if (group.any((id) => !details.containsKey(id.name))) return null;
    bytes += details.values.map((detail) => detail.size).sum;
  }
  return bytes > 0 ? ByteSize(bytes: bytes, kind: SizeKind.download) : null;
}

/// Install state from one `resolve`, ahead of the full deb model.
@riverpod
Future<PackageKitPackageInfo?> debQuickPackageInfo(
  Ref ref,
  String componentId,
) async {
  final component = getService<AppstreamService>().tryGetFromId(componentId);
  if (component == null) return null;
  final name = component.package ?? componentId;
  return (await getService<PackageKitService>().resolve([name]))[name];
}

/// Fresh `resolve` result, or failing that a cached one that can't decide.
({PackageKitPackageInfo? info, bool fresh})? _quickPackageInfo(
  Ref ref,
  String componentId,
  AppstreamComponent component,
) {
  final quick = ref.watch(debQuickPackageInfoProvider(componentId));
  if (quick.hasValue) return (info: quick.value, fresh: true);
  final name = component.package ?? componentId;
  final packageKit = getService<PackageKitService>();
  return packageKit.isPackageCached(name)
      ? (info: packageKit.cachedPackage(name), fresh: false)
      : null;
}

@riverpod
AsyncValue<PackageSourceSnapshot> debSourceSnapshot(
  Ref ref,
  String componentId,
) {
  final model = ref.watch(debModelProvider(componentId));
  final mutations = ref.watch(packageKitMutationsProvider).value ?? const [];
  final icon = ref.watch(debIconProvider(componentId));
  final loading = !model.hasValue && !model.hasError;
  final component = loading
      ? getService<AppstreamService>().tryGetFromId(componentId)
      : null;
  final quick = component == null
      ? null
      : _quickPackageInfo(ref, componentId, component);
  final data = model.value;
  // Simulating the install waits for the model so it doesn't delay it.
  final candidateId = data == null || data.isInstalled
      ? null
      : data.packageInfo?.packageId;
  final installSize = candidateId == null
      ? null
      : ref.watch(debInstallSizeProvider(candidateId));
  final updateId = model.value?.updatePackageId;
  final updateDetails = updateId == null
      ? null
      : ref.watch(debPackageDetailsProvider(updateId));
  final desktops = ref.watch(currentDesktopsProvider);

  if (loading) {
    if (component != null) {
      final snapshot = quick == null
          ? debSnapshotFromComponent(
              componentId,
              component,
              icon: _fieldFromAsync(icon),
            )
          : debSnapshotFromPackageInfo(
              componentId,
              component,
              quick.info,
              mutations: mutations,
              icon: _fieldFromAsync(icon),
              currentDesktops: desktops,
            );
      // A cached state may predate changes made outside the app.
      // ignore: invalid_use_of_internal_member
      return const AsyncLoading<PackageSourceSnapshot>().copyWithPrevious(
        AsyncData(
          quick == null || quick.fresh
              ? snapshot
              : snapshot.copyWith(installState: InstallState.unknown),
        ),
      );
    }
  }

  return mapAsyncValue(
    model,
    (data) => debSnapshotFromData(
      data,
      mutations: mutations,
      icon: _fieldFromAsync(icon),
      installSize: installSize == null
          ? FieldState<ByteSize>.unavailable()
          : _fieldFromAsync(installSize),
      updateSize: updateDetails == null
          ? FieldState<ByteSize>.unavailable()
          : _fieldFromAsync(
              updateDetails.whenData((d) => _size(d, SizeKind.download)),
            ),
      currentDesktops: desktops,
    ),
  );
}

FieldState<T> _fieldFromAsync<T>(AsyncValue<T?> value) {
  if (value.hasValue) return FieldState.fromNullable(value.value);
  return value.hasError ? FieldState<T>.failed() : FieldState<T>.loading();
}

ByteSize? _size(PackageKitDetailsEvent? details, SizeKind kind) {
  final size = details?.size;
  return size == null || size <= 0 ? null : ByteSize(bytes: size, kind: kind);
}

@visibleForTesting
PackageSourceSnapshot debSnapshotFromData(
  DebData data, {
  List<PackageKitMutation> mutations = const [],
  FieldState<ImageRef> icon = const FieldState<ImageRef>.unavailable(),
  FieldState<ByteSize> installSize = const FieldState<ByteSize>.unavailable(),
  FieldState<ByteSize> updateSize = const FieldState<ByteSize>.unavailable(),
  List<String> currentDesktops = const [],
}) => _debSnapshot(
  id: data.id,
  component: data.component,
  packageInfo: data.packageInfo,
  details: data.details,
  updatePackageId: data.updatePackageId,
  activeTransactionId: data.activeTransactionId,
  activeTransactionKind: data.activeTransactionKind,
  isPreparing: data.isPreparing,
  hasUpdate: data.hasUpdate,
  mutations: mutations,
  icon: icon,
  installSize: installSize,
  updateSize: updateSize,
  currentDesktops: currentDesktops,
);

/// Install state from a single `resolve`, before update and size details.
@visibleForTesting
PackageSourceSnapshot debSnapshotFromPackageInfo(
  String id,
  AppstreamComponent component,
  PackageKitPackageInfo? packageInfo, {
  List<PackageKitMutation> mutations = const [],
  FieldState<ImageRef> icon = const FieldState<ImageRef>.unavailable(),
  List<String> currentDesktops = const [],
}) => _debSnapshot(
  id: id,
  component: component,
  packageInfo: packageInfo,
  mutations: mutations,
  icon: icon,
  installSize: const FieldState<ByteSize>.unavailable(),
  currentDesktops: currentDesktops,
);

PackageSourceSnapshot _debSnapshot({
  required String id,
  required AppstreamComponent component,
  required PackageKitPackageInfo? packageInfo,
  required List<PackageKitMutation> mutations,
  required FieldState<ImageRef> icon,
  required FieldState<ByteSize> installSize,
  required List<String> currentDesktops,
  PackageKitDetailsEvent? details,
  PackageKitPackageId? updatePackageId,
  int? activeTransactionId,
  DebTransactionKind? activeTransactionKind,
  FieldState<ByteSize> updateSize = const FieldState<ByteSize>.unavailable(),
  bool isPreparing = false,
  bool hasUpdate = false,
}) {
  final packageId = packageInfo?.packageId;
  final installed = packageInfo?.info == PackageKitInfo.installed;

  PackageRelease? release(
    PackageKitPackageId? id, {
    FieldState<ByteSize> size = const FieldState<ByteSize>.unavailable(),
  }) => id == null
      ? null
      : PackageRelease(
          candidateId: id.toString(),
          version: id.version,
          size: size,
          releaseDate: FieldState.fromNullable(
            component.releases
                .firstWhereOrNull((r) => r.version == id.version)
                ?.date,
          ),
          confinement: AppConfinement.unrestricted,
        );

  final installedRelease = installed
      ? release(
          packageId,
          // Only the package itself, not the dependencies it pulled in.
          size: FieldState.fromNullable(
            _size(details, SizeKind.installed),
          ),
        )
      : null;
  final installCandidate = installed
      ? null
      : release(packageId, size: installSize);
  final updateCandidate = installed
      ? release(updatePackageId, size: updateSize)
      : null;

  final packageName = packageId?.name ?? component.package;
  final mutation = packageName == null
      ? null
      : mutations.firstWhereOrNull(
          (m) => !m.isTerminal && m.affects(packageName),
        );
  final ownTransaction = activeTransactionId;
  final ownMutation = mutations.firstWhereOrNull(
    (m) => m.transactionId == ownTransaction,
  );
  final kind = ownTransaction != null
      ? _ownOperationKind(activeTransactionKind, installed: installed)
      : mutation == null
      ? null
      : _mutationKind(mutation.kind);
  final percentage = (ownMutation ?? mutation)?.percentage;
  // While the trust check runs there is no transaction or mutation yet,
  // but the action is already under way and must stay cancellable.
  // The kind follows the action the page can offer: install when not
  // installed, update when an update is available, remove otherwise.
  final preparing = isPreparing && kind == null;
  final operationKind = preparing
      ? _preparingKind(installed: installed, hasUpdate: hasUpdate)
      : kind;

  return debSnapshotFromComponent(id, component, icon: icon).copyWith(
    installState: packageInfo == null
        ? InstallState.unknown
        : installed
        ? InstallState.installed
        : InstallState.notInstalled,
    installed: installedRelease,
    installCandidate: installCandidate,
    updateCandidate: updateCandidate,
    capabilities: PackageCapabilities(
      removeBlocked: component.isCompulsoryFor(currentDesktops)
          ? DisabledReason.protectedPackage
          : null,
    ),
    targets: [
      if (packageId != null)
        PackageTarget(
          id: packageId.name,
          label: packageId.name,
          isInstalled: installed,
          candidate: installedRelease ?? installCandidate,
        ),
    ],
    activeOperation: operationKind == null
        ? null
        : ObservedOperation(
            kind: operationKind,
            targetId: packageId?.name,
            progress: percentage == null ? null : percentage / 100,
            cancellable: ownTransaction != null || preparing,
          ),
  );
}

/// AppStream metadata of a Deb, without any PackageKit state.
@visibleForTesting
PackageSourceSnapshot debSnapshotFromComponent(
  String id,
  AppstreamComponent component, {
  FieldState<ImageRef> icon = const FieldState<ImageRef>.unavailable(),
}) {
  String? nonEmpty(String value) => value.isEmpty ? null : value;

  return PackageSourceSnapshot(
    key: SourceKey(format: PackageFormat.deb, id: id),
    installState: InstallState.unknown,
    appName: FieldState.fromNullable(nonEmpty(component.getLocalizedName())),
    icon: icon,
    summary: FieldState.fromNullable(
      nonEmpty(component.getLocalizedSummary()),
    ),
    description: FieldState.fromNullable(
      nonEmpty(component.getLocalizedDescription()) == null
          ? null
          : RichContent(
              text: component.getLocalizedDescription(),
              type: RichContentType.html,
            ),
    ),
    screenshots: FieldState.value(component.screenshotUrls),
    publisher: FieldState.fromNullable(
      nonEmpty(component.getLocalizedDeveloperName()) == null
          ? null
          : Publisher(name: component.getLocalizedDeveloperName()),
    ),
    categories: FieldState.value(appCategoriesFromFreedesktop(component)),
    confinement: const FieldState.value(AppConfinement.unrestricted),
    license: FieldState.fromNullable(component.projectLicense),
    links: FieldState.value(_links(component)),
    ageRating: FieldState.fromNullable(_ageRating(component)),
    languages: component.languages.isEmpty
        ? FieldState<List<String>>.unavailable()
        : FieldState.value(component.languages.map((l) => l.locale).toList()),
  );
}

// Mirrors DebData.links, which needs a loaded DebData.
Map<AppLink, String> _links(AppstreamComponent component) => Map.fromEntries(
  component.urls
      .where(
        (url) => const [
          AppstreamUrlType.contact,
          AppstreamUrlType.homepage,
        ].contains(url.type),
      )
      .map((url) => MapEntry(AppLink.fromAppstream(url.type), url.url)),
);

OperationKind _preparingKind({
  required bool installed,
  required bool hasUpdate,
}) => !installed
    ? OperationKind.install
    : hasUpdate
    ? OperationKind.update
    : OperationKind.remove;

OperationKind _ownOperationKind(
  DebTransactionKind? kind, {
  required bool installed,
}) => switch (kind) {
  DebTransactionKind.install => OperationKind.install,
  DebTransactionKind.update => OperationKind.update,
  DebTransactionKind.remove => OperationKind.remove,
  null => installed ? OperationKind.update : OperationKind.install,
};

OperationKind _mutationKind(PackageKitMutationKind kind) => switch (kind) {
  PackageKitMutationKind.install ||
  PackageKitMutationKind.installLocal => OperationKind.install,
  PackageKitMutationKind.update => OperationKind.update,
  PackageKitMutationKind.remove => OperationKind.remove,
};

ContentRatingLevel? _ageRating(AppstreamComponent component) {
  final levels = component.contentRatings.values.expand((r) => r.values);
  if (component.contentRatings.isEmpty) return null;
  return ContentRatingLevel.values[levels.map((l) => l.index).maxOrNull ?? 0];
}

// Deb categories mapped onto the Snap Store list, as agreed in the
// package-agnostic UX spec. System has no agreed match yet, so it maps to none.
const _freedesktopCategories = {
  'Graphics': AppCategory.artAndDesign,
  'Development': AppCategory.development,
  'Education': AppCategory.education,
  'Game': AppCategory.games,
  'HealthFitness': AppCategory.healthAndFitness,
  'AudioVideo': AppCategory.musicAndAudio,
  'Audio': AppCategory.musicAndAudio,
  'Video': AppCategory.musicAndAudio,
  'Office': AppCategory.productivity,
  'Science': AppCategory.science,
  'Security': AppCategory.security,
  'Network': AppCategory.social,
  'Utility': AppCategory.utilities,
};

/// Maps freedesktop menu categories onto App Center's taxonomy.
List<AppCategory> appCategoriesFromFreedesktop(AppstreamComponent component) =>
    component.categories
        .map((category) => _freedesktopCategories[category])
        .whereType<AppCategory>()
        .toSet()
        .toList();

class DebDetailsBackend implements PackageDetailsBackend {
  const DebDetailsBackend();

  @override
  ProviderListenable<AsyncValue<PackageSourceSnapshot>> snapshot(
    SourceKey key,
  ) => debSourceSnapshotProvider(key.id);

  @override
  Future<void> reconcile(Ref ref, SourceKey key) async {
    ref.invalidate(debModelProvider(key.id));
    await ref.read(debModelProvider(key.id).future);
  }

  @override
  Future<OperationOutcome> execute(
    Ref ref,
    SourceKey key,
    PackageCommand command,
  ) async {
    final data = await ref.read(debModelProvider(key.id).future);
    final notifier = ref.read(debModelProvider(key.id).notifier);
    if (data.packageInfo == null) return OperationOutcome.failed;

    // The deb model records PackageKit errors without rethrowing them.
    PackageKitServiceError? error;
    final errors = ref.listen(debModelProvider(key.id), (_, next) {
      error ??= next.value?.error;
    });
    final PackageKitMutationOutcome outcome;
    try {
      switch (command.kind) {
        case OperationKind.install:
          if (data.isInstalled) return OperationOutcome.failed;
          outcome = await notifier.installDeb();
        case OperationKind.update:
          final updateId = data.updatePackageId;
          if (updateId == null || '$updateId' != command.candidateId) {
            return OperationOutcome.failed;
          }
          outcome = await notifier.updateDeb(updateId: updateId);
        case OperationKind.remove:
          if (!data.isInstalled ||
              data.isCompulsoryFor(ref.read(currentDesktopsProvider))) {
            return OperationOutcome.failed;
          }
          outcome = await notifier.removeDeb();
        case OperationKind.switchChannel:
          return OperationOutcome.failed;
      }
    } finally {
      errors.close();
    }
    if (outcome == PackageKitMutationOutcome.failed && error != null) {
      // Shown by the app-wide error dialog, like snapd errors.
      ref.read(errorStreamControllerProvider).add(error!);
    }
    return switch (outcome) {
      PackageKitMutationOutcome.success => OperationOutcome.success,
      PackageKitMutationOutcome.cancelled => OperationOutcome.cancelled,
      PackageKitMutationOutcome.failed => OperationOutcome.failed,
    };
  }

  @override
  Future<void> cancel(Ref ref, SourceKey key) =>
      ref.read(debModelProvider(key.id).notifier).cancelTransaction();

  @override
  Future<void> open(Ref ref, SourceKey key) async =>
      throw const PackageBackendException('Opening debs is not supported');

  @override
  Future<List<String>> listDependents(Ref ref, SourceKey key) async {
    final data = await ref.read(debModelProvider(key.id).future);
    final packageId = data.packageInfo?.packageId;
    if (packageId == null) return const [];
    return packageKitRemovalDependents([packageId]);
  }
}
