import 'dart:async';

import 'package:app_center/apps/app_details_entry.dart';
import 'package:app_center/apps/app_details_model.dart';
import 'package:app_center/apps/app_details_state.dart';
import 'package:app_center/apps/apps_utils.dart';
import 'package:app_center/apps/package_details_backend.dart';
import 'package:app_center/apps/unified_app_page.dart';
import 'package:app_center/apps/uninstall_format_dialog.dart';
import 'package:app_center/l10n.dart';
import 'package:app_center/mapping/package_source_descriptor.dart';
import 'package:app_center/system_kind/system_kind.dart';
import 'package:app_center/widgets/widgets.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_html/flutter_html.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ubuntu_service/ubuntu_service.dart';
import 'package:yaru/yaru.dart';

import 'test_utils.dart';

const _entry = AppDetailsEntry.snap('testsnap');
const _debEntry = AppDetailsEntry.debComponent('org.test.app');

/// StoreApp adds the mouse to the drag-scroll devices.
Widget _storeScrollBehavior(Widget child) => ScrollConfiguration(
  behavior: const MaterialScrollBehavior().copyWith(
    dragDevices: {
      PointerDeviceKind.mouse,
      PointerDeviceKind.touch,
      PointerDeviceKind.stylus,
      PointerDeviceKind.unknown,
      PointerDeviceKind.trackpad,
    },
  ),
  child: child,
);

