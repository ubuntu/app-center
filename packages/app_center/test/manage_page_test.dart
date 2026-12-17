import 'package:app_center/constants.dart';
import 'package:app_center/manage/local_deb_providers.dart';
import 'package:app_center/manage/local_deb_updates_model.dart';
import 'package:app_center/manage/local_snap_providers.dart';
import 'package:app_center/manage/manage.dart';
import 'package:app_center/manage/manage_app_actions.dart';
import 'package:app_center/manage/manage_l10n.dart';
import 'package:app_center/manage/quit_to_update_notice.dart';
import 'package:app_center/manage/snap_updates_model.dart';
import 'package:app_center/manage/third_party_deb_providers.dart';
import 'package:app_center/packagekit/packagekit.dart';
import 'package:app_center/providers/current_desktops_provider.dart';
import 'package:app_center/snapd/snapd.dart';
import 'package:app_center/system_kind/system_kind.dart';
import 'package:app_center/widgets/widgets.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mockito/mockito.dart';
import 'package:packagekit/packagekit.dart';
import 'package:snapd/snapd.dart';
import 'package:ubuntu_service/ubuntu_service.dart';
import 'package:yaru/yaru.dart';
import 'package:yaru_test/yaru_test.dart';

import 'test_utils.dart';
import 'test_utils.mocks.dart';

/// Common overrides to disable deb-related providers for snap-focused tests.
List<Override> get debProviderOverrides => [
  localDebsProvider.overrideWith((ref) async => []),
  localDebUpdatesModelProvider.overrideWith(LocalDebUpdatesModel.new),
];

