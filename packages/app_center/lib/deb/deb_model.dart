import 'dart:async';

import 'package:app_center/apps/apps_utils.dart';
import 'package:app_center/appstream/appstream.dart';
import 'package:app_center/packagekit/packagekit.dart';
import 'package:appstream/appstream.dart';
import 'package:collection/collection.dart';
import 'package:freezed_annotation/freezed_annotation.dart';
import 'package:packagekit/packagekit.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:ubuntu_service/ubuntu_service.dart';

part 'deb_model.freezed.dart';
part 'deb_model.g.dart';

enum DebTransactionKind { install, update, remove }

@freezed
abstract class DebData extends AppMetadata with _$DebData {
  factory DebData({
    required String id,
    required AppstreamComponent component,
    required bool hasUpdate,
    required StreamSubscription<PackageKitServiceError> errorStream,
    PackageKitPackageEvent? packageInfo,
    PackageKitDetailsEvent? details,
    int? activeTransactionId,
    DebTransactionKind? activeTransactionKind,
    // True until the transaction exists, e.g. while the trust check runs.
    @Default(false) bool isPreparing,
    PackageKitPackageId? updatePackageId,
    PackageKitServiceError? error,
  }) = _DebData;

  DebData._();

  bool get isInstalled => packageInfo?.info == PackageKitInfo.installed;

  /// Returns true if this package is compulsory for any of the given [desktops].
  bool isCompulsoryFor(List<String> desktops) =>
      component.isCompulsoryFor(desktops);

  @override
  AppConfinement? get confinement => AppConfinement.fromDeb();

  @override
  String? get publisher => component.getLocalizedDeveloperName();

  @override
  int? get downloadSize => details?.size;

  @override
  String? get license => component.projectLicense;

  @override
  Map<AppLink, String>? get links => Map.fromEntries(
    component.urls
        .where(
          (url) => [
            AppstreamUrlType.contact,
            AppstreamUrlType.homepage,
          ].contains(url.type),
        )
        .map((url) => MapEntry(AppLink.fromAppstream(url.type), url.url)),
  );

  @override
  DateTime? get published =>
      component.releases.map((r) => r.date).whereType<DateTime>().maxOrNull;

  @override
  String? get version => packageInfo?.packageId.version;
}

@Riverpod(keepAlive: true)
class DebModel extends _$DebModel {
  final packageKit = getService<PackageKitService>();

  /// Completed by a cancel during the trust check (before there is a
  /// transaction to cancel), so the running action stops without starting.
  Completer<void>? _cancelPreparing;

  @override
  Future<DebData> build(String id) async {
    final appstream = getService<AppstreamService>();
    // Pages can open before startup has finished loading AppStream.
    await appstream.init();
    final component = appstream.getFromId(id);

    await packageKit.activateService();

    final packageInfo = await _getPackageInfo(component);
    final (updatePackageId, allDetails) = await (
      _getUpdate(packageInfo!),
      packageKit.getDetails([packageInfo.packageId]),
    ).wait;
    final details = allDetails[packageInfo.packageId.name];

    final errorListener = packageKit.errorStream.listen(_onError);
    ref.onDispose(errorListener.cancel);

    return DebData(
      id: id,
      component: component,
      packageInfo: packageInfo,
      details: details,
      hasUpdate: updatePackageId != null,
      updatePackageId: updatePackageId,
      errorStream: errorListener,
    );
  }

  Future<PackageKitMutationOutcome> installDeb() {
    assert(state.value?.packageInfo != null);
    return _packageKitAction(
      DebTransactionKind.install,
      (cancelled) async {
        final id = state.value!.packageInfo!.packageId;
        final onlyTrusted = await packageKit.isTrusted(id);
        if (cancelled()) return null;
        return packageKit.install(id, onlyTrusted: onlyTrusted);
      },
    );
  }

  Future<PackageKitMutationOutcome> removeDeb() {
    assert(state.value?.packageInfo != null);
    return _packageKitAction(
      DebTransactionKind.remove,
      (_) => packageKit.remove(
        state.value!.packageInfo!.packageId,
        allowDeps: true,
      ),
    );
  }

  /// Updates to [updateId], or to the update candidate if omitted. The
  /// installed package ID is only used when no candidate is known, as the
  /// daemon only accepts IDs of the update plan.
  Future<PackageKitMutationOutcome> updateDeb({
    PackageKitPackageId? updateId,
  }) {
    assert(state.value?.packageInfo != null);
    return _packageKitAction(
      DebTransactionKind.update,
      (cancelled) async {
        final id =
            updateId ??
            state.value!.updatePackageId ??
            state.value!.packageInfo!.packageId;
        final onlyTrusted = await packageKit.isTrusted(id);
        if (cancelled()) return null;
        return packageKit.update(id, onlyTrusted: onlyTrusted);
      },
    );
  }

