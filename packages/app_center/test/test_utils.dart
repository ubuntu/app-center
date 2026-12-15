import 'dart:async';
import 'dart:io';

import 'package:app_center/apps/app_details_entry.dart';
import 'package:app_center/apps/app_details_state.dart';
import 'package:app_center/apps/apps_utils.dart' show AppConfinement, AppLink;
import 'package:app_center/apps/package_details_backend.dart';
import 'package:app_center/appstream/appstream.dart';
import 'package:app_center/drivers/drivers.dart';
import 'package:app_center/gstreamer/gstreamer_model.dart';
import 'package:app_center/gstreamer/gstreamer_resource.dart';
import 'package:app_center/l10n.dart';
import 'package:app_center/manage/local_deb_providers.dart';
import 'package:app_center/mapping/package_source_descriptor.dart';
import 'package:app_center/mapping/unified_app_identity.dart';
import 'package:app_center/packagekit/packagekit.dart';
import 'package:app_center/providers/error_stream_provider.dart';
import 'package:app_center/providers/file_system_provider.dart';
import 'package:app_center/ratings/ratings.dart';
import 'package:app_center/snapd/multisnap_model.dart';
import 'package:app_center/snapd/snapd.dart';
import 'package:app_center_ratings_client/app_center_ratings_client.dart';
import 'package:appstream/appstream.dart';
import 'package:collection/collection.dart';
import 'package:file/memory.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:flutter_riverpod/misc.dart' show Override, ProviderListenable;
import 'package:flutter_test/flutter_test.dart';
import 'package:gtk/gtk.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mockito/annotations.dart';
import 'package:mockito/mockito.dart';
import 'package:packagekit/packagekit.dart';
import 'package:snapd/snapd.dart';
import 'package:ubuntu_service/ubuntu_service.dart';

import 'test_utils.mocks.dart';

Finder findMaterialTooltip(String message) => find.byWidgetPredicate(
  (widget) => widget is Tooltip && widget.message == message,
);

/// Loads the font that [WidgetTesterX.pumpApp] uses.
///
/// `flutter_test_config.dart` calls this once per test file, before any test
/// runs. Loading a font makes the engine send a `fontsChange` system message,
/// and if that arrives during a test, the frame it schedules is still pending
/// when the test ends, which fails the test.
Future<void> loadUbuntuFont() async {
  final ubuntuRegular = File('test/fonts/Ubuntu-Regular.ttf');
  final content = ByteData.view(
    Uint8List.fromList(ubuntuRegular.readAsBytesSync()).buffer,
  );
  final fontLoader = FontLoader('UbuntuRegular')
    ..addFont(Future.value(content));
  await fontLoader.load();
}

extension WidgetTesterX on WidgetTester {
  BuildContext get context => element(find.byType(Scaffold).first);
  AppLocalizations get l10n => AppLocalizations.of(context);

  Future<void> pumpApp(
    WidgetBuilder builder, {
    ThemeData? theme,
    Locale? locale,
    Size? viewport,
    TextScaler? textScaler,
  }) => _pumpTestApp(
    builder,
    theme: theme,
    locale: locale,
    viewport: viewport,
    textScaler: textScaler,
  );

  /// Like [pumpApp], but places the [ProviderScope] above [MaterialApp] so
  /// that widgets pushed onto the root [Navigator] (e.g. via `showDialog`)
  /// can still find providers. Use this when the widget under test opens a
  /// dialog that reads/watches providers.
  Future<void> pumpScopedApp(
    WidgetBuilder builder, {
    ThemeData? theme,
    Locale? locale,
    Size? viewport,
    TextScaler? textScaler,
  }) => _pumpTestApp(
    builder,
    theme: theme,
    locale: locale,
    viewport: viewport,
    textScaler: textScaler,
    scoped: true,
  );

  Future<void> _pumpTestApp(
    WidgetBuilder builder, {
    ThemeData? theme,
    Locale? locale,
    Size? viewport,
    TextScaler? textScaler,
    bool scoped = false,
  }) {
    // Default to the intended minimum size of the window.
    view.physicalSize =
        (viewport ?? const Size(854, 654)) * view.devicePixelRatio;
    if (viewport != null) addTearDown(view.resetPhysicalSize);
    final app = MaterialApp(
      theme: theme ?? ThemeData(fontFamily: 'UbuntuRegular'),
      locale: locale,
      supportedLocales: locale == null
          ? const [Locale('en', 'US')]
          : supportedLocales,
      localizationsDelegates: localizationsDelegates,
      builder: textScaler == null
          ? null
          : (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(textScaler: textScaler),
              child: child!,
            ),
      home: Scaffold(body: Builder(builder: builder)),
    );
    return pumpWidget(
      scoped ? ProviderScope(retry: (_, _) => null, child: app) : app,
    );
  }
}