void main() {
  final nonRefreshableSnaps = [
    createSnap(
      name: 'testsnap',
      title: 'Test Snap',
      version: '1.0',
      channel: 'latest/stable',
    ),
    createSnap(
      name: 'testsnap2',
      title: 'Another Test Snap',
      type: 'Not an app',
      version: '1.5',
      channel: 'latest/candidate',
    ),
  ];
  final refreshableSnaps = [
    createSnap(
      name: 'testsnap3',
      title: 'Snap with an update',
      version: '2.0',
      channel: 'latest/stable',
      channels: {
        'latest/stable': SnapChannel(
          confinement: SnapConfinement.strict,
          size: 1337,
          releasedAt: DateTime(1970),
          version: '1.0',
        ),
        'latest/edge': SnapChannel(
          confinement: SnapConfinement.classic,
          size: 31337,
          releasedAt: DateTime(1970, 1, 2),
          version: '2.0',
        ),
      },
    ),
  ];

  final refreshableAppCenter = createSnap(
    name: kSnapName,
    title: 'App Center with an update',
    version: '2.0',
    channel: 'latest/stable',
    channels: {
      'latest/stable': SnapChannel(
        confinement: SnapConfinement.strict,
        size: 1337,
        releasedAt: DateTime(1970),
        version: '1.0',
      ),
      'latest/edge': SnapChannel(
        confinement: SnapConfinement.classic,
        size: 31337,
        releasedAt: DateTime(1970, 1, 2),
        version: '2.0',
      ),
    },
    refreshInhibit: RefreshInhibit(proceedTime: DateTime(1970)),
  );

  final refreshableOpenApp = createSnap(
    name: 'flame',
    title: 'The Flutter game engine',
    version: '2.0',
    channel: 'latest/stable',
    channels: {
      'latest/stable': SnapChannel(
        confinement: SnapConfinement.strict,
        size: 1337,
        releasedAt: DateTime(1970),
        version: '1.0',
      ),
      'latest/edge': SnapChannel(
        confinement: SnapConfinement.classic,
        size: 31337,
        releasedAt: DateTime(1970, 1, 2),
        version: '2.0',
      ),
    },
    refreshInhibit: RefreshInhibit(proceedTime: DateTime(1970)),
  );

  // Built on first read, after setUp registers the SystemKind it needs.
  late final snapData = SnapData(
    name: refreshableSnaps[0].name,
    localSnap: refreshableSnaps[0],
    storeSnap: refreshableSnaps[0],
  );

  late MockSnapdService snapd;
  setUp(() {
    registerMockSystemKind(SystemKind.classic);
    snapd = registerMockSnapdService(
      localSnap: snapData.localSnap,
      storeSnap: snapData.storeSnap,
      installedSnaps: nonRefreshableSnaps + refreshableSnaps,
      refreshableSnaps: refreshableSnaps,
      changes: [],
    );
  });
  tearDown(resetAllServices);

  testWidgets('list installed snaps', (tester) async {
    await tester.pumpApp(
      (_) => ProviderScope(
        overrides: [
          ...debProviderOverrides,
          launchProvider.overrideWith((_, _) => createMockSnapLauncher()),
          showLocalSystemAppsProvider.overrideWith((ref) => true),
        ],
        child: const ManagePage(),
      ),
    );

    await tester.pumpAndSettle();
    final testTile = find.snapTile('Test Snap');

    // Use the top-level scrollbar to ensure the tiles are visible before testing them.
    final scrollable = find.byType(Scrollable).first;

    await tester.scrollUntilVisible(
      testTile,
      kMinInteractiveDimension / 2,
      scrollable: scrollable,
    );
    expect(testTile, findsOneWidget);
    expect(
      find.descendant(of: testTile, matching: find.text('1.0')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: testTile, matching: find.text('latest/stable')),
      findsOneWidget,
    );

    final testTile2 = find.snapTile('Another Test Snap');
    await tester.scrollUntilVisible(
      testTile2,
      kMinInteractiveDimension / 2,
      scrollable: scrollable,
    );
    expect(testTile2, findsOneWidget);
    expect(
      find.descendant(of: testTile2, matching: find.text('1.5')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: testTile2, matching: find.text('latest/candidate')),
      findsOneWidget,
    );
  });

  testWidgets('installed app tile exposes one composite details label', (
    tester,
  ) async {
    final snap = createSnap(
      name: 'firefox',
      title: 'Firefox',
      version: '1.0',
      channel: 'latest/stable',
      installDate: DateTime.now().subtract(const Duration(days: 35)),
    );
    registerMockSnapdService(installedSnaps: [snap], refreshableSnaps: []);
    final semantics = tester.ensureSemantics();

    await tester.pumpApp(
      (_) => ProviderScope(
        overrides: [
          ...debProviderOverrides,
          launchProvider.overrideWith((_, _) => createMockSnapLauncher()),
          showLocalSystemAppsProvider.overrideWith((ref) => true),
        ],
        child: const ManagePage(),
      ),
    );
    await tester.pump();
    await tester.pump();

    final updatedLabel = DateTime.now()
        .difference(snap.installDate!)
        .managePageUpdateSinceDateTimeAgo(tester.l10n);
    final sourceLabel = tester.l10n.managePageChannelVersionSemanticLabel(
      snap.channel,
      snap.version,
    );
    final tileLabel = [
      'Firefox',
      sourceLabel,
      updatedLabel,
      tester.l10n.managePageShowDetailsLabel,
    ].join(', ');

    expect(find.bySemanticsLabel(tileLabel), findsOneWidget);
    expect(find.bySemanticsLabel(sourceLabel), findsNothing);
    expect(find.bySemanticsLabel(updatedLabel), findsNothing);
    expect(find.text('Firefox'), findsOneWidget);
    expect(find.text('latest/stable'), findsOneWidget);
    expect(find.text('1.0'), findsOneWidget);
    expect(find.text(updatedLabel), findsOneWidget);

    semantics.dispose();
  });

  testWidgets('updates section tile does not show the install date', (
    tester,
  ) async {
    final snap = createSnap(
      name: 'firefox',
      title: 'Firefox',
      version: '1.0',
      channel: 'latest/stable',
      installDate: DateTime.now().subtract(const Duration(days: 35)),
    );
    registerMockSnapdService(
      installedSnaps: [snap],
      refreshableSnaps: [snap],
    );

    await tester.pumpApp(
      (_) => ProviderScope(
        overrides: [
          ...debProviderOverrides,
          launchProvider.overrideWith((_, _) => createMockSnapLauncher()),
          showLocalSystemAppsProvider.overrideWith((ref) => true),
        ],
        child: const ManagePage(),
      ),
    );
    await tester.pumpAndSettle();

    final updatedLabel = DateTime.now()
        .difference(snap.installDate!)
        .managePageUpdateSinceDateTimeAgo(tester.l10n);

    expect(find.snapTile('Firefox'), findsOneWidget);
    expect(find.text(updatedLabel), findsNothing);
  });

  testWidgets(
    'installed app tile gives action buttons their own focus border',
    (
      tester,
    ) async {
      final snap = createSnap(
        name: 'firefox',
        title: 'Firefox',
        version: '1.0',
        channel: 'latest/stable',
      );
      registerMockSnapdService(installedSnaps: [snap], refreshableSnaps: []);

      await tester.pumpApp(
        (_) => ProviderScope(
          overrides: [
            ...debProviderOverrides,
            launchProvider.overrideWith((_, _) => createMockSnapLauncher()),
            showLocalSystemAppsProvider.overrideWith((ref) => true),
          ],
          child: const ManagePage(),
        ),
      );
      await tester.pump();
      await tester.pump();

      final tile = find.snapTile('Firefox');
      final removeButton = find.descendant(
        of: tile,
        matching: find.buttonWithText(tester.l10n.snapActionRemoveLabel),
      );

      // The tile itself (YaruListTile) exists and is rendered
      expect(tile, findsOneWidget);

      // The remove button can be found and has a focus border for keyboard accessibility
      expect(removeButton, findsOneWidget);
      expect(
        find.ancestor(of: removeButton, matching: find.byType(YaruFocusBorder)),
        findsOneWidget,
      );
    },
  );

  testWidgets('launch desktop snap', (tester) async {
    await resetAllServices();
    registerMockSystemKind(SystemKind.classic);
    registerMockSnapdService(
      installedSnaps: nonRefreshableSnaps,
    );

    final snapLauncher = createMockSnapLauncher(isLaunchable: true);
    await tester.pumpApp(
      (_) => ProviderScope(
        overrides: [
          ...debProviderOverrides,
          launchProvider.overrideWith(
            (_, snap) => switch (snap.name) {
              'testsnap' => snapLauncher,
              _ => createMockSnapLauncher(),
            },
          ),
          showLocalSystemAppsProvider.overrideWith((ref) => true),
        ],
        child: const ManagePage(),
      ),
    );
    await tester.pump();
    await tester.pump();

    final testTile = find.snapTile('Test Snap');
    final testTile2 = find.snapTile('Another Test Snap');
    expect(testTile, findsOneWidget);
    expect(testTile2, findsOneWidget);

    final openButton = find
        .descendant(
          of: testTile,
          matching: find.buttonWithText(tester.l10n.snapActionOpenLabel),
        )
        .hitTestable();
    final openButton2 = find
        .descendant(
          of: testTile2,
          matching: find.buttonWithText(tester.l10n.snapActionOpenLabel),
        )
        .hitTestable();

    // Use the top-level scrollbar to ensure the buttons are visible before testing them.
    final scrollable = find.byType(Scrollable).first;

    await tester.scrollUntilVisible(
      openButton,
      kMinInteractiveDimension / 2,
      scrollable: scrollable,
    );
    expect(openButton, findsOneWidget);
    expect(openButton, isEnabled);

    expect(openButton2, findsNothing);

    await tester.tap(openButton);
    verify(snapLauncher.open()).called(1);
  });

  testWidgets('refresh snaps', (tester) async {
    await tester.pumpApp(
      (_) => ProviderScope(
        overrides: [
          ...debProviderOverrides,
          launchProvider.overrideWith((_, _) => createMockSnapLauncher()),
          showLocalSystemAppsProvider.overrideWith((ref) => true),
        ],
        child: const ManagePage(),
      ),
    );
    await tester.pumpAndSettle();

    final testTile = find.snapTile('Snap with an update');
    expect(testTile, findsOneWidget);
    expect(
      find.descendant(of: testTile, matching: find.textContaining('2.0')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: testTile, matching: find.text('latest/stable')),
      findsOneWidget,
    );

    await tester.tap(find.text(tester.l10n.managePageUpdateAllLabel));
    verify(
      snapd.refresh(
        refreshableSnaps.first.name,
        channel: anyNamed('channel'),
        classic: anyNamed('classic'),
      ),
    ).called(1);
  });

  testWidgets('refresh individual snap', (tester) async {
    final container = createContainer(
      overrides: [
        ...debProviderOverrides,
        launchProvider.overrideWith((_, _) => createMockSnapLauncher()),
        showLocalSystemAppsProvider.overrideWith((ref) => true),
      ],
    );

    await tester.pumpApp(
      (_) => UncontrolledProviderScope(
        container: container,
        child: const ManagePage(),
      ),
    );
    await container.read(snapModelProvider(snapData.name).future);
    await tester.pumpAndSettle();

    final testTile = find.snapTile('Snap with an update');
    expect(testTile, findsOneWidget);
    expect(
      find.descendant(of: testTile, matching: find.textContaining('2.0')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: testTile, matching: find.text('latest/stable')),
      findsOneWidget,
    );
    await tester.pumpAndSettle();

    verifyNever(snapd.refresh(any));
    await tester.tap(find.text(tester.l10n.snapActionUpdateLabel).first);
    verify(snapd.refresh(any, channel: anyNamed('channel'))).called(1);
  });

  group('refresh shortcut', () {
    Future<MockPackageKitService> pumpManagePage(
      WidgetTester tester, {
      List<Override> overrides = const [],
    }) async {
      final packageKit = createMockPackageKitService();
      createMockAppstreamService();
      await tester.pumpApp(
        (_) => ProviderScope(
          overrides: [
            ...debProviderOverrides,
            launchProvider.overrideWith((_, _) => createMockSnapLauncher()),
            ...overrides,
          ],
          child: const ManagePage(),
        ),
      );
      await tester.pumpAndSettle();
      clearInteractions(snapd);
      clearInteractions(packageKit);
      return packageKit;
    }

    for (final keys in [
      [LogicalKeyboardKey.f5],
      [LogicalKeyboardKey.controlLeft, LogicalKeyboardKey.keyR],
    ]) {
      testWidgets('${keys.last.keyLabel} checks for updates', (tester) async {
        final packageKit = await pumpManagePage(tester);

        for (final key in keys) {
          await tester.sendKeyDownEvent(key);
        }
        for (final key in keys.reversed) {
          await tester.sendKeyUpEvent(key);
        }
        await tester.pumpAndSettle();

        verify(snapd.find(filter: SnapFindFilter.refresh)).called(1);
        verify(packageKit.getUpdates()).called(1);
      });
    }

    testWidgets('F5 is ignored while updating all', (tester) async {
      await pumpManagePage(
        tester,
        overrides: [
          currentlyRefreshAllSnapsProvider.overrideWith((_) => ['firefox']),
        ],
      );

      await tester.sendKeyEvent(LogicalKeyboardKey.f5);
      await tester.pump();

      verifyNever(snapd.find(filter: SnapFindFilter.refresh));
    });
  });

  testWidgets('refreshing all', (tester) async {
    final mockChange = SnapdChange(
      id: '1234',
      spawnTime: DateTime(1970),
      kind: 'refresh-snap',
      tasks: [
        const SnapdTask(
          id: '',
          kind: 'download-snap',
          status: 'Doing',
          progress: SnapdTaskProgress(done: 1, total: 4),
        ),
      ],
    );

    final snapName = refreshableSnaps.first.name;
    when(
      snapd.getChanges(name: snapName),
    ).thenAnswer((_) async => [mockChange]);

    final container = createContainer(
      overrides: [
        ...debProviderOverrides,
        launchProvider.overrideWith((_, _) => createMockSnapLauncher()),
        showLocalSystemAppsProvider.overrideWith((ref) => true),
        activeChangeProvider.overrideWithBuild((_, _) => mockChange),
        currentlyRefreshAllSnapsProvider.overrideWith((_) => [snapName]),
      ],
    );

    await tester.pumpApp(
      (_) => UncontrolledProviderScope(
        container: container,
        child: const ManagePage(),
      ),
    );
    await container.read(snapModelProvider(snapData.name).future);
    await tester.pump();

    final refreshButton = find.buttonWithText(
      tester.l10n.snapActionUpdatingLabel,
    );
    expect(refreshButton, findsOneWidget);
    expect(refreshButton, isDisabled);

    final testTile = find.snapTile('Snap with an update');
    expect(testTile, findsOneWidget);
    final activeChangeStatus = find.byType(ActiveChangeStatus);
    expect(activeChangeStatus, findsOneWidget);
    final progressIndicator = find.descendant(
      of: testTile,
      matching: find.byType(YaruCircularProgressIndicator),
    );
    expect(progressIndicator, findsOneWidget);
    expect(
      tester.widget<YaruCircularProgressIndicator>(progressIndicator).value,
      equals(0.25),
    );
  });

  testWidgets('cancel refresh all', (tester) async {
    final mockChange = SnapdChange(id: '', spawnTime: DateTime(1970));

    await tester.pumpApp(
      (_) => ProviderScope(
        overrides: [
          ...debProviderOverrides,
          launchProvider.overrideWith((_, _) => createMockSnapLauncher()),
          activeChangeProvider.overrideWithBuild((_, _) => mockChange),
          currentlyRefreshAllSnapsProvider.overrideWith((_) => ['name']),
        ],
        child: const ManagePage(),
      ),
    );
    await tester.pumpAndSettle();

    final cancelButton = find.buttonWithText(tester.l10n.snapActionCancelLabel);
    expect(cancelButton, findsOneWidget);
    expect(cancelButton, isEnabled);
  });

  testWidgets('show app center update available', (tester) async {
    await resetAllServices();
    registerMockSystemKind(SystemKind.classic);
    registerMockSnapdService(
      localSnap: refreshableAppCenter,
      storeSnap: refreshableAppCenter,
      installedSnaps: [refreshableAppCenter],
      refreshableSnaps: [refreshableAppCenter],
    );

    final container = createContainer(
      overrides: [
        ...debProviderOverrides,
        launchProvider.overrideWith((_, _) => createMockSnapLauncher()),
        showLocalSystemAppsProvider.overrideWith((ref) => true),
      ],
    );

    await tester.pumpApp(
      (_) => UncontrolledProviderScope(
        container: container,
        child: const ManagePage(),
      ),
    );
    await tester.pump();

    final infoBox = find.widgetWithText(
      YaruInfoBox,
      tester.l10n.managePageOwnUpdateAvailable,
    );
    expect(infoBox, findsOneWidget);
  });

  testWidgets(
    'show quit to refresh label when update is available for open app',
    (tester) async {
      await resetAllServices();
      registerMockSystemKind(SystemKind.classic);
      registerMockSnapdService(
        localSnap: refreshableOpenApp,
        storeSnap: refreshableOpenApp,
        installedSnaps: [refreshableOpenApp],
        refreshableSnaps: [refreshableOpenApp],
      );

      final container = createContainer(
        overrides: [
          ...debProviderOverrides,
          launchProvider.overrideWith((_, _) => createMockSnapLauncher()),
          showLocalSystemAppsProvider.overrideWith((ref) => true),
        ],
      );

      await tester.pumpApp(
        (_) => UncontrolledProviderScope(
          container: container,
          child: const ManagePage(),
        ),
      );
      await tester.pumpAndSettle();

      final quitToUpdateNotice = find.widgetWithText(
        QuitToUpdateNotice,
        tester.l10n.managePageQuitToUpdate,
      );
      expect(quitToUpdateNotice, findsOneWidget);
    },
  );

  testWidgets('list deb updates on manage page', (tester) async {
    await resetAllServices();
    registerMockSystemKind(SystemKind.classic);
    registerMockSnapdService(installedSnaps: []);

    final debUpdate = createLocalDebInfo(
      id: 'gimp',
      name: 'GIMP',
      packageName: 'gimp',
      version: '2.10',
      updatePackageId: const PackageKitPackageId(
        name: 'gimp',
        version: '2.11',
      ),
    );

    await tester.pumpApp(
      (_) => ProviderScope(
        overrides: [
          launchProvider.overrideWith((_, _) => createMockSnapLauncher()),
          showLocalSystemAppsProvider.overrideWith((ref) => true),
          localDebsProvider.overrideWith((ref) async => [debUpdate]),
          localDebUpdatesModelProvider.overrideWith(LocalDebUpdatesModel.new),
        ],
        child: const ManagePage(),
      ),
    );
    await tester.pumpAndSettle();

    final debTile = find.snapTile('GIMP');
    expect(debTile, findsOneWidget);

    expect(
      find.descendant(
        of: debTile,
        matching: find.text('2.10 → 2.11'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('snap update tile shows installed → available version', (
    tester,
  ) async {
    await resetAllServices();
    registerMockSystemKind(SystemKind.classic);
    // The refresh candidate from the store carries the version on offer. The
    // installed version only lives in the local snap.
    registerMockSnapdService(
      installedSnaps: [createSnap(name: 'firefox', version: '1.0')],
      refreshableSnaps: [createSnap(name: 'firefox', version: '2.0')],
    );

    await tester.pumpApp(
      (_) => ProviderScope(
        overrides: [
          launchProvider.overrideWith((_, _) => createMockSnapLauncher()),
          showLocalSystemAppsProvider.overrideWith((ref) => true),
          localDebsProvider.overrideWith((ref) async => []),
          localDebUpdatesModelProvider.overrideWith(LocalDebUpdatesModel.new),
        ],
        child: const ManagePage(),
      ),
    );
    await tester.pumpAndSettle();

    final snapTile = find.snapTile('firefox');
    expect(snapTile, findsOneWidget);

    expect(
      find.descendant(of: snapTile, matching: find.text('1.0 → 2.0')),
      findsOneWidget,
    );
  });

  testWidgets('compulsory deb with update shows update button but not remove', (
    tester,
  ) async {
    await resetAllServices();
    registerMockSystemKind(SystemKind.classic);
    registerMockSnapdService(installedSnaps: []);

    final compulsoryDebWithUpdate = createLocalDebInfo(
      id: 'gnome-shell',
      name: 'GNOME Shell',
      packageName: 'gnome-shell',
      version: '45.0',
      updatePackageId: const PackageKitPackageId(
        name: 'gnome-shell',
        version: '46.0',
      ),
      compulsoryForDesktops: ['GNOME'],
    );

    await tester.pumpApp(
      (_) => ProviderScope(
        overrides: [
          launchProvider.overrideWith((_, _) => createMockSnapLauncher()),
          showLocalSystemAppsProvider.overrideWith((ref) => true),
          localDebsProvider.overrideWith(
            (ref) async => [compulsoryDebWithUpdate],
          ),
          localDebUpdatesModelProvider.overrideWith(LocalDebUpdatesModel.new),
          currentDesktopsProvider.overrideWithValue(['GNOME']),
        ],
        child: const ManagePage(),
      ),
    );
    await tester.pumpAndSettle();

    final debTile = find.snapTile('GNOME Shell');
    expect(debTile, findsOneWidget);

    // The update button must be present — compulsory status must not block it.
    expect(
      find.descendant(
        of: debTile,
        matching: find.buttonWithText(tester.l10n.snapActionUpdateLabel),
      ),
      findsOneWidget,
    );

    // The uninstall button must not appear anywhere on the page.
    expect(
      find.buttonWithText(tester.l10n.snapActionRemoveLabel),
      findsNothing,
    );
  });

  testWidgets('list installed debs on manage page', (tester) async {
    await tester.pumpApp(
      (_) => ProviderScope(
        overrides: [
          launchProvider.overrideWith((_, _) => createMockSnapLauncher()),
          showLocalSystemAppsProvider.overrideWith((ref) => true),
          localDebsProvider.overrideWith((ref) async => [defaultInstalledDeb]),
          localDebUpdatesModelProvider.overrideWith(LocalDebUpdatesModel.new),
        ],
        child: const ManagePage(),
      ),
    );
    await tester.pumpAndSettle();

    final debTile = find.snapTile('GIMP');
    expect(debTile, findsOneWidget);

    expect(
      find.descendant(of: debTile, matching: find.text('2.10')),
      findsOneWidget,
    );
  });

  testWidgets('third-party deb is listed with the installed apps', (
    tester,
  ) async {
    final chrome = LocalDebInfo(
      id: 'google-chrome-stable',
      packageInfo: const PackageKitPackageEvent(
        info: PackageKitInfo.installed,
        packageId: PackageKitPackageId(
          name: 'google-chrome-stable',
          version: '157.0',
          data: 'manual:google_llc-stable-main',
        ),
        summary: 'The web browser from Google',
      ),
    );
    final packageKit = createMockPackageKitService();
    final semantics = tester.ensureSemantics();

    await tester.pumpApp(
      (_) => ProviderScope(
        overrides: [
          launchProvider.overrideWith((_, _) => createMockSnapLauncher()),
          showLocalSystemAppsProvider.overrideWith((ref) => true),
          localDebsProvider.overrideWith((ref) async => []),
          thirdPartyDebsProvider.overrideWith((ref) async => [chrome]),
          localDebUpdatesModelProvider.overrideWith(LocalDebUpdatesModel.new),
          packageTypeFilterProvider.overrideWith((_) => PackageTypeFilter.deb),
        ],
        child: const ManagePage(),
      ),
    );
    await tester.pumpAndSettle();

    final tile = find.snapTile('google-chrome-stable');
    expect(tile, findsOneWidget);
    expect(
      find.descendant(of: tile, matching: find.byType(Clickable)),
      findsNothing,
    );
    final inkWell = tester.widget<InkWell>(
      find
          .ancestor(
            of: find.descendant(of: tile, matching: find.byType(AppIcon)),
            matching: find.byType(InkWell),
          )
          .first,
    );
    expect(inkWell.onTap, isNull);
    expect(
      find.bySemanticsLabel(RegExp('^google-chrome-stable, ')),
      findsOneWidget,
    );
    expect(
      find.bySemanticsLabel(
        RegExp(
          '^google-chrome-stable, .*'
          '${RegExp.escape(tester.l10n.managePageShowDetailsLabel)}',
        ),
      ),
      findsNothing,
    );

    await tester.tap(find.text('google-chrome-stable'));
    await tester.pumpAndSettle();
    expect(tile, findsOneWidget);

    final uninstall = find.descendant(
      of: tile,
      matching: find.text(tester.l10n.snapActionRemoveLabel),
    );
    await tester.ensureVisible(uninstall);
    await tester.pumpAndSettle();
    await tester.tap(uninstall);
    await tester.pumpAndSettle();
    verify(
      packageKit.remove(chrome.packageInfo.packageId, allowDeps: true),
    ).called(1);

    semantics.dispose();
  });

  testWidgets('mixed snap and deb updates shown', (tester) async {
    final debUpdate = createLocalDebInfo(
      id: 'gimp',
      name: 'GIMP',
      packageName: 'gimp',
      version: '2.10',
      updatePackageId: const PackageKitPackageId(
        name: 'gimp',
        version: '2.11',
      ),
    );

    await tester.pumpApp(
      (_) => ProviderScope(
        overrides: [
          launchProvider.overrideWith((_, _) => createMockSnapLauncher()),
          showLocalSystemAppsProvider.overrideWith((ref) => true),
          localDebsProvider.overrideWith((ref) async => [debUpdate]),
          localDebUpdatesModelProvider.overrideWith(LocalDebUpdatesModel.new),
        ],
        child: const ManagePage(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.snapTile('Snap with an update'), findsOneWidget);
    expect(find.snapTile('GIMP'), findsOneWidget);
  });

  testWidgets('package type filter shows only debs', (tester) async {
    await tester.pumpApp(
      (_) => ProviderScope(
        overrides: [
          launchProvider.overrideWith((_, _) => createMockSnapLauncher()),
          showLocalSystemAppsProvider.overrideWith((ref) => true),
          localDebsProvider.overrideWith((ref) async => [defaultInstalledDeb]),
          localDebUpdatesModelProvider.overrideWith(LocalDebUpdatesModel.new),
          packageTypeFilterProvider.overrideWith(
            (_) => PackageTypeFilter.deb,
          ),
        ],
        child: const ManagePage(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.snapTile('GIMP'), findsOneWidget);
    expect(find.snapTile('Test Snap'), findsNothing);
    expect(find.snapTile('Another Test Snap'), findsNothing);
  });

  testWidgets('search filter narrows results', (tester) async {
    await tester.pumpApp(
      (_) => ProviderScope(
        overrides: [
          launchProvider.overrideWith((_, _) => createMockSnapLauncher()),
          showLocalSystemAppsProvider.overrideWith((ref) => true),
          ...debProviderOverrides,
          localSnapFilterProvider.overrideWith((_) => 'Another'),
        ],
        child: const ManagePage(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.snapTile('Another Test Snap'), findsOneWidget);
    expect(find.snapTile('Test Snap'), findsNothing);
  });

  testWidgets('remove button hidden for compulsory deb', (tester) async {
    final compulsoryDeb = createLocalDebInfo(
      id: 'gnome-shell',
      name: 'GNOME Shell',
      packageName: 'gnome-shell',
      version: '45.0',
      compulsoryForDesktops: ['GNOME'],
    );

    await tester.pumpApp(
      (_) => ProviderScope(
        overrides: [
          launchProvider.overrideWith((_, _) => createMockSnapLauncher()),
          showLocalSystemAppsProvider.overrideWith((ref) => true),
          localDebsProvider.overrideWith((ref) async => [compulsoryDeb]),
          localDebUpdatesModelProvider.overrideWith(LocalDebUpdatesModel.new),
          currentDesktopsProvider.overrideWithValue(['GNOME']),
        ],
        child: const ManagePage(),
      ),
    );
    await tester.pumpAndSettle();

    final debTile = find.snapTile('GNOME Shell');
    expect(debTile, findsOneWidget);
    expect(
      find.descendant(
        of: debTile,
        matching: find.buttonWithText(tester.l10n.snapActionRemoveLabel),
      ),
      findsNothing,
    );
  });

  testWidgets('remove button shown for non-compulsory deb', (tester) async {
    await tester.pumpApp(
      (_) => ProviderScope(
        overrides: [
          launchProvider.overrideWith((_, _) => createMockSnapLauncher()),
          showLocalSystemAppsProvider.overrideWith((ref) => true),
          localDebsProvider.overrideWith((ref) async => [defaultInstalledDeb]),
          localDebUpdatesModelProvider.overrideWith(LocalDebUpdatesModel.new),
          currentDesktopsProvider.overrideWithValue(['GNOME']),
        ],
        child: const ManagePage(),
      ),
    );
    await tester.pumpAndSettle();

    final debTile = find.snapTile('GIMP');
    expect(debTile, findsOneWidget);

    final scrollable = find.byType(Scrollable).first;
    final removeButton = find.descendant(
      of: debTile,
      matching: find.buttonWithText(tester.l10n.snapActionRemoveLabel),
    );
    await tester.scrollUntilVisible(
      removeButton,
      kMinInteractiveDimension / 2,
      scrollable: scrollable,
    );
    expect(removeButton, findsOneWidget);
  });

  testWidgets('deb uninstall in progress labels cancel button', (
    tester,
  ) async {
    final activeDeb = createLocalDebInfo(
      id: 'gimp',
      name: 'GIMP',
      packageName: 'gimp',
      version: '2.10',
      activeTransactionId: 42,
    );
    final semantics = tester.ensureSemantics();

    await tester.pumpApp(
      (_) => ProviderScope(
        overrides: [
          currentDesktopsProvider.overrideWithValue(['GNOME']),
          packageKitTransactionProgressProvider.overrideWithBuild((
            ref,
            transactionId,
          ) {
            return 0.25;
          }),
        ],
        child: ManageAppActions(
          app: ManageAppData.localDeb(debInfo: activeDeb),
        ),
      ),
    );
    await tester.pump();

    final cancelLabel = tester.l10n.managePageCancelActionSemanticLabel(
      tester.l10n.snapActionRemovingLabel,
      ManageAppData.localDeb(debInfo: activeDeb).name,
    );

    expect(find.bySemanticsLabel(cancelLabel), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('deb update tile names a removal started elsewhere', (
    tester,
  ) async {
    final activeDeb = createLocalDebInfo(
      id: 'gimp',
      name: 'GIMP',
      packageName: 'gimp',
      version: '2.10',
      updatePackageId: const PackageKitPackageId(name: 'gimp', version: '2.11'),
      activeTransactionId: 42,
    ).copyWith(activeTransactionKind: PackageKitMutationKind.remove);

    await tester.pumpApp(
      (_) => ProviderScope(
        overrides: [
          currentDesktopsProvider.overrideWithValue(['GNOME']),
          packageKitTransactionProgressProvider.overrideWithBuild(
            (ref, transactionId) => 0.25,
          ),
        ],
        child: ManageAppActions(
          app: ManageAppData.localDeb(debInfo: activeDeb),
          showOnlyUpdate: true,
        ),
      ),
    );
    await tester.pump();

    expect(find.text(tester.l10n.snapActionRemovingLabel), findsOneWidget);
    expect(find.text(tester.l10n.snapActionUpdatingLabel), findsNothing);
  });

  testWidgets('deb update tile shows cancel while the update is preparing', (
    tester,
  ) async {
    final deb = createLocalDebInfo(
      id: 'gimp',
      name: 'GIMP',
      packageName: 'gimp',
      version: '2.10',
      updatePackageId: const PackageKitPackageId(name: 'gimp', version: '2.11'),
    );

    await tester.pumpApp(
      (_) => ProviderScope(
        overrides: [
          currentDesktopsProvider.overrideWithValue(['GNOME']),
          preparingDebUpdatesProvider.overrideWith((ref) => {'gimp'}),
          packageKitTransactionProgressProvider.overrideWithBuild(
            (ref, transactionId) => null,
          ),
        ],
        child: ManageAppActions(
          app: ManageAppData.localDeb(debInfo: deb),
          showOnlyUpdate: true,
        ),
      ),
    );
    await tester.pump();

    expect(find.text(tester.l10n.snapActionUpdatingLabel), findsOneWidget);
    expect(
      find.buttonWithText(tester.l10n.snapActionCancelLabel),
      findsOneWidget,
    );
    expect(
      find.buttonWithText(tester.l10n.snapActionUpdateLabel),
      findsNothing,
    );
  });

  testWidgets('update all triggers both snap refresh and deb update', (
    tester,
  ) async {
    final debUpdate = createLocalDebInfo(
      id: 'gimp',
      name: 'GIMP',
      packageName: 'gimp',
      version: '2.10',
      updatePackageId: const PackageKitPackageId(
        name: 'gimp',
        version: '2.11',
      ),
    );

    final mockPackageKit = createMockPackageKitService();

    await tester.pumpApp(
      (_) => ProviderScope(
        overrides: [
          launchProvider.overrideWith((_, _) => createMockSnapLauncher()),
          showLocalSystemAppsProvider.overrideWith((ref) => true),
          localDebsProvider.overrideWith((ref) async => [debUpdate]),
          localDebUpdatesModelProvider.overrideWith(LocalDebUpdatesModel.new),
        ],
        child: const ManagePage(),
      ),
    );
    await tester.pumpAndSettle();

    // Both snap and deb updates should be shown
    expect(find.snapTile('Snap with an update'), findsOneWidget);
    expect(find.snapTile('GIMP'), findsOneWidget);

    // Tap update all
    await tester.tap(find.text(tester.l10n.managePageUpdateAllLabel));
    await tester.pump();

    // Verify snap refresh was called
    verify(
      snapd.refresh(
        refreshableSnaps.first.name,
        channel: anyNamed('channel'),
        classic: anyNamed('classic'),
      ),
    ).called(1);

    // Verify deb update was called
    verify(mockPackageKit.update(any, onlyTrusted: anyNamed('onlyTrusted')))
        .called(1);
  });

  testWidgets('package type filter is shown on classic', (tester) async {
    await tester.pumpApp(
      (_) => ProviderScope(
        overrides: [
          ...debProviderOverrides,
          launchProvider.overrideWith((_, _) => createMockSnapLauncher()),
        ],
        child: const ManagePage(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text(tester.l10n.managePagePackageTypeLabel), findsOneWidget);
  });

  group('on Core Desktop', () {
    late MockPackageKitService packageKit;

    setUp(() {
      registerMockSystemKind(SystemKind.core);
      createMockAppstreamService(
        components: [defaultInstalledDeb.component!],
      );
      packageKit = createMockPackageKitService(
        installedPackages: [defaultInstalledDeb.packageInfo],
        availableUpdates: [
          PackageKitPackageEvent(
            info: PackageKitInfo.available,
            packageId: defaultInstalledDeb.packageInfo.packageId,
            summary: 'update',
          ),
        ],
      );
    });

    Future<void> pumpManagePage(
      WidgetTester tester, {
      List<Override> overrides = const [],
    }) async {
      await tester.pumpApp(
        (_) => ProviderScope(
          overrides: [
            launchProvider.overrideWith((_, _) => createMockSnapLauncher()),
            showLocalSystemAppsProvider.overrideWith((ref) => true),
            ...overrides,
          ],
          child: const ManagePage(),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('lists only snaps and hides the package type filter', (
      tester,
    ) async {
      await pumpManagePage(tester);

      expect(find.snapTile('Snap with an update'), findsOneWidget);
      expect(find.snapTile('Test Snap'), findsOneWidget);
      expect(find.snapTile('GIMP'), findsNothing);
      expect(
        find.text(tester.l10n.managePageUpdatesAvailable(1)),
        findsOneWidget,
      );
      expect(find.text(tester.l10n.managePagePackageTypeLabel), findsNothing);
      verifyZeroInteractions(packageKit);
    });

    testWidgets('check for updates checks only snaps', (tester) async {
      await pumpManagePage(tester);
      clearInteractions(snapd);

      await tester.tap(find.text(tester.l10n.managePageCheckForUpdates));
      await tester.pumpAndSettle();

      verify(snapd.find(filter: SnapFindFilter.refresh)).called(1);
      verifyZeroInteractions(packageKit);
    });

    testWidgets('update all refreshes only snaps', (tester) async {
      await pumpManagePage(tester);

      await tester.tap(find.text(tester.l10n.managePageUpdateAllLabel));
      await tester.pump();

      verify(
        snapd.refresh(
          refreshableSnaps.first.name,
          channel: anyNamed('channel'),
          classic: anyNamed('classic'),
        ),
      ).called(1);
      verifyZeroInteractions(packageKit);
    });

    testWidgets('cancel stops the snap refresh only', (tester) async {
      await pumpManagePage(
        tester,
        overrides: [
          activeChangeProvider.overrideWithBuild(
            (_, _) => SnapdChange(id: '', spawnTime: DateTime(1970)),
          ),
          currentlyRefreshAllSnapsProvider.overrideWith(
            (_) => [refreshableSnaps.first.name],
          ),
        ],
      );

      await tester.tap(find.text(tester.l10n.snapActionCancelLabel));
      await tester.pumpAndSettle();

      expect(find.text(tester.l10n.snapActionCancelLabel), findsNothing);
      expect(tester.takeException(), isNull);
      verifyZeroInteractions(packageKit);
    });
  });
}

extension on CommonFinders {
  Finder snapTile(String title) => ancestor(
    of: text(title),
    matching: byType(YaruListTile),
  );
  Finder buttonWithText(String text) => ancestor(
    of: this.text(text),
    matching: byWidgetPredicate((widget) => widget is ButtonStyleButton),
  );
}
