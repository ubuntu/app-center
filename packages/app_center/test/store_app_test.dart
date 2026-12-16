import 'dart:async';
import 'dart:ui';

import 'package:app_center/addons/addons.dart';
import 'package:app_center/error/error_l10n.dart';
import 'package:app_center/explore/explore.dart';
import 'package:app_center/manage/manage.dart';
import 'package:app_center/media_support/media_support.dart';
import 'package:app_center/packagekit/packagekit.dart';
import 'package:app_center/providers/error_stream_provider.dart';
import 'package:app_center/ratings/ratings.dart';
import 'package:app_center/search/search_field.dart';
import 'package:app_center/snapd/snapd.dart';
import 'package:app_center/store/store_app.dart';
import 'package:app_center/store/store_routes.dart';
import 'package:app_center/system_kind/system_kind.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gtk/gtk.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mockito/mockito.dart';
import 'package:packagekit/packagekit.dart';
import 'package:snapd/snapd.dart';
import 'package:ubuntu_service/ubuntu_service.dart';
import 'package:yaru/yaru.dart';

import 'test_utils.dart';
import 'test_utils.mocks.dart';

void main() {
  final binding = TestAppBinding();
  setUp(() => registerMockSystemKind(SystemKind.classic));
  tearDown(resetAllServices);

  group('App Center deep links', () {
    late MockPackageKitService kit;
    late List<MethodCall> windowCalls;

    setUp(() {
      windowCalls = [];
      const channel = MethodChannel('window_manager');
      binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        (call) async {
          windowCalls.add(call);
          return null;
        },
      );
      addTearDown(
        () => binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          null,
        ),
      );
    });

    Future<GtkApplicationNotifier> pumpStoreApp(
      WidgetTester tester, {
      String? uri,
    }) async {
      final app = GtkApplicationNotifier(uri == null ? [] : [uri]);
      registerServiceInstance(app);
      addTearDown(app.dispose);
      registerMockRatingsService();
      registerMockSnapdService();
      registerMockDriversService();
      kit = createMockPackageKitService();

      await tester.pumpWidget(const ProviderScope(child: StoreApp()));
      await tester.pumpAndSettle();
      return app;
    }

    for (final testCase in [
      (name: 'empty arguments', args: <String>[]),
      (name: 'unsupported arguments', args: ['--unsupported']),
      (name: 'repeated deep links', args: ['appcenter://addons']),
    ]) {
      testWidgets('requests focus for every delivery of ${testCase.name}', (
        tester,
      ) async {
        final app = await pumpStoreApp(tester);
        expect(windowCalls, isEmpty);

        for (var delivery = 1; delivery <= 2; delivery++) {
          app.notifyCommandLine(testCase.args);
          await tester.pumpAndSettle();

          expect(
            windowCalls.map((call) => call.method),
            List.filled(delivery, 'focus'),
          );
        }

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        windowCalls.clear();

        app.notifyCommandLine(testCase.args);
        await tester.pumpAndSettle();

        expect(windowCalls, isEmpty);
      });
    }

    for (final entry in {
      'appcenter://addons': AddonsPage,
      'appcenter://addons/media-support': MediaSupportPage,
    }.entries) {
      testWidgets('opens ${entry.key} on launch', (tester) async {
        await pumpStoreApp(tester, uri: entry.key);

        expect(find.byType(entry.value), findsOneWidget);
        verifyNever(kit.installAll(any));
        verifyNever(kit.updateAllPackages(any));
        verifyNever(kit.removeAll(any));

        await tester.tap(find.byType(YaruBackButton));
        await tester.pumpAndSettle();
        expect(find.byType(ExplorePage), findsOneWidget);
      });

      testWidgets('opens ${entry.key} while running and preserves Back', (
        tester,
      ) async {
        final app = await pumpStoreApp(tester);
        await tester.tap(
          find.widgetWithText(YaruMasterTile, tester.l10n.managePageLabel),
        );
        await tester.pumpAndSettle();
        expect(find.byType(ManagePage), findsOneWidget);

        app.notifyCommandLine([entry.key]);
        await tester.pumpAndSettle();
        expect(find.byType(entry.value), findsOneWidget);

        app.notifyCommandLine(['appcenter://unknown']);
        await tester.pumpAndSettle();
        expect(find.byType(entry.value), findsOneWidget);

        await tester.tap(find.byType(YaruBackButton));
        await tester.pumpAndSettle();
        expect(find.byType(ManagePage), findsOneWidget);

        for (var request = 0; request < 2; request++) {
          app.notifyCommandLine([entry.key]);
          await tester.pumpAndSettle();
          expect(find.byType(entry.value), findsOneWidget);

          await tester.tap(find.byType(YaruBackButton));
          await tester.pumpAndSettle();
          expect(find.byType(ManagePage), findsOneWidget);
        }
      });
    }

    testWidgets('unknown host shows Home on launch', (tester) async {
      await pumpStoreApp(tester, uri: 'appcenter://unknown');

      expect(find.byType(ExplorePage), findsOneWidget);
      expect(find.byType(YaruBackButton), findsNothing);
    });

    testWidgets('unknown Add-ons path opens Add-ons', (tester) async {
      final app = await pumpStoreApp(tester);

      app.notifyCommandLine(['appcenter://addons/unknown']);
      await tester.pumpAndSettle();

      expect(find.byType(AddonsPage), findsOneWidget);
    });

    group('on core', () {
      setUp(() => registerMockSystemKind(SystemKind.core));

      for (final args in [
        ['/path/to/local.deb'],
        ['appcenter://addons/media-support'],
        ['--gst', 'H.265 decoder|gstreamer1(decoder-video/x-h265)()(64bit)'],
      ]) {
        testWidgets('${args.first} shows the start page on launch', (
          tester,
        ) async {
          final app = GtkApplicationNotifier(args);
          registerServiceInstance(app);
          addTearDown(app.dispose);
          registerMockRatingsService();
          registerMockSnapdService();
          registerMockDriversService();
          kit = createMockPackageKitService();

          await tester.pumpWidget(const ProviderScope(child: StoreApp()));
          await tester.pumpAndSettle();

          expect(find.byType(ExplorePage), findsOneWidget);
          expect(find.byType(YaruBackButton), findsNothing);
          expect(find.byType(AlertDialog), findsNothing);
        });

        testWidgets('${args.first} shows the start page while running', (
          tester,
        ) async {
          // On Core Desktop the Manage page renders its filter row without
          // waiting on PackageKit, which overflows the default test view.
          addTearDown(tester.view.reset);
          tester.view.physicalSize =
              const Size(1400, 800) * tester.view.devicePixelRatio;
          final app = await pumpStoreApp(tester);
          await tester.tap(
            find.widgetWithText(YaruMasterTile, tester.l10n.managePageLabel),
          );
          await tester.pumpAndSettle();
          app.notifyCommandLine(['--updates']);
          await tester.pumpAndSettle();
          expect(find.byType(YaruBackButton), findsOneWidget);

          for (var request = 0; request < 2; request++) {
            app.notifyCommandLine([...args]);
            await tester.pumpAndSettle();

            expect(find.byType(ExplorePage), findsOneWidget);
            expect(find.byType(ManagePage), findsNothing);
            expect(find.byType(YaruBackButton), findsNothing);
            expect(find.byType(AlertDialog), findsNothing);

            await tester.tap(
              find.widgetWithText(YaruMasterTile, tester.l10n.managePageLabel),
            );
            await tester.pumpAndSettle();
          }
        });
      }

      testWidgets('other requests still navigate while running', (
        tester,
      ) async {
        final app = await pumpStoreApp(tester);

        app.notifyCommandLine(['appcenter://addons']);
        await tester.pumpAndSettle();

        expect(find.byType(AddonsPage), findsOneWidget);
      });
    });

    testWidgets('existing command-line options still navigate while running', (
      tester,
    ) async {
      final app = await pumpStoreApp(tester);

      app.notifyCommandLine(['--updates']);
      await tester.pumpAndSettle();

      expect(find.byType(ManagePage), findsOneWidget);
    });
  });

  group('font fallbacks', () {
    test('prefers the active CJK locale', () {
      for (final testCase in [
        (locale: const Locale('ja'), expected: 'Noto Sans CJK JP'),
        (locale: const Locale('ko'), expected: 'Noto Sans CJK KR'),
        (locale: const Locale('zh'), expected: 'Noto Sans CJK SC'),
        (locale: const Locale('zh', 'TW'), expected: 'Noto Sans CJK TC'),
        (locale: const Locale('zh', 'HK'), expected: 'Noto Sans CJK HK'),
        (
          locale: const Locale.fromSubtags(
            languageCode: 'zh',
            scriptCode: 'Hant',
          ),
          expected: 'Noto Sans CJK TC',
        ),
      ]) {
        final theme = yaruLight.customize(locale: testCase.locale);

        expect(
          theme.textTheme.bodyMedium!.fontFamilyFallback!.first,
          testCase.expected,
        );
      }
    });

    test('applies to Yaru component text styles', () {
      final theme = yaruLight.customize(locale: const Locale('ja'));
      final fallback = theme.textTheme.bodyMedium!.fontFamilyFallback;
      final inputTheme = theme.inputDecorationTheme;
      final dropdownInputTheme = theme.dropdownMenuTheme.inputDecorationTheme!;

      expect(
        _textStylesOf(theme.textTheme).map((style) => style.fontFamilyFallback),
        everyElement(fallback),
      );
      expect(
        _textStylesOf(
          theme.primaryTextTheme,
        ).map((style) => style.fontFamilyFallback),
        everyElement(fallback),
      );
      expect(theme.appBarTheme.titleTextStyle!.fontFamilyFallback, fallback);
      expect(theme.listTileTheme.titleTextStyle!.fontFamilyFallback, fallback);
      expect(
        theme.listTileTheme.subtitleTextStyle!.fontFamilyFallback,
        fallback,
      );
      expect(theme.chipTheme.labelStyle!.fontFamilyFallback, fallback);
      expect(
        theme.chipTheme.secondaryLabelStyle!.fontFamilyFallback,
        fallback,
      );
      expect(
        theme.menuButtonTheme.style!.textStyle!.resolve({})!.fontFamilyFallback,
        fallback,
      );
      expect(
        theme.snackBarTheme.contentTextStyle!.fontFamilyFallback,
        fallback,
      );
      expect(
        _textStylesOf(inputTheme).map((style) => style.fontFamilyFallback),
        everyElement(fallback),
      );
      expect(
        _textStylesOf(
          dropdownInputTheme,
        ).map((style) => style.fontFamilyFallback),
        everyElement(fallback),
      );
    });
  });

  group('Add-ons tab', () {
    testWidgets('shown when drivers are available', (tester) async {
      registerMockService<GtkApplicationNotifier>(
        createMockGtkApplicationNotifier(),
      );
      registerMockService<RatingsService>(registerMockRatingsService());
      registerMockSnapdService();
      registerMockDriversService();
      await tester.pumpApp(
        (_) => const ProviderScope(
          child: StoreApp(),
        ),
      );
      await tester.pump();

      expect(
        find.widgetWithText(YaruMasterTile, tester.l10n.addonsPageLabel),
        findsOneWidget,
      );
    });

    testWidgets('shown when drivers are unavailable', (tester) async {
      registerMockService<GtkApplicationNotifier>(
        createMockGtkApplicationNotifier(),
      );
      registerMockService<RatingsService>(registerMockRatingsService());
      registerMockSnapdService();
      registerMockDriversService(available: false);
      await tester.pumpApp(
        (_) => const ProviderScope(
          child: StoreApp(),
        ),
      );
      await tester.pump();

      expect(
        find.widgetWithText(YaruMasterTile, tester.l10n.addonsPageLabel),
        findsOneWidget,
      );
    });
  });

  group('updates badge', () {
    testWidgets('no updates available', (tester) async {
      registerMockService<GtkApplicationNotifier>(
        createMockGtkApplicationNotifier(),
      );
      registerMockService<RatingsService>(registerMockRatingsService());
      registerMockSnapdService();
      registerMockDriversService();
      await tester.pumpApp(
        (_) => const ProviderScope(
          child: StoreApp(),
        ),
      );
      await tester.pump();

      final manageTile = find.widgetWithText(
        YaruMasterTile,
        tester.l10n.managePageLabel,
      );
      final badge = find.descendant(
        of: manageTile,
        matching: find.byType(Badge),
      );
      expect(badge, findsNothing);
    });

    testWidgets('updates available', (tester) async {
      final snaps = [
        createSnap(name: 'firefox'),
        createSnap(name: 'thunderbird'),
      ];
      registerMockSnapdService(
        refreshableSnaps: snaps,
        installedSnaps: snaps,
      );
      registerMockService<GtkApplicationNotifier>(
        createMockGtkApplicationNotifier(),
      );
      registerMockService<RatingsService>(registerMockRatingsService());
      registerMockDriversService();
      await tester.pumpApp(
        (_) => const ProviderScope(
          child: StoreApp(),
        ),
      );
      await tester.pump();

      final manageTile = find.widgetWithText(
        YaruMasterTile,
        tester.l10n.managePageLabel,
      );
      final badge = find.descendant(
        of: manageTile,
        matching: find.byType(Badge),
      );
      expect(badge, findsOneWidget);
      expect((tester.widget<Badge>(badge).label! as Text).data, equals('2'));
    });

    for (final (kind, count) in [
      (SystemKind.classic, '3'),
      (SystemKind.core, '2'),
    ]) {
      testWidgets('counts snap and deb updates on ${kind.name}', (
        tester,
      ) async {
        registerMockSystemKind(kind);
        final snaps = [
          createSnap(name: 'firefox'),
          createSnap(name: 'thunderbird'),
        ];
        registerMockSnapdService(
          refreshableSnaps: snaps,
          installedSnaps: snaps,
        );
        createMockAppstreamService(
          components: [defaultDebWithUpdate.component!],
        );
        createMockPackageKitService(
          installedPackages: [defaultDebWithUpdate.packageInfo],
          availableUpdates: [
            PackageKitPackageEvent(
              info: PackageKitInfo.available,
              packageId: defaultDebWithUpdate.updatePackageId!,
              summary: 'update',
            ),
          ],
        );
        registerMockService<GtkApplicationNotifier>(
          createMockGtkApplicationNotifier(),
        );
        registerMockService<RatingsService>(registerMockRatingsService());
        registerMockDriversService();
        await tester.pumpApp(
          (_) => const ProviderScope(
            child: StoreApp(),
          ),
        );
        await tester.pump();

        final badge = find.descendant(
          of: find.widgetWithText(
            YaruMasterTile,
            tester.l10n.managePageLabel,
          ),
          matching: find.byType(Badge),
        );
        expect((tester.widget<Badge>(badge).label! as Text).data, count);
      });
    }
  });

  group('error handling', () {
    testWidgets(
      'errorStreamProvider receives exception when thrown',
      (tester) async {
        registerMockService<GtkApplicationNotifier>(
          createMockGtkApplicationNotifier(),
        );
        final snapdService = registerMockSnapdService();
        registerService<ErrorStreamController>(ErrorStreamController.new);

        final exception = SnapdException(
          kind: 'error kind',
          message: 'error message',
        );
        when(snapdService.getSnap(any)).thenThrow(exception);
        registerMockDriversService();

        final container = createContainer();
        // Subscribe before pumping: expectLater can't start while pumpWidget
        // is running.
        final emitsException = expectLater(
          container.read(errorStreamProvider.future).asStream(),
          emits(exception),
        );
        unawaited(
          runZonedGuarded(
            () async {
              await tester.pumpApp(
                (_) => UncontrolledProviderScope(
                  container: container,
                  child: const StoreApp(),
                ),
              );
              await container.read(snapModelProvider('snapName').future);
            },
            (error, stackTrace) {
              if (error is Exception) {
                getService<ErrorStreamController>().add(error);
              }
            },
          ),
        );

        await emitsException;
      },
    );

    group('showing error from error stream', () {
      for (final testCase in [
        (
          name: 'generic snapd exception',
          error: SnapdException(message: 'error message', kind: 'error kind'),
          expectDialog: true,
        ),
        (
          name: 'auth-cancelled error',
          error: SnapdException(message: 'cancelled', kind: 'auth-cancelled'),
          expectDialog: false,
        ),
        (
          name: 'PackageKit transaction error',
          error: PackageKitTransactionError('Transaction 1 was destroyed'),
          expectDialog: true,
        ),
        (
          name: 'PackageKit transaction cancelled',
          error: PackageKitTransactionCancelled('Transaction 1 was cancelled'),
          expectDialog: false,
        ),
        (
          /* The stream is typed Object; unknown values must be ignored
             rather than crash the listener. */
          name: 'unknown error object',
          error: 'not an exception',
          expectDialog: false,
        ),
      ]) {
        testWidgets(testCase.name, (tester) async {
          registerMockSnapdService();
          registerMockService<GtkApplicationNotifier>(
            createMockGtkApplicationNotifier(),
          );
          registerMockDriversService();
          await tester.pumpApp(
            (_) => ProviderScope(
              overrides: [
                errorStreamProvider.overrideWith(
                  (ref) => Stream.value(testCase.error),
                ),
              ],
              child: const StoreApp(),
            ),
          );
          await tester.pump();

          expect(
            find.descendant(
              of: find.byType(AlertDialog),
              matching: find.text(
                ErrorMessage.fromObject(testCase.error).body(tester.l10n),
              ),
            ),
            testCase.expectDialog ? findsOneWidget : findsNothing,
          );
        });
      }

      testWidgets('PackageKit service error shows its code and details', (
        tester,
      ) async {
        const error = PackageKitServiceError(
          code: PackageKitError.packageNotFound,
          details: 'not available as an update candidate',
        );
        registerMockSnapdService();
        registerMockService<GtkApplicationNotifier>(
          createMockGtkApplicationNotifier(),
        );
        registerMockDriversService();
        await tester.pumpApp(
          (_) => ProviderScope(
            overrides: [
              errorStreamProvider.overrideWith(
                (ref) => Stream.value(error),
              ),
            ],
            child: const StoreApp(),
          ),
        );
        await tester.pump();

        final dialog = find.byType(AlertDialog);
        expect(
          find.descendant(
            of: dialog,
            matching: find.text('PackageKit error: ${error.code}'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(of: dialog, matching: find.text(error.details)),
          findsOneWidget,
        );
      });
    });
  });

  group('shortcuts', () {
    testWidgets('search field requests focus when Control+F is pressed', (
      tester,
    ) async {
      registerMockService<GtkApplicationNotifier>(
        createMockGtkApplicationNotifier(),
      );
      registerMockService<RatingsService>(registerMockRatingsService());
      registerMockSnapdService();
      registerMockDriversService();
      await tester.pumpApp(
        (_) => const ProviderScope(
          child: StoreApp(),
        ),
      );
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.keyF);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.keyF);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);

      await tester.pump(const Duration(milliseconds: 100));

      final textFieldFinder = find.byType(SearchField);

      expect(textFieldFinder, findsOneWidget);

      final textField = tester.widget<SearchField>(textFieldFinder);
      final focusNode = textField.searchFocus;

      expect(focusNode.hasFocus, isTrue);
    });

    testWidgets('Control+F focuses the search field of a detail page', (
      tester,
    ) async {
      registerMockService<GtkApplicationNotifier>(
        createMockGtkApplicationNotifier(),
      );
      registerMockService<RatingsService>(registerMockRatingsService());
      registerMockSnapdService();
      registerMockDriversService();
      await tester.pumpWidget(const ProviderScope(child: StoreApp()));
      final pagesNavigator = tester.state<NavigatorState>(
        find.descendant(
          of: find.byType(YaruMasterDetailPage),
          matching: find.byType(Navigator),
        ),
      );
      unawaited(pagesNavigator.pushNamed(StoreRoutes.manage));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.keyF);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.keyF);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump(const Duration(milliseconds: 100));

      final focusedContext = FocusManager.instance.primaryFocus!.context!;
      expect(
        focusedContext.findAncestorWidgetOfExactType<SearchField>(),
        isNotNull,
      );
      expect(ModalRoute.isCurrentOf(focusedContext), isTrue);
    });

    testWidgets('requests app exit when Control+Q is pressed', (tester) async {
      registerMockService<GtkApplicationNotifier>(
        createMockGtkApplicationNotifier(),
      );
      registerMockService<RatingsService>(registerMockRatingsService());
      registerMockSnapdService();
      registerMockDriversService();

      await tester.pumpWidget(
        const ProviderScope(
          child: StoreApp(),
        ),
      );

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.keyQ);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.keyQ);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);

      await tester.pump();
      expect(
        binding.requestedExitType,
        AppExitType.cancelable,
      );

      expect(
        binding.requestedExitCode,
        0,
      );
    });

    testWidgets('Alt+Left goes back from a pushed page', (tester) async {
      registerMockService<GtkApplicationNotifier>(
        createMockGtkApplicationNotifier(),
      );
      registerMockService<RatingsService>(registerMockRatingsService());
      registerMockSnapdService();
      registerMockDriversService();

      await tester.pumpWidget(const ProviderScope(child: StoreApp()));
      final pagesNavigator = tester.state<NavigatorState>(
        find.descendant(
          of: find.byType(YaruMasterDetailPage),
          matching: find.byType(Navigator),
        ),
      );
      unawaited(pagesNavigator.pushNamed(StoreRoutes.manage));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(pagesNavigator.canPop(), isTrue);

      await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowLeft);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowLeft);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      expect(pagesNavigator.canPop(), isFalse);
    });

    testWidgets('Alt+Left does nothing on the home page', (tester) async {
      registerMockService<GtkApplicationNotifier>(
        createMockGtkApplicationNotifier(),
      );
      registerMockService<RatingsService>(registerMockRatingsService());
      registerMockSnapdService();
      registerMockDriversService();

      await tester.pumpWidget(const ProviderScope(child: StoreApp()));
      final pagesNavigator = tester.state<NavigatorState>(
        find.descendant(
          of: find.byType(YaruMasterDetailPage),
          matching: find.byType(Navigator),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(pagesNavigator.canPop(), isFalse);
      final homeContext = tester.element(find.byType(ExplorePage));

      await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowLeft);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowLeft);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
      await tester.pump();

      expect(ModalRoute.isCurrentOf(homeContext), isTrue);
      expect(pagesNavigator.canPop(), isFalse);
    });
  });

  group('mouse back button', () {
    Future<NavigatorState> pumpStoreApp(WidgetTester tester) async {
      registerMockService<GtkApplicationNotifier>(
        createMockGtkApplicationNotifier(),
      );
      registerMockService<RatingsService>(registerMockRatingsService());
      registerMockSnapdService();
      registerMockDriversService();

      // No outer MaterialApp, so showDialog targets the app's root navigator.
      await tester.pumpWidget(const ProviderScope(child: StoreApp()));
      return tester.state<NavigatorState>(
        find.descendant(
          of: find.byType(YaruMasterDetailPage),
          matching: find.byType(Navigator),
        ),
      );
    }

    Future<void> pumpWithTestPage(WidgetTester tester) async {
      final pagesNavigator = await pumpStoreApp(tester);
      unawaited(
        pagesNavigator.push(
          MaterialPageRoute<void>(
            settings: const RouteSettings(name: '/test'),
            builder: (_) => const Text('test page'),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
    }

    Future<void> click(
      WidgetTester tester,
      Finder target, {
      required int buttons,
    }) async {
      final gesture = await tester.createGesture(
        kind: PointerDeviceKind.mouse,
        buttons: buttons,
      );
      await gesture.down(tester.getCenter(target));
      await gesture.up();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
    }

    testWidgets('pops the current page', (tester) async {
      await pumpWithTestPage(tester);
      expect(find.text('test page'), findsOneWidget);

      await click(tester, find.text('test page'), buttons: kBackMouseButton);

      expect(find.text('test page'), findsNothing);
    });

    testWidgets('ignores other mouse buttons', (tester) async {
      await pumpWithTestPage(tester);

      await click(tester, find.text('test page'), buttons: kPrimaryButton);

      expect(find.text('test page'), findsOneWidget);
    });

    testWidgets('is ignored while a dialog is open', (tester) async {
      await pumpWithTestPage(tester);
      unawaited(
        showDialog<void>(
          context: tester.element(find.text('test page')),
          builder: (_) => const AlertDialog(content: Text('dialog')),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      await click(tester, find.text('dialog'), buttons: kBackMouseButton);

      expect(find.text('dialog'), findsOneWidget);
      expect(find.text('test page'), findsOneWidget);
    });
  });
}

class TestAppBinding extends AutomatedTestWidgetsFlutterBinding {
  AppExitType? requestedExitType;
  int? requestedExitCode;

  @override
  Future<AppExitResponse> exitApplication(
    AppExitType exitType, [
    int exitCode = 0,
  ]) async {
    requestedExitType = exitType;
    requestedExitCode = exitCode;

    return AppExitResponse.cancel;
  }
}

Iterable<TextStyle> _textStylesOf(Object theme) => switch (theme) {
  TextTheme() => [
    theme.displayLarge!,
    theme.displayMedium!,
    theme.displaySmall!,
    theme.headlineLarge!,
    theme.headlineMedium!,
    theme.headlineSmall!,
    theme.titleLarge!,
    theme.titleMedium!,
    theme.titleSmall!,
    theme.bodyLarge!,
    theme.bodyMedium!,
    theme.bodySmall!,
    theme.labelLarge!,
    theme.labelMedium!,
    theme.labelSmall!,
  ],
  InputDecorationThemeData() => [
    theme.errorStyle!,
    theme.helperStyle!,
    theme.hintStyle!,
    theme.labelStyle!,
    theme.prefixStyle!,
    theme.suffixStyle!,
  ],
  _ => throw ArgumentError.value(theme),
};