/// A testing utility which creates a [ProviderContainer] and automatically
/// disposes it at the end of the test.
ProviderContainer createContainer({
  ProviderContainer? parent,
  List<Override> overrides = const [],
  List<ProviderObserver>? observers,
}) {
  // Create a ProviderContainer, and optionally allow specifying parameters.
  final container = ProviderContainer(
    parent: parent,
    retry: (_, _) => null,
    overrides: [
      fileSystemProvider.overrideWithValue(MemoryFileSystem()),
      ...overrides,
    ],
    observers: observers,
  );

  // When the test ends, dispose the container.
  addTearDown(container.dispose);

  return container;
}

Stream<List<Snap>> Function(SnapSearchParameters) createMockSnapSearchProvider(
  Map<SnapSearchParameters, List<Snap>> searchResults,
) {
  return (searchParameters) => Stream.value(
    searchResults.entries
            .firstWhereOrNull((e) => e.key == searchParameters)
            ?.value ??
        [],
  );
}

Stream<List<AppstreamComponent>> Function(String) createMockDebSearchProvider(
  Map<String, List<AppstreamComponent>> searchResults,
) {
  return (query) => Stream.value(
    searchResults.entries.firstWhereOrNull((e) => e.key == query)?.value ?? [],
  );
}

@GenerateMocks([SnapLauncher])
SnapLauncher createMockSnapLauncher({
  bool isLaunchable = false,
}) {
  final launcher = MockSnapLauncher();
  when(launcher.isLaunchable).thenReturn(isLaunchable);
  return launcher;
}

@GenerateMocks([GstreamerModel])
GstreamerModel createMockGstreamerModel({
  required List<GstResource> resources,
}) {
  final model = MockGstreamerModel();
  when(model.resources).thenReturn(GstResourceCollection(resources));
  when(
    model.state,
  ).thenReturn(AsyncValue.data(GStreamerData(packageInfos: [])));
  return model;
}

@GenerateMocks([ErrorStreamController])
MockErrorStreamController registerMockErrorStreamControllerService() {
  final service = MockErrorStreamController();
  registerMockService<ErrorStreamController>(service);
  return service;
}

@GenerateMocks([SnapdService])
MockSnapdService registerMockSnapdService({
  Snap? localSnap,
  Snap? storeSnap,
  List<Snap>? refreshableSnaps,
  List<Snap>? installedSnaps,
  List<SnapdChange>? changes,
  int? storeSnapsCount,
}) {
  final service = MockSnapdService();
  when(service.defaultFileSystem).thenReturn(MemoryFileSystem());
  when(service.snapResults).thenAnswer((_) => const Stream.empty());
  when(
    service.getStoreSnaps(any),
  ).thenAnswer((_) => Stream.value([?storeSnap]));
  if (localSnap != null) {
    when(service.getSnap(any)).thenAnswer((_) async => localSnap);
  } else if (storeSnap != null && localSnap == null) {
    when(service.getSnap(any)).thenThrow(
      SnapdException(
        message: 'snap not installed',
        kind: 'snap-not-found',
      ),
    );
  } else {
    when(service.getSnap(any)).thenAnswer((invocation) async {
      final name = invocation.positionalArguments.first as String;
      return [
        ...?installedSnaps,
        ...?refreshableSnaps,
      ].firstWhere((s) => s.name == name);
    });
  }
  when(
    service.install(
      any,
      channel: anyNamed('channel'),
      classic: anyNamed('classic'),
    ),
  ).thenAnswer((_) async => 'id');
  when(
    service.refresh(
      any,
      channel: anyNamed('channel'),
      classic: anyNamed('classic'),
    ),
  ).thenAnswer((_) async => 'id');
  when(service.refreshMany(any)).thenAnswer((_) async => 'id');
  when(service.remove(any)).thenAnswer((_) async => 'id');
  when(service.revert(any)).thenAnswer((_) async => 'id');
  when(
    service.hasPreviousRevision(any),
  ).thenAnswer((_) async => localSnap != null);
  when(
    service.find(filter: SnapFindFilter.refresh),
  ).thenAnswer((_) async => refreshableSnaps ?? []);
  when(
    service.find(name: anyNamed('name')),
  ).thenAnswer((_) async => [?storeSnap]);
  when(service.getSnaps()).thenAnswer((_) async => installedSnaps ?? []);
  when(service.getSnaps(filter: SnapsFilter.refreshInhibited)).thenAnswer(
    (_) async =>
        installedSnaps?.where((s) => s.refreshInhibit != null).toList() ?? [],
  );
  when(
    service.getChanges(name: anyNamed('name')),
  ).thenAnswer((_) async => changes ?? []);
  when(service.watchChange(any)).thenAnswer(
    (_) => Stream.fromIterable(
      changes ?? [SnapdChange(id: '', spawnTime: DateTime(1970), ready: true)],
    ),
  );
  when(
    service.abortChange(any),
  ).thenAnswer((_) async => SnapdChange(id: '', spawnTime: DateTime.now()));
  when(
    service.installMany(
      any,
    ),
  ).thenAnswer((_) async => 'id');
  when(service.getStoreSnaps(any)).thenAnswer(
    (_) => Stream.value(
      List<Snap>.generate(
        storeSnapsCount!,
        (index) => storeSnap!,
        growable: false,
      ),
    ),
  );
  registerMockService<SnapdService>(service);
  return service;
}

