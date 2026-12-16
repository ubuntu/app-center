import 'package:app_center/apps/app_details_entry.dart';
import 'package:app_center/apps/app_details_model.dart';
import 'package:app_center/apps/app_details_state.dart';
import 'package:app_center/apps/package_details_backend.dart';
import 'package:app_center/apps/uninstall_format_dialog.dart';
import 'package:app_center/l10n.dart';
import 'package:app_center/mapping/package_source_descriptor.dart';
import 'package:app_center/system_kind/system_kind.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ubuntu_service/ubuntu_service.dart';

import 'test_utils.dart';

const _entry = AppDetailsEntry.snap('testsnap');

void main() {
  tearDown(resetAllServices);

  late FakePackageDetailsBackend backend;

  setUp(() {
    backend = FakePackageDetailsBackend();
    registerMockSystemKind(SystemKind.classic);
  });

  Future<void> pumpDialog(
    WidgetTester tester, {
    required PackageSourceSnapshot snap,
    required PackageSourceSnapshot deb,
  }) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          packageDetailsBackendsProvider.overrideWithValue({
            PackageFormat.snap: backend,
            PackageFormat.deb: backend,
          }),
          appDetailsIdentityProvider(
            _entry,
          ).overrideWith((ref) async => createResolvedIdentity()),
          appDetailsRatingsProvider(
            'testsnap',
          ).overrideWith((ref) => const AsyncData(null)),
          fakeSnapshotProvider(
            testSnapKey,
          ).overrideWith((ref) => AsyncData(snap)),
          fakeSnapshotProvider(
            testDebKey,
          ).overrideWith((ref) => AsyncData(deb)),
        ],
        child: const MaterialApp(
          localizationsDelegates: localizationsDelegates,
          home: Scaffold(body: UninstallFormatDialog(entry: _entry)),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('lists every installed format and Both', (tester) async {
    await pumpDialog(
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
    final l10n = tester.l10n;

    // The title only says "Uninstall"; the dialog button repeats the label.
    expect(find.text(l10n.snapActionRemoveLabel), findsNWidgets(2));
    expect(
      find.text(
        l10n.appDetailsUninstallChooseMessage('Snap App'),
      ),
      findsOneWidget,
    );
    expect(find.text(l10n.managePagePackageTypeSnap), findsOneWidget);
    expect(find.text(l10n.managePagePackageTypeDeb), findsOneWidget);
    expect(find.text(l10n.appDetailsUninstallBothLabel), findsOneWidget);
    expect(
      find.text(l10n.appDetailsUninstallBothDescription('Snap App')),
      findsOneWidget,
    );
    expect(find.text(l10n.appDetailsUninstallDataNote), findsOneWidget);
    expect(find.byType(RadioListTile<Set<PackageFormat>>), findsNWidgets(3));
  });

  testWidgets('shows version and size of each installed format', (
    tester,
  ) async {
    await pumpDialog(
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
    final l10n = tester.l10n;

    expect(
      find.text(l10n.appDetailsUninstallVersionAndSize('2.0', '100 B')),
      findsOneWidget,
    );
    expect(
      find.text(l10n.appDetailsUninstallVersionLabel('1.0-1')),
      findsOneWidget,
    );
  });

  testWidgets('cancels without uninstalling', (tester) async {
    await pumpDialog(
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

    await tester.tap(find.text(tester.l10n.snapActionCancelLabel));
    await tester.pumpAndSettle();

    expect(find.byType(UninstallFormatDialog), findsNothing);
    expect(backend.executed, isEmpty);
  });

  testWidgets('returns the chosen format', (tester) async {
    late Future<Set<PackageFormat>?> result;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          packageDetailsBackendsProvider.overrideWithValue({
            PackageFormat.snap: backend,
            PackageFormat.deb: backend,
          }),
          appDetailsIdentityProvider(
            _entry,
          ).overrideWith((ref) async => createResolvedIdentity()),
          appDetailsRatingsProvider(
            'testsnap',
          ).overrideWith((ref) => const AsyncData(null)),
          fakeSnapshotProvider(
            testSnapKey,
          ).overrideWith(
            (ref) => AsyncData(
              createSourceSnapshot(
                testSnapKey,
                installState: InstallState.installed,
              ),
            ),
          ),
          fakeSnapshotProvider(
            testDebKey,
          ).overrideWith(
            (ref) => AsyncData(
              createSourceSnapshot(
                testDebKey,
                installState: InstallState.installed,
              ),
            ),
          ),
        ],
        child: MaterialApp(
          localizationsDelegates: localizationsDelegates,
          home: Builder(
            builder: (context) => Scaffold(
              body: OutlinedButton(
                onPressed: () =>
                    result = showUninstallFormatDialog(context, _entry),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    // Both is preselected; pick Deb instead.
    await tester.tap(find.text(tester.l10n.managePagePackageTypeDeb));
    await tester.pump();
    await tester.tap(find.text(tester.l10n.snapActionRemoveLabel).last);
    await tester.pumpAndSettle();

    expect(find.byType(UninstallFormatDialog), findsNothing);
    final choice = await result;
    expect(choice, {PackageFormat.deb});
  });

  testWidgets('preselects Both and returns it', (tester) async {
    late Future<Set<PackageFormat>?> result;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          packageDetailsBackendsProvider.overrideWithValue({
            PackageFormat.snap: backend,
            PackageFormat.deb: backend,
          }),
          appDetailsIdentityProvider(
            _entry,
          ).overrideWith((ref) async => createResolvedIdentity()),
          appDetailsRatingsProvider(
            'testsnap',
          ).overrideWith((ref) => const AsyncData(null)),
          fakeSnapshotProvider(
            testSnapKey,
          ).overrideWith(
            (ref) => AsyncData(
              createSourceSnapshot(
                testSnapKey,
                installState: InstallState.installed,
              ),
            ),
          ),
          fakeSnapshotProvider(
            testDebKey,
          ).overrideWith(
            (ref) => AsyncData(
              createSourceSnapshot(
                testDebKey,
                installState: InstallState.installed,
              ),
            ),
          ),
        ],
        child: MaterialApp(
          localizationsDelegates: localizationsDelegates,
          home: Builder(
            builder: (context) => Scaffold(
              body: OutlinedButton(
                onPressed: () =>
                    result = showUninstallFormatDialog(context, _entry),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    // Both is the default choice, so removing directly removes everything.
    expect(
      tester
          .widget<RadioGroup<Set<PackageFormat>>>(
            find.byType(RadioGroup<Set<PackageFormat>>),
          )
          .groupValue,
      {PackageFormat.snap, PackageFormat.deb},
    );

    await tester.tap(find.text(tester.l10n.snapActionRemoveLabel).last);
    await tester.pumpAndSettle();

    final choice = await result;
    expect(choice, {PackageFormat.snap, PackageFormat.deb});
  });
}