  Future<void> cancelTransaction() async {
    if (state.value?.isPreparing ?? false) {
      _cancelPreparing?.complete();
      state = AsyncValue.data(
        state.value!.copyWith(isPreparing: false, activeTransactionKind: null),
      );
      return;
    }
    if (state.value?.activeTransactionId == null) return;
    await packageKit.cancelTransaction(state.value!.activeTransactionId!);
    state = AsyncValue.data(
      state.value!.copyWith(
        activeTransactionId: null,
        activeTransactionKind: null,
      ),
    );
  }

  Future<void> _onError(PackageKitServiceError error) async {
    state = AsyncValue.data(
      state.value!.copyWith(
        error: error,
        activeTransactionId: null,
        activeTransactionKind: null,
      ),
    );
  }

  Future<PackageKitPackageEvent?> _getPackageInfo(
    AppstreamComponent component,
  ) async {
    final packageName = component.package ?? id;
    final results = await packageKit.resolve([packageName]);
    return results[packageName];
  }

  Future<PackageKitPackageId?> _getUpdate(
    PackageKitPackageEvent packageInfo,
  ) async {
    if (packageInfo.info != PackageKitInfo.installed) return null;
    final detailsEvent = await packageKit.getUpdateDetails(
      packageInfo.packageId,
    );
    // a package will list itself in its updates if its up-to-date, so ignore those
    final updates = detailsEvent?.updates.where(
      (pid) => pid != packageInfo.packageId,
    );
    if (updates == null || updates.isEmpty) return null;

    /* getUpdateDetails doesn't flag blocked (e.g. phased) updates, so
       cross-check against the installable updates from GetUpdates. */
    final installableNames = (await packageKit.getUpdates())
        .map((u) => u.packageId.name)
        .toSet();

    for (final packageUpdate in updates) {
      final packageName = packageUpdate.name;
      if (!installableNames.contains(packageName)) continue;
      final results = await packageKit.resolve([
        packageName,
      ], installedOnly: true);
      return results[packageName]?.info == PackageKitInfo.installed
          ? packageUpdate
          : null;
    }

    return null;
  }

  Future<PackageKitMutationOutcome> _packageKitAction(
    DebTransactionKind kind,
    Future<int?> Function(bool Function() cancelled) action,
  ) async {
    final current = state.value!;
    // A second request while one is preparing or running does nothing.
    if (current.isPreparing || current.activeTransactionId != null) {
      return PackageKitMutationOutcome.cancelled;
    }
    final cancel = _cancelPreparing = Completer<void>();
    bool cancelled() => cancel.isCompleted;
    state = AsyncValue.data(
      current.copyWith(isPreparing: true, activeTransactionKind: kind),
    );
    final pending = action(cancelled);
    final int? transactionId;
    try {
      // A cancel returns at once instead of waiting for the trust check.
      transactionId = await Future.any([
        pending,
        cancel.future.then<int?>((_) => null),
      ]);
    } on Object {
      if (!cancelled()) {
        state = AsyncValue.data(
          state.value!.copyWith(
            isPreparing: false,
            activeTransactionKind: null,
          ),
        );
      }
      rethrow;
    }
    if (cancelled()) {
      // The action can still create a transaction after the cancel.
      pending.then((id) async {
        if (id != null) await packageKit.cancelTransaction(id);
      }).ignore();
      return PackageKitMutationOutcome.cancelled;
    }
    if (transactionId == null) return PackageKitMutationOutcome.cancelled;
    state = AsyncValue.data(
      state.value!.copyWith(
        isPreparing: false,
        activeTransactionId: transactionId,
        activeTransactionKind: kind,
      ),
    );
    var outcome = PackageKitMutationOutcome.failed;
    try {
      await packageKit.waitTransaction(transactionId);
      outcome = PackageKitMutationOutcome.success;
    } on PackageKitTransactionCancelled {
      // User cancelled (e.g. dismissed the polkit dialog) — not an error.
      outcome = PackageKitMutationOutcome.cancelled;
      _clearActiveTransaction();
    } on Exception catch (e) {
      /* Report via the same path as PackageKitServiceError events so the
         page shows the error and clears the stuck transaction state. */
      await _onError(
        PackageKitServiceError(
          code: PackageKitError.internalError,
          details: e.toString(),
        ),
      );
    }
    /* On success keep activeTransactionId set until the rebuild finishes, so
       the page doesn't flash the stale install/uninstall state meanwhile. */
    ref.invalidateSelf();
    return outcome;
  }

  void _clearActiveTransaction() {
    state = AsyncValue.data(
      state.value!.copyWith(
        activeTransactionId: null,
        activeTransactionKind: null,
      ),
    );
  }
}