@GenerateMocks([GtkApplicationNotifier])
MockGtkApplicationNotifier createMockGtkApplicationNotifier() {
  final notifier = MockGtkApplicationNotifier();
  when(notifier.commandLine).thenReturn(null);
  return notifier;
}

MockGtkApplicationNotifier registerMockGtkApplicationNotifier() {
  final notifier = createMockGtkApplicationNotifier();
  registerMockService<GtkApplicationNotifier>(notifier);
  return notifier;
}

/// Assumes that only a single `PackageKitTransaction` is used in a test. Needs
/// to be generalized in order to test methods that use multiple transactions.
@GenerateMocks([PackageKitClient])
MockPackageKitClient createMockPackageKitClient({
  PackageKitTransaction? transaction,
}) {
  final client = MockPackageKitClient();
  when(client.createTransaction()).thenAnswer(
    (_) async => transaction ?? createMockPackageKitTransaction(),
  );
  return client;
}

/// Creates a mock transaction that emits a series of `events` when any action
/// listed below is performed. Make sure to independently verify that the desired
/// action has been called.
/// Awaits the optional `start` and `end` futures before and after emitting the
/// provided `events`, respectively.
/// Emits 'finished' and 'destroy' events before closing the stream.
@GenerateMocks([PackageKitTransaction])
MockPackageKitTransaction createMockPackageKitTransaction({
  Iterable<PackageKitEvent>? events,
  Iterable<int> percentages = const [],
  PackageKitExit? exit,
  int? runtime,
  Future<void>? start,
  Future<void>? end,
}) {
  final transaction = MockPackageKitTransaction();
  final controller = StreamController<PackageKitEvent>.broadcast();
  final properties = StreamController<List<String>>.broadcast();
  var percentage = 101;
  when(transaction.events).thenAnswer((_) => controller.stream);
  when(transaction.propertiesChanged).thenAnswer((_) => properties.stream);
  when(transaction.percentage).thenAnswer((_) => percentage);

  Future<void> emitEvents() async {
    if (start != null) await start;
    for (final value in percentages) {
      percentage = value;
      properties.add(['Percentage']);
      // Let listeners read this value before the next one.
      await Future<void>.delayed(Duration.zero);
    }
    for (final event in events ?? <PackageKitEvent>[]) {
      controller.add(event);
    }
    if (end != null) await end;

    // Yield to allow waitTransaction to subscribe before FinishedEvent
    await Future.delayed(Duration.zero);

    controller.add(
      PackageKitFinishedEvent(
        exit: exit ?? PackageKitExit.success,
        runtime: runtime ?? 0,
      ),
    );
    controller.add(const PackageKitDestroyEvent());
    await controller.close();
    await properties.close();
  }

  // Add similar statements for further methods as needed.
  when(
    transaction.installPackages(
      any,
      transactionFlags: anyNamed('transactionFlags'),
    ),
  ).thenAnswer((_) async => unawaited(emitEvents()));
  when(
    transaction.removePackages(
      any,
      transactionFlags: anyNamed('transactionFlags'),
      allowDeps: anyNamed('allowDeps'),
    ),
  ).thenAnswer((_) async => unawaited(emitEvents()));
  when(
    transaction.resolve(any),
  ).thenAnswer((_) async => unawaited(emitEvents()));
  when(
    transaction.installFiles(
      any,
      transactionFlags: anyNamed('transactionFlags'),
    ),
  ).thenAnswer((_) async => unawaited(emitEvents()));
  when(
    transaction.getDetailsLocal(any),
  ).thenAnswer((_) async => unawaited(emitEvents()));
  when(
    transaction.whatProvides(any),
  ).thenAnswer((_) async => unawaited(emitEvents()));
  when(
    transaction.getDetails(any),
  ).thenAnswer((_) async => unawaited(emitEvents()));
  when(
    transaction.getFiles(any),
  ).thenAnswer((_) async => unawaited(emitEvents()));
  when(
    transaction.updatePackages(
      any,
      transactionFlags: anyNamed('transactionFlags'),
    ),
  ).thenAnswer((_) async => unawaited(emitEvents()));
  when(
    transaction.getPackages(filter: anyNamed('filter')),
  ).thenAnswer((_) async => unawaited(emitEvents()));
  when(
    transaction.getUpdateDetail(any),
  ).thenAnswer((_) async => unawaited(emitEvents()));
  when(
    transaction.getUpdates(),
  ).thenAnswer((_) async => unawaited(emitEvents()));
  return transaction;
}

