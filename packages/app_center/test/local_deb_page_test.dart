import 'dart:async';

import 'package:app_center/deb/deb.dart';
import 'package:app_center/l10n.dart';
import 'package:app_center/packagekit/packagekit.dart';
import 'package:app_center/widgets/dialogs.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mockito/mockito.dart';
import 'package:packagekit/packagekit.dart';
import 'package:ubuntu_service/ubuntu_service.dart';
import 'package:yaru/yaru.dart';
import 'package:yaru_test/yaru_test.dart';

import 'test_utils.dart';

void main() {
  final mockPackage = PackageKitPackageDetails(
    packageId: const PackageKitPackageId(name: 'testdeb', version: '1.0'),
    summary: 'summary',
    description: 'description',
    license: 'license',
    size: 42,
    url: 'url',
  );

  tearDown(() async {
    await resetAllServices();
  });

  testWidgets('package details', (tester) async {
    final packageKit = createMockPackageKitService(packageDetails: mockPackage);
    registerMockService<PackageKitService>(packageKit);

    await tester.pumpApp(
      (_) => const ProviderScope(
        child: LocalDebPage(path: '/path/to/package.deb'),
      ),
    );
    await tester.pump();

    expect(find.text('testdeb'), findsOneWidget);
    expect(find.text('summary'), findsOneWidget);
    expect(find.text('description'), findsOneWidget);
    expect(find.text('license'), findsOneWidget);
    expect(find.text(tester.context.formatByteSize(42)), findsOneWidget);
    expect(find.text(tester.l10n.appUrlTypeHomepage), findsOneWidget);
    expect(find.button(tester.l10n.snapActionInstallLabel), findsOneWidget);
  });

  testWidgets('installed package', (tester) async {
    final packageKit = createMockPackageKitService(
      packageDetails: mockPackage,
      packageInfo: const PackageKitPackageInfo(
        info: PackageKitInfo.installed,
        packageId: PackageKitPackageId(name: 'testdeb', version: '1.0'),
        summary: 'summary',
      ),
    );
    registerMockService<PackageKitService>(packageKit);

    await tester.pumpApp(
      (_) => const ProviderScope(
        child: LocalDebPage(path: '/path/to/package.deb'),
      ),
    );
    await tester.pump();

    expect(find.button(tester.l10n.snapActionInstalledLabel), isDisabled);
    expect(
      find.text(tester.l10n.localDebInstalledVersion('1.0')),
      findsOneWidget,
    );
    verify(
      packageKit.resolve(['testdeb'], installedOnly: true),
    ).called(1);
  });

  for (final installedVersion in ['0.9', '1.1']) {
    testWidgets('install local 1.0 over installed $installedVersion', (
      tester,
    ) async {
      final packageKit = createMockPackageKitService(
        packageDetails: mockPackage,
        packageInfo: PackageKitPackageInfo(
          info: PackageKitInfo.installed,
          packageId: PackageKitPackageId(
            name: 'testdeb',
            version: installedVersion,
          ),
          summary: 'summary',
        ),
      );

      await tester.pumpApp(
        (_) => const ProviderScope(
          child: LocalDebPage(path: '/path/to/package.deb'),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.button(tester.l10n.snapActionInstalledLabel), findsNothing);
      expect(find.button(tester.l10n.snapActionInstallLabel), isEnabled);
      expect(
        find.text(tester.l10n.localDebInstalledVersion(installedVersion)),
        findsOneWidget,
      );

      await tester.tapButton(tester.l10n.snapActionInstallLabel);
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.button(tester.l10n.snapActionInstallLabel),
        ),
      );
      await tester.pumpAndSettle();

      verify(packageKit.installLocal('/path/to/package.deb')).called(1);
    });
  }

  testWidgets('does not present an available version as installed', (
    tester,
  ) async {
    createMockPackageKitService(
      packageDetails: mockPackage,
      packageInfo: const PackageKitPackageInfo(
        info: PackageKitInfo.available,
        packageId: PackageKitPackageId(name: 'testdeb', version: '1.1'),
        summary: 'summary',
      ),
    );
    await tester.pumpApp(
      (_) => const ProviderScope(
        child: LocalDebPage(path: '/path/to/package.deb'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.button(tester.l10n.snapActionInstallLabel), isEnabled);
    expect(
      find.text(tester.l10n.localDebInstalledVersion('1.1')),
      findsNothing,
    );
  });

  testWidgets('install dialog text is selectable', (tester) async {
    final packageKit = createMockPackageKitService(packageDetails: mockPackage);
    registerMockService<PackageKitService>(packageKit);

    await tester.pumpApp(
      (_) => const ProviderScope(
        child: LocalDebPage(path: '/path/to/package.deb'),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tapButton(tester.l10n.snapActionInstallLabel);
    await tester.pumpAndSettle();

    final area = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byType(DialogSelectionArea),
    );
    expect(
      find.descendant(
        of: area,
        matching: find.text(tester.l10n.localDebDialogMessage),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: area,
        matching: find.text(tester.l10n.localDebDialogConfirmation),
      ),
      findsOneWidget,
    );
  });

  testWidgets('install', (tester) async {
    final transactionCompleter = Completer();
    final packageKit = createMockPackageKitService(
      packageDetails: mockPackage,
      waitTransaction: transactionCompleter.future,
    );
    registerMockService<PackageKitService>(packageKit);

    await tester.pumpApp(
      (_) => const ProviderScope(
        child: LocalDebPage(path: '/path/to/package.deb'),
      ),
    );
    await tester.pump();

    await tester.tapButton(tester.l10n.snapActionInstallLabel);
    await tester.pump();

    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.button(tester.l10n.snapActionInstallLabel),
      ),
    );
    await tester.pump();

    verify(packageKit.installLocal('/path/to/package.deb')).called(1);
    expect(find.byType(YaruCircularProgressIndicator), findsOneWidget);

    transactionCompleter.complete();
    await tester.pumpAndSettle();
    expect(find.byType(YaruCircularProgressIndicator), findsNothing);
  });

  testWidgets('warning link shows a pointer cursor on hover', (tester) async {
    final packageKit = createMockPackageKitService(packageDetails: mockPackage);
    registerMockService<PackageKitService>(packageKit);

    await tester.pumpApp(
      (_) => const ProviderScope(
        child: LocalDebPage(path: '/path/to/package.deb'),
      ),
    );
    await tester.pump();

    final gesture = await tester.createGesture(
      kind: PointerDeviceKind.mouse,
      pointer: 1,
    );
    await gesture.addPointer(location: Offset.zero);
    addTearDown(gesture.removePointer);
    await gesture.moveTo(
      tester.getCenter(find.text(tester.l10n.localDebLearnMore)),
    );
    await tester.pump();

    expect(
      RendererBinding.instance.mouseTracker.debugDeviceActiveCursor(1),
      SystemMouseCursors.click,
    );
  });
}