void main() {
  tearDown(resetAllServices);

  late Completer<ResolvedAppIdentity> lookup;

  /// Opens the page with the identity lookup still running.
  Future<void> pumpPage(
    WidgetTester tester, {
    ObservedOperation? activeOperation,
    PackageSourceSnapshot? snap,
    PackageSourceSnapshot? deb,
    bool debEntry = false,
    Widget Function(Widget child)? wrap,
    SystemKind systemKind = SystemKind.classic,
  }) async {
    final entry = debEntry ? _debEntry : _entry;
    registerMockSystemKind(systemKind);
    lookup = Completer();
    final backend = FakePackageDetailsBackend();
    final container = createContainer(
      overrides: [
        packageDetailsBackendsProvider.overrideWithValue({
          PackageFormat.snap: backend,
          PackageFormat.deb: backend,
        }),
        appDetailsIdentityProvider(entry).overrideWith((ref) => lookup.future),
        appDetailsRatingsProvider(
          'testsnap',
        ).overrideWith((ref) => const AsyncData(null)),
        fakeSnapshotProvider(testSnapKey).overrideWith(
          (ref) => AsyncData(
            snap ??
                createSourceSnapshot(
                  testSnapKey,
                  activeOperation: activeOperation,
                ),
          ),
        ),
        fakeSnapshotProvider(testDebKey).overrideWith(
          (ref) => AsyncData(
            deb ??
                createSourceSnapshot(
                  testDebKey,
                  activeOperation: activeOperation,
                ),
          ),
        ),
      ],
    );
    Widget page = UnifiedAppPage(entry: entry);
    if (wrap != null) {
      page = wrap(page);
    }
    // Dialogs pushed onto the root Navigator read providers, so the scope
    // must sit above the MaterialApp.
    tester.view.physicalSize =
        (const Size(800, 600) + const Offset(54, 54)) *
        tester.view.devicePixelRatio;
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: ThemeData(fontFamily: 'UbuntuRegular'),
          localizationsDelegates: localizationsDelegates,
          home: Scaffold(body: Builder(builder: (_) => page)),
        ),
      ),
    );
    await tester.pump();
  }

  Future<void> finishLookup(
    WidgetTester tester, {
    bool snap = true,
    bool deb = false,
  }) async {
    lookup.complete(createResolvedIdentity(snap: snap, deb: deb));
    // The icon's loading shimmer never stops, so pumpAndSettle would time out.
    await tester.pump();
    await tester.pump();
  }

  testWidgets('shows only a spinner and no format menu until decided', (
    tester,
  ) async {
    await pumpPage(tester);

    expect(find.byType(YaruCircularProgressIndicator), findsOneWidget);
    expect(find.byType(YaruSplitButton), findsNothing);
    expect(find.byIcon(YaruIcons.view_more), findsNothing);

    await finishLookup(tester);

    expect(find.byType(YaruCircularProgressIndicator), findsNothing);
    expect(find.text(tester.l10n.snapActionInstallLabel), findsOneWidget);
    // A single package format leaves nothing to choose from.
    expect(find.byIcon(YaruIcons.view_more), findsNothing);
  });

  testWidgets('shows the format menu for several formats', (tester) async {
    await pumpPage(tester);

    await finishLookup(tester, snap: true, deb: true);

    expect(find.byIcon(YaruIcons.view_more), findsOneWidget);
  });

  testWidgets('offers no package format choice on core', (tester) async {
    await pumpPage(tester, systemKind: SystemKind.core);
    await finishLookup(tester);

    expect(find.text(tester.l10n.snapActionInstallLabel), findsOneWidget);
    expect(find.byIcon(YaruIcons.view_more), findsNothing);
    expect(
      find.text(tester.l10n.appDetailsChoosePackageFormatAction),
      findsNothing,
    );
    expect(find.text(tester.l10n.appDetailsPackageFormatLabel), findsOneWidget);
    expect(find.text(tester.l10n.managePagePackageTypeSnap), findsOneWidget);
  });

  testWidgets('hides a running change until decided', (tester) async {
    await pumpPage(
      tester,
      activeOperation: const ObservedOperation(
        kind: OperationKind.install,
        targetId: 'latest/stable',
        progress: 0.4,
      ),
    );
    expect(find.byType(ActiveChangeStatus), findsNothing);

    await finishLookup(tester);
    expect(find.byType(ActiveChangeStatus), findsOneWidget);
  });

  testWidgets('shows the download size of an update', (tester) async {
    await pumpPage(
      tester,
      snap: createSourceSnapshot(
        testSnapKey,
        installState: InstallState.installed,
        withUpdate: true,
      ),
    );
    await finishLookup(tester);

    expect(find.text(tester.l10n.snapPageDownloadSizeLabel), findsOneWidget);
    expect(find.text(tester.l10n.appDetailsInstalledSizeLabel), findsNothing);
  });

  testWidgets('shows the package name and format in the additional info', (
    tester,
  ) async {
    await pumpPage(tester);
    await finishLookup(tester);

    expect(find.text(tester.l10n.appDetailsPackageNameLabel), findsOneWidget);
    expect(find.text('testsnap'), findsOneWidget);
    expect(find.text(tester.l10n.appDetailsPackageFormatLabel), findsOneWidget);
    expect(
      find.text(tester.l10n.managePagePackageTypeSnap),
      findsOneWidget,
    );
  });

  testWidgets('shows the deb package name and format in the additional info', (
    tester,
  ) async {
    await pumpPage(tester, debEntry: true);
    await finishLookup(tester, snap: false, deb: true);

    expect(find.text(tester.l10n.appDetailsPackageNameLabel), findsOneWidget);
    expect(find.text('test-app'), findsOneWidget);
    expect(
      find.text(tester.l10n.managePagePackageTypeDeb),
      findsOneWidget,
    );
  });

  testWidgets('asks which format to uninstall when several are installed', (
    tester,
  ) async {
    await pumpPage(
      tester,
      snap: createSourceSnapshot(
        testSnapKey,
        installState: InstallState.installed,
      ),
      deb: createSourceSnapshot(
        testDebKey,
        installState: InstallState.installed,
      ),
    );
    await finishLookup(tester, snap: true, deb: true);

    await tester.tap(find.text(tester.l10n.snapActionRemoveLabel));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    // The dialog's content and cancel behavior are covered by its own tests.
    expect(find.byType(UninstallFormatDialog), findsOneWidget);
    expect(find.byType(ActiveChangeStatus), findsNothing);
  });

  testWidgets('uninstalls a single installed format directly', (tester) async {
    await pumpPage(
      tester,
      snap: createSourceSnapshot(
        testSnapKey,
        installState: InstallState.installed,
      ),
    );
    await finishLookup(tester);

    await tester.tap(find.text(tester.l10n.snapActionRemoveLabel));
    await tester.pump();

    // Only one format was installed, so the uninstall ran directly and no
    // format dialog appeared.
    expect(find.text(tester.l10n.appDetailsUninstallBothLabel), findsNothing);
    expect(find.byType(ActiveChangeStatus), findsOneWidget);
  });

  testWidgets('wraps the page content in a single selection area', (
    tester,
  ) async {
    await pumpPage(tester);
    await finishLookup(tester);

    expect(find.byType(SelectionArea), findsOneWidget);
    for (final sample in [
      find.text('Snap summary'),
      find.text('Snap description'),
      find.text('MIT'),
    ]) {
      expect(
        find.ancestor(of: sample, matching: find.byType(SelectionArea)),
        findsOneWidget,
      );
    }
    // The markdown description joins the page-wide selection instead of
    // creating one selectable text per paragraph.
    expect(find.byType(SelectableText), findsNothing);
  });

  testWidgets('deb descriptions join the page selection', (tester) async {
    await pumpPage(tester, debEntry: true);
    await finishLookup(tester, snap: false, deb: true);

    expect(find.byType(Html), findsOneWidget);
    expect(
      find.ancestor(
        of: find.text('Deb description'),
        matching: find.byType(SelectionArea),
      ),
      findsOneWidget,
    );
    // With a single package format there is nothing to choose, so the
    // "choose package format" menu is hidden.
    expect(find.byIcon(YaruIcons.view_more), findsNothing);
  });

  testWidgets('action buttons are excluded from the selection', (tester) async {
    await pumpPage(tester);
    await finishLookup(tester);

    // Page text has a selection registrar above it, but the action buttons
    // are wrapped in a disabled selection container, so they have none.
    final install = tester.element(
      find.text(tester.l10n.snapActionInstallLabel),
    );
    expect(SelectionContainer.maybeOf(install), isNull);
    final summary = tester.element(find.text('Snap summary'));
    expect(SelectionContainer.maybeOf(summary), isNotNull);
  });

  testWidgets('selecting across page sections copies text from all of them', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    try {
      final clipboardCalls = <MethodCall>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (message) async {
          clipboardCalls.add(message);
          return message.method == 'Clipboard.getData'
              ? <String, dynamic>{'text': ''}
              : null;
        },
      );

      await pumpPage(tester);
      await finishLookup(tester);

      final start = tester.getCenter(find.text('Snap summary'));
      final end = tester.getCenter(find.text('Snap description'));
      final gesture = await tester.startGesture(
        start,
        kind: PointerDeviceKind.mouse,
      );
      for (var i = 0; i < 10; i++) {
        await gesture.moveBy((end - start) / 10);
        await tester.pump();
      }
      await gesture.up();
      await tester.pump();

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();

      final setData = clipboardCalls
          .where((call) => call.method == 'Clipboard.setData')
          .toList();
      expect(setData, isNotEmpty);
      final copied = setData.single.arguments as Map;
      // The selection starts and ends mid-word, so only check the parts of
      // both sections that the dragged range must cover.
      expect(copied['text'] as String, contains('mmary'));
      expect(copied['text'] as String, contains('Snap de'));
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('keeps scrolling with the mouse wheel and the keyboard', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    try {
      await pumpPage(tester);
      await finishLookup(tester);

      // Shrink the window so the page content overflows.
      tester.view.physicalSize =
          (const Size(800, 250) + const Offset(54, 54)) *
          tester.view.devicePixelRatio;
      addTearDown(tester.view.resetPhysicalSize);
      await tester.pump();

      final position = Scrollable.of(tester.element(find.text('Snap summary')))
          .position;
      expect(position.maxScrollExtent, greaterThan(0));

      // Mouse wheel. After shrinking the window, the summary is below the
      // fold, so the events target the visible app title.
      final visibleText = find.text('Snap App');
      await tester.sendEventToBinding(
        PointerScrollEvent(
          scrollDelta: const Offset(0, 60),
          position: tester.getCenter(visibleText),
        ),
      );
      await tester.pump();
      expect(position.pixels, greaterThan(0));
      position.jumpTo(0);

      // PageDown while the selection area has the focus.
      final click = await tester.startGesture(
        tester.getCenter(visibleText),
        kind: PointerDeviceKind.mouse,
      );
      await click.up();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(position.pixels, greaterThan(0));
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('mouse drags select text instead of scrolling the page', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    try {
      final clipboardCalls = <MethodCall>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (message) async {
          clipboardCalls.add(message);
          return message.method == 'Clipboard.getData'
              ? <String, dynamic>{'text': ''}
              : null;
        },
      );

      await pumpPage(tester, wrap: _storeScrollBehavior);
      await finishLookup(tester);

      // Shrink the window so the page can scroll.
      tester.view.physicalSize =
          (const Size(800, 250) + const Offset(54, 54)) *
          tester.view.devicePixelRatio;
      addTearDown(tester.view.resetPhysicalSize);
      await tester.pump();

      final position = Scrollable.of(
        tester.element(find.text('Snap App')),
      ).position;
      expect(position.maxScrollExtent, greaterThan(0));

      // Drag the mouse downwards across the text.
      final drag = await tester.startGesture(
        tester.getCenter(find.text('Snap App')),
        kind: PointerDeviceKind.mouse,
      );
      for (var i = 0; i < 10; i++) {
        await drag.moveBy(const Offset(0, 12));
        await tester.pump();
      }
      await drag.up();
      await tester.pump();

      expect(position.pixels, 0, reason: 'the mouse drag must not scroll');

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();

      final setData = clipboardCalls
          .where((call) => call.method == 'Clipboard.setData')
          .toList();
      expect(setData, isNotEmpty);
      expect((setData.single.arguments as Map)['text'] as String, isNotEmpty);

      // Touch drags still scroll the page.
      final touch = await tester.startGesture(
        tester.getCenter(find.text('Snap App')),
      );
      for (var i = 0; i < 10; i++) {
        await touch.moveBy(const Offset(0, -12));
        await tester.pump();
      }
      await touch.up();
      await tester.pump();
      expect(position.pixels, greaterThan(0));
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('mouse drags over empty areas scroll the page', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    try {
      await pumpPage(tester, wrap: _storeScrollBehavior);
      await finishLookup(tester);

      // Shrink the window so the page can scroll.
      tester.view.physicalSize =
          (const Size(800, 250) + const Offset(54, 54)) *
          tester.view.devicePixelRatio;
      addTearDown(tester.view.resetPhysicalSize);
      await tester.pump();

      final position = Scrollable.of(
        tester.element(find.text('Snap App')),
      ).position;
      expect(position.maxScrollExtent, greaterThan(0));

      // The app icon is not text, so a mouse drag starting on it pans the
      // page instead of selecting.
      final drag = await tester.startGesture(
        tester.getCenter(find.byType(AppIcon)),
        kind: PointerDeviceKind.mouse,
      );
      for (var i = 0; i < 10; i++) {
        await drag.moveBy(const Offset(0, -12));
        await tester.pump();
      }
      await drag.up();
      await tester.pump();
      expect(position.pixels, greaterThan(0));
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  // latest/stable is strict and latest/beta is classic; the first is default.
  // On core, a classic default falls back to the first strict channel.
  for (final (kind, channels, enabled, classicShown) in [
    (SystemKind.core, ['latest/beta'], false, true),
    (SystemKind.core, ['latest/beta', 'latest/stable'], true, false),
    (SystemKind.core, ['latest/stable', 'latest/beta'], true, false),
    (SystemKind.classic, ['latest/beta'], true, true),
    (SystemKind.classic, ['latest/beta', 'latest/stable'], true, true),
  ]) {
    testWidgets(
      'install from $channels on ${kind.name} is '
      '${enabled ? 'enabled' : 'disabled'}',
      (tester) async {
        await pumpPage(
          tester,
          snap: createSourceSnapshot(testSnapKey, channels: channels),
          systemKind: kind,
        );
        await finishLookup(tester);

        final install = tester.widget<YaruSplitButton>(
          find.ancestor(
            of: find.text(tester.l10n.snapActionInstallLabel),
            matching: find.byType(YaruSplitButton),
          ),
        );
        expect(install.onPressed != null, enabled);
        expect(
          find.byTooltip(tester.l10n.appInstallClassicUnavailableTooltip),
          enabled ? findsNothing : findsOneWidget,
        );
        expect(
          find.text(AppConfinement.classic.localize(tester.l10n)),
          classicShown ? findsOneWidget : findsNothing,
        );
      },
    );
  }

  group('classic confinement tooltip stays hidden', () {
    Finder tooltip(WidgetTester tester) =>
        find.byTooltip(tester.l10n.appInstallClassicUnavailableTooltip);

    testWidgets('when install is blocked by the other format', (tester) async {
      await pumpPage(
        tester,
        snap: createSourceSnapshot(testSnapKey, channels: ['latest/beta']),
        deb: createSourceSnapshot(
          testDebKey,
          installState: InstallState.installed,
        ),
        systemKind: SystemKind.core,
      );
      await finishLookup(tester, deb: true);

      expect(tooltip(tester), findsNothing);
    });

    testWidgets('when the install target is unavailable', (tester) async {
      await pumpPage(
        tester,
        snap: createSourceSnapshot(
          testSnapKey,
        ).copyWith(installCandidate: null, targets: []),
        systemKind: SystemKind.core,
      );
      await finishLookup(tester);

      expect(find.text(tester.l10n.snapActionInstallLabel), findsOneWidget);
      expect(
        tester.widget<YaruSplitButton>(find.byType(YaruSplitButton)).onPressed,
        isNull,
      );
      expect(tooltip(tester), findsNothing);
    });

    for (final withUpdate in [false, true]) {
      testWidgets(
        'for an installed classic-confinement snap on Core Desktop with '
        '${withUpdate ? 'Update' : 'Open'} as the main action',
        (tester) async {
          await pumpPage(
            tester,
            snap: createSourceSnapshot(
              testSnapKey,
              installState: InstallState.installed,
              installedChannel: 'latest/beta',
              canLaunch: true,
              withUpdate: withUpdate,
            ),
            systemKind: SystemKind.core,
          );
          await finishLookup(tester);

          expect(
            find.text(
              withUpdate
                  ? tester.l10n.snapActionUpdateLabel
                  : tester.l10n.snapActionOpenLabel,
            ),
            findsOneWidget,
          );
          expect(
            tester
                .widget<YaruSplitButton>(find.byType(YaruSplitButton))
                .onPressed,
            isNotNull,
          );
          expect(tooltip(tester), findsNothing);
        },
      );
    }
  });
}