@GenerateMocks([RatingsService])
MockRatingsService registerMockRatingsService({
  Rating? rating,
  List<Vote>? snapVotes,
}) {
  final service = MockRatingsService();
  when(service.getRating(any, any)).thenAnswer(
    (_) async =>
        rating ??
        const Rating(
          snapId: '',
          totalVotes: 0,
          ratingsBand: RatingsBand.insufficientVotes,
          snapName: '',
        ),
  );
  when(service.getSnapVotes(any)).thenAnswer((_) async => snapVotes ?? []);
  registerMockService<RatingsService>(service);

  return service;
}

@GenerateMocks([RatingsClient])
MockRatingsClient createMockRatingsClient({
  String? token,
  Rating? rating,
  List<Vote>? snapVotes,
  List<ChartData>? chartData,
}) {
  final client = MockRatingsClient();
  when(client.authenticate(any)).thenAnswer((_) async => token ?? '');
  when(client.getRating(any, any, any)).thenAnswer(
    (_) async =>
        rating ??
        const Rating(
          snapId: '',
          totalVotes: 0,
          ratingsBand: RatingsBand.insufficientVotes,
          snapName: '',
        ),
  );
  when(client.getSnapVotes(any, any)).thenAnswer((_) async => snapVotes ?? []);
  when(client.getChart(any, any, any)).thenAnswer((_) async => chartData ?? []);
  return client;
}

@GenerateMocks([AppstreamService])
MockAppstreamService createMockAppstreamService({
  AppstreamComponent? component,
  List<AppstreamComponent>? components,
  bool initialized = true,
}) {
  final appstream = MockAppstreamService();
  when(appstream.initialized).thenReturn(initialized);
  when(appstream.init()).thenAnswer((_) async {});

  final allComponents = components ?? [?component];

  when(appstream.getFromId(any)).thenAnswer((invocation) {
    final id = invocation.positionalArguments.first as String;
    return allComponents.firstWhereOrNull((c) => c.id == id) ??
        component ??
        const AppstreamComponent(
          id: '',
          type: AppstreamComponentType.unknown,
          package: '',
          name: {},
          summary: {},
        );
  });

  when(appstream.getComponentsByPackage()).thenReturn({
    for (final c in allComponents)
      if (c.package != null) c.package!: c,
  });
  when(appstream.tryGetFromId(any)).thenAnswer((invocation) {
    final id = invocation.positionalArguments.first as String;
    return allComponents.firstWhereOrNull((c) => c.id == id);
  });

  registerMockService<AppstreamService>(appstream);
  addTearDown(unregisterService<AppstreamService>);
  return appstream;
}

@GenerateMocks([PackageKitService])
MockPackageKitService createMockPackageKitService({
  PackageKitPackageInfo? packageInfo,
  PackageKitPackageDetails? packageDetails,
  PackageKitUpdateDetailEvent? packageUpdates,
  Iterable<PackageKitPackageEvent>? packageEvents,
  int transactionId = 0,
  Future<void>? waitTransaction,
  Stream<PackageKitServiceError> errorStream = const Stream.empty(),
  Map<String, PackageKitPackageEvent?>? resolveMap,
  List<PackageKitPackageEvent>? availableUpdates,
  Map<String, PackageKitDetailsEvent>? packageDetailsMany,
  List<PackageKitPackageEvent>? installedPackages,
  List<PackageKitPackageEvent>? simulatedInstall,
  List<PackageKitPackageEvent>? simulatedRemove,
  Map<String, List<String>>? packageFiles,
  PackageKitServiceError? lastError,
  bool available = true,
}) {
  final packageKit = MockPackageKitService();
  when(packageKit.activateService()).thenAnswer((_) async {});
  when(packageKit.isAvailable).thenReturn(available);
  when(packageKit.isPackageCached(any)).thenReturn(false);
  when(packageKit.cachedPackage(any)).thenReturn(null);

  when(
    packageKit.resolve(any, installedOnly: anyNamed('installedOnly')),
  ).thenAnswer((invocation) async {
    final names = invocation.positionalArguments.first as List<String>;
    if (resolveMap != null) {
      return {for (final name in names) name: resolveMap[name]};
    }
    return {for (final name in names) name: packageInfo};
  });
  when(packageKit.resolve(any)).thenAnswer((invocation) async {
    final names = invocation.positionalArguments.first as List<String>;
    if (resolveMap != null) {
      return {for (final name in names) name: resolveMap[name]};
    }
    return {for (final name in names) name: packageInfo};
  });

  when(packageKit.getDetails(any)).thenAnswer((invocation) async {
    final packageIds =
        invocation.positionalArguments.first as List<PackageKitPackageId>;
    if (packageDetailsMany != null) {
      return {
        for (final id in packageIds)
          if (packageDetailsMany.containsKey(id.name))
            id.name: packageDetailsMany[id.name]!,
      };
    }
    return {
      if (packageDetails != null)
        for (final id in packageIds) id.name: packageDetails,
    };
  });
  when(packageKit.getDetailsLocal(any)).thenAnswer((_) async => packageDetails);
  when(packageKit.getFiles(any)).thenAnswer((invocation) async {
    final packageIds =
        invocation.positionalArguments.first as Iterable<PackageKitPackageId>;
    return {
      for (final id in packageIds)
        if (packageFiles?.containsKey(id.name) ?? false)
          id.name: packageFiles![id.name]!,
    };
  });
  when(packageKit.isTrusted(any)).thenAnswer((_) async => true);
  when(
    packageKit.install(any, onlyTrusted: anyNamed('onlyTrusted')),
  ).thenAnswer((_) async => transactionId);
  when(packageKit.installAll(any)).thenAnswer((_) async => transactionId);
  when(packageKit.simulateInstall(any)).thenAnswer(
    (_) async => simulatedInstall ?? [],
  );
  when(packageKit.simulateRemove(any)).thenAnswer(
    (_) async => simulatedRemove ?? [],
  );
  when(packageKit.installLocal(any)).thenAnswer((_) async => transactionId);
  when(
    packageKit.getUpdateDetails(any),
  ).thenAnswer((_) async => packageUpdates);
  when(
    packageKit.update(any, onlyTrusted: anyNamed('onlyTrusted')),
  ).thenAnswer((_) async => transactionId);
  when(
    packageKit.updateAllPackages(any),
  ).thenAnswer((_) async => transactionId);
  when(packageKit.whatProvides(any)).thenAnswer((_) async => packageEvents!);
  when(
    packageKit.remove(any, allowDeps: anyNamed('allowDeps')),
  ).thenAnswer((_) async => transactionId);
  when(
    packageKit.removeAll(any, allowDeps: anyNamed('allowDeps')),
  ).thenAnswer((_) async => transactionId);
  when(packageKit.errorStream).thenAnswer((_) => errorStream);
  when(
    packageKit.mutationEvents,
  ).thenAnswer((_) => const Stream<PackageKitMutation>.empty());
  when(packageKit.activeMutations).thenReturn([]);
  when(
    packageKit.taggedErrorStream,
  ).thenAnswer((_) => errorStream.map((e) => (id: transactionId, error: e)));
  when(
    packageKit.errorsFor(any),
  ).thenAnswer((_) => errorStream);
  when(packageKit.requiresRestartFor(any)).thenReturn(false);
  when(packageKit.getTransaction(any)).thenReturn(null);
  when(packageKit.lastErrorFor(any)).thenReturn(lastError);
  when(packageKit.cancelTransaction(any)).thenAnswer((_) async {});
  when(
    packageKit.waitTransaction(any),
  ).thenAnswer((_) async => waitTransaction);
  when(packageKit.getUpdates()).thenAnswer((_) async => availableUpdates ?? []);
  when(
    packageKit.getInstalledPackages(),
  ).thenAnswer((_) async => installedPackages ?? []);

  registerMockService<PackageKitService>(packageKit);
  addTearDown(unregisterService<PackageKitService>);
  return packageKit;
}

@GenerateMocks([DriversService])
MockDriversService registerMockDriversService({
  List<DriverDevice>? devices,
  bool unavailable = false,
  bool available = true,
}) {
  final drivers = MockDriversService();
  if (unavailable) {
    when(
      drivers.getDrivers(),
    ).thenThrow(DriversServiceUnavailableException());
  } else {
    when(drivers.getDrivers()).thenAnswer((_) async => devices ?? []);
  }
  when(drivers.isAvailable()).thenAnswer((_) async => available);
  registerMockService<DriversService>(drivers);
  addTearDown(unregisterService<DriversService>);
  return drivers;
}

@GenerateMocks([
  MultiSnapModel,
  Vote,
])
class _Dummy {} // ignore: unused_element

/// Creates an [AppstreamComponent] for testing.
AppstreamComponent createAppstreamComponent({
  String? id,
  String? name,
  String? packageName,
  AppstreamComponentType type = AppstreamComponentType.desktopApplication,
  List<AppstreamLaunchable>? launchables,
  List<String> compulsoryForDesktops = const [],
  List<String> categories = const [],
}) {
  return AppstreamComponent(
    id: id ?? 'test-component',
    type: type,
    package: packageName ?? 'test-package',
    name: {'C': name ?? 'Test Component'},
    summary: const {'C': 'A test component'},
    launchables:
        launchables ?? [const AppstreamLaunchableDesktopId('test.desktop')],
    compulsoryForDesktops: compulsoryForDesktops,
    categories: categories,
  );
}

/// Creates a [LocalDebInfo] for testing.
LocalDebInfo createLocalDebInfo({
  String? id,
  String? name,
  String? packageName,
  String? version,
  PackageKitPackageId? updatePackageId,
  int? size,
  List<AppstreamLaunchable>? launchables,
  int? activeTransactionId,
  List<String> compulsoryForDesktops = const [],
}) {
  final component = createAppstreamComponent(
    id: id,
    name: name,
    packageName: packageName,
    launchables: launchables,
    compulsoryForDesktops: compulsoryForDesktops,
  );
  final packageInfo = PackageKitPackageEvent(
    info: PackageKitInfo.installed,
    packageId: PackageKitPackageId(
      name: packageName ?? 'test-package',
      version: version ?? '1.0',
    ),
    summary: 'summary',
  );
  return LocalDebInfo(
    id: id ?? 'test-component',
    packageInfo: packageInfo,
    component: component,
    updatePackageId: updatePackageId,
    details: size != null
        ? PackageKitDetailsEvent(
            packageId: packageInfo.packageId,
            size: size,
          )
        : null,
    activeTransactionId: activeTransactionId,
  );
}

/// Default installed deb for testing (no update available).
final defaultInstalledDeb = createLocalDebInfo(
  id: 'gimp',
  name: 'GIMP',
  packageName: 'gimp',
  version: '2.10',
);

/// Default deb with an available update for testing.
final defaultDebWithUpdate = createLocalDebInfo(
  id: 'inkscape',
  name: 'Inkscape',
  packageName: 'inkscape',
  version: '1.2',
  updatePackageId: const PackageKitPackageId(
    name: 'inkscape',
    version: '1.3',
  ),
);

Snap createSnap({
  String? id,
  String? name,
  int? revision,
  String? version,
  String? channel,
  String? base,
  String? contact,
  String? description,
  String? type,
  List<SnapApp>? apps,
  List<SnapCategory>? categories,
  Map<String, SnapChannel>? channels,
  List<String>? commonIds,
  SnapConfinement? confinement,
  bool? devmode,
  int? downloadSize,
  DateTime? hold,
  DateTime? installDate,
  int? installedSize,
  bool? jailmode,
  String? license,
  List<SnapMedia>? media,
  String? mountedFrom,
  bool? private,
  SnapPublisher? publisher,
  SnapStatus? status,
  String? storeUrl,
  String? summary,
  String? title,
  String? trackingChannel,
  List<String>? tracks,
  String? website,
  RefreshInhibit? refreshInhibit,
}) {
  return Snap(
    id: id ?? '',
    name: name ?? '',
    revision: revision ?? 0,
    version: version ?? '',
    channel: channel ?? '',
    contact: contact ?? '',
    description: description ?? '',
    type: type ?? '',
    base: base,
    apps: apps ?? [],
    categories: categories ?? [],
    channels: channels ?? {},
    commonIds: commonIds ?? [],
    confinement: confinement ?? SnapConfinement.strict,
    devmode: devmode ?? false,
    downloadSize: downloadSize,
    hold: hold,
    installDate: installDate,
    installedSize: installedSize,
    jailmode: jailmode ?? false,
    license: license,
    media: media ?? [],
    mountedFrom: mountedFrom,
    private: private ?? false,
    publisher: publisher,
    status: status ?? SnapStatus.unknown,
    storeUrl: storeUrl,
    summary: summary ?? '',
    title: title,
    trackingChannel: trackingChannel,
    tracks: tracks ?? [],
    website: website,
    refreshInhibit: refreshInhibit,
  );
}

const testSnapKey = SourceKey(format: PackageFormat.snap, id: 'testsnap');
const testDebKey = SourceKey(format: PackageFormat.deb, id: 'org.test.app');

/// An identity with the given sources, matching [testSnapKey]/[testDebKey].
ResolvedAppIdentity createResolvedIdentity({
  bool snap = true,
  bool deb = true,
  bool discoveryFailed = false,
}) => ResolvedAppIdentity(
  identity: UnifiedAppIdentity(
    unifiedId: 'org.test.app',
    appStreamId: 'org.test.app',
    sources: [
      if (snap)
        const PackageSourceDescriptor(
          format: PackageFormat.snap,
          packageId: 'testsnap',
          packageName: 'testsnap',
          commonIds: ['org.test.app'],
        ),
      if (deb)
        const PackageSourceDescriptor(
          format: PackageFormat.deb,
          packageId: 'test-app',
          packageName: 'test-app',
          commonIds: ['org.test.app'],
        ),
    ],
  ),
  discoveryFailed: discoveryFailed,
);

const testSnapStable = PackageRelease(
  candidateId: 'rev:2',
  version: '2.0',
  channel: 'latest/stable',
  size: FieldState.value(ByteSize(bytes: 50, kind: SizeKind.download)),
  confinement: AppConfinement.strict,
);

const testSnapBeta = PackageRelease(
  candidateId: 'rev:4',
  version: '4.0-beta',
  channel: 'latest/beta',
  size: FieldState.value(ByteSize(bytes: 70, kind: SizeKind.download)),
  confinement: AppConfinement.classic,
);

const testSnapUpdate = PackageRelease(
  candidateId: 'rev:3',
  version: '3.0',
  channel: 'latest/stable',
  size: FieldState.value(ByteSize(bytes: 60, kind: SizeKind.download)),
  confinement: AppConfinement.strict,
);

const testDebCandidate = PackageRelease(
  candidateId: 'test-app;1.0-1;amd64;ubuntu',
  version: '1.0-1',
  size: FieldState.value(ByteSize(bytes: 40, kind: SizeKind.download)),
  confinement: AppConfinement.unrestricted,
);

const testDebUpdate = PackageRelease(
  candidateId: 'test-app;1.1-1;amd64;ubuntu',
  version: '1.1-1',
  size: FieldState.value(ByteSize(bytes: 45, kind: SizeKind.download)),
  confinement: AppConfinement.unrestricted,
);

/// A realistic source snapshot for [testSnapKey] or [testDebKey].
PackageSourceSnapshot createSourceSnapshot(
  SourceKey key, {
  InstallState installState = InstallState.notInstalled,
  String installedChannel = 'latest/stable',
  bool withUpdate = false,
  bool canLaunch = false,
  DisabledReason? updateBlocked,
  DisabledReason? removeBlocked,
  ObservedOperation? activeOperation,
  List<String>? channels,
}) {
  final isSnap = key.format == PackageFormat.snap;
  final installed = installState == InstallState.installed;
  final label = isSnap ? 'Snap' : 'Deb';

  final PackageRelease? installedRelease;
  final List<PackageTarget> targets;
  if (isSnap) {
    final releases = {
      'latest/stable': testSnapStable,
      'latest/beta': testSnapBeta,
    };
    installedRelease = installed
        ? releases[installedChannel]!.copyWith(
            size: const FieldState.value(
              ByteSize(bytes: 100, kind: SizeKind.installed),
            ),
          )
        : null;
    targets = [
      for (final channel in channels ?? releases.keys)
        PackageTarget(
          id: channel,
          label: channel,
          isInstalled: installed && channel == installedChannel,
          candidate: releases[channel],
        ),
    ];
  } else {
    installedRelease = installed
        ? testDebCandidate.copyWith(size: FieldState<ByteSize>.unavailable())
        : null;
    targets = [
      PackageTarget(
        id: 'test-app',
        label: 'test-app',
        isInstalled: installed,
        candidate: installedRelease ?? testDebCandidate,
      ),
    ];
  }

  return PackageSourceSnapshot(
    key: key,
    installState: installState,
    appName: FieldState.value('$label App'),
    icon: FieldState.value(ImageRef.network('https://example.com/$label.png')),
    summary: FieldState.value('$label summary'),
    description: FieldState.value(
      RichContent(
        text: '$label description',
        type: isSnap ? RichContentType.markdown : RichContentType.html,
      ),
    ),
    screenshots: FieldState.value(['https://example.com/$label-shot.png']),
    publisher: FieldState.value(Publisher(name: '$label Publisher')),
    categories: FieldState.value([
      if (isSnap) AppCategory.development else AppCategory.utilities,
    ]),
    confinement: FieldState.value(
      isSnap ? AppConfinement.strict : AppConfinement.unrestricted,
    ),
    license: FieldState.value(isSnap ? 'MIT' : 'GPL-3.0'),
    links: FieldState.value({AppLink.homepage: 'https://example.com/$label'}),
    ageRating: isSnap
        ? FieldState<ContentRatingLevel>.unavailable()
        : const FieldState.value(ContentRatingLevel.mild),
    installDate: installed && isSnap
        ? FieldState.value(DateTime(2026, 2, 3))
        : FieldState<DateTime>.unavailable(),
    installed: installedRelease,
    installCandidate: installed
        ? null
        : targets.firstWhere((t) => !t.isInstalled).candidate,
    updateCandidate: installed && withUpdate
        ? (isSnap ? testSnapUpdate : testDebUpdate)
        : null,
    capabilities: PackageCapabilities(
      canLaunch: canLaunch,
      updateBlocked: updateBlocked,
      removeBlocked: removeBlocked,
    ),
    targets: targets,
    activeOperation: activeOperation,
  );
}

final fakeSnapshotProvider =
    StateProvider.family<AsyncValue<PackageSourceSnapshot>, SourceKey>(
      (ref, key) => const AsyncLoading(),
    );

/// A backend whose snapshots and command results are driven by the test.
class FakePackageDetailsBackend implements PackageDetailsBackend {
  final executed = <(SourceKey, PackageCommand)>[];
  final cancelled = <SourceKey>[];
  final opened = <SourceKey>[];
  final reconciled = <SourceKey>[];
  final _pending = <SourceKey, Completer<OperationOutcome>>{};

  /// Called when a command starts, before its result is awaited.
  void Function(Ref ref, SourceKey key, PackageCommand command)? onExecute;

  /// Snapshot published on reconciliation, per source.
  final afterReconcile = <SourceKey, PackageSourceSnapshot>{};
  Exception? reconcileError;
  Exception? cancelError;

  /// Completes the running command on [key].
  void complete(SourceKey key, OperationOutcome outcome) =>
      _pending.remove(key)!.complete(outcome);

  void fail(SourceKey key, Exception error) =>
      _pending.remove(key)!.completeError(error);

  @override
  ProviderListenable<AsyncValue<PackageSourceSnapshot>> snapshot(
    SourceKey key,
  ) => fakeSnapshotProvider(key);

  @override
  Future<OperationOutcome> execute(
    Ref ref,
    SourceKey key,
    PackageCommand command,
  ) {
    executed.add((key, command));
    onExecute?.call(ref, key, command);
    return (_pending[key] = Completer()).future;
  }

  @override
  Future<void> reconcile(Ref ref, SourceKey key) async {
    reconciled.add(key);
    if (reconcileError != null) throw reconcileError!;
    final next = afterReconcile.remove(key);
    if (next != null) {
      ref.read(fakeSnapshotProvider(key).notifier).state = AsyncData(next);
    }
  }

  @override
  Future<void> cancel(Ref ref, SourceKey key) async {
    cancelled.add(key);
    if (cancelError != null) throw cancelError!;
  }

  @override
  Future<void> open(Ref ref, SourceKey key) async => opened.add(key);

  /// Dependents reported for an uninstall, per source.
  final dependentsBySource = <SourceKey, List<String>>{};

  /// Makes [listDependents] fail.
  Exception? dependentsError;

  /// When set, [listDependents] waits for it before answering.
  Completer<void>? dependentsGate;

  @override
  Future<List<String>> listDependents(Ref ref, SourceKey key) async {
    await dependentsGate?.future;
    if (dependentsError != null) throw dependentsError!;
    return dependentsBySource[key] ?? const [];
  }
}

/// Lets pending microtasks and zero-delay timers run.
Future<void> settle() async {
  for (var i = 0; i < 10; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}
