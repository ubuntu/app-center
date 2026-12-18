import 'package:app_center/apps/app_details_entry.dart';
import 'package:app_center/apps/app_details_model.dart';
import 'package:app_center/apps/app_details_state.dart';
import 'package:app_center/apps/channel_switch_dialog.dart';
import 'package:app_center/apps/package_details_backend.dart';
import 'package:app_center/l10n.dart';
import 'package:app_center/mapping/package_source_descriptor.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ubuntu_service/ubuntu_service.dart';
import 'package:ubuntu_widgets/ubuntu_widgets.dart';

import 'test_utils.dart';

const _entry = AppDetailsEntry.snap('testsnap');

void main() {
  tearDown(resetAllServices);

  late FakePackageDetailsBackend backend;

  setUp(() => backend = FakePackageDetailsBackend());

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
          ).overrideWith((ref) async => createResolvedIdentity(deb: true)),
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
          home: Scaffold(body: SnapChannelSwitchDialog(entry: _entry)),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> selectChannel(
    WidgetTester tester,
    String from,
    String to,
  ) async {
    await tester.ensureVisible(find.text(from).first);
    await tester.tap(find.text(from).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text(to).last);
    await tester.pumpAndSettle();
  }

  testWidgets('installs the snap from the picked channel', (tester) async {
    await pumpDialog(
      tester,
      snap: createSourceSnapshot(testSnapKey),
      deb: createSourceSnapshot(testDebKey),
    );
    final l10n = tester.l10n;

    await selectChannel(tester, 'latest/stable', 'latest/beta');
    await tester.ensureVisible(find.text(l10n.snapActionInstallLabel));
    await tester.tap(find.text(l10n.snapActionInstallLabel));
    await tester.pump();

    final (key, command) = backend.executed.single;
    expect(key, testSnapKey);
    expect(command.kind, OperationKind.install);
    expect(command.targetId, 'latest/beta');
  });

  testWidgets('switches the channel of an installed snap', (tester) async {
    await pumpDialog(
      tester,
      snap: createSourceSnapshot(
        testSnapKey,
        installState: InstallState.installed,
      ),
      deb: createSourceSnapshot(testDebKey),
    );
    final l10n = tester.l10n;

    await selectChannel(tester, 'latest/stable', 'latest/beta');
    await tester.ensureVisible(find.text(l10n.snapActionSwitchChannelLabel));
    await tester.tap(find.text(l10n.snapActionSwitchChannelLabel));
    await tester.pump();

    final (key, command) = backend.executed.single;
    expect(key, testSnapKey);
    expect(command.kind, OperationKind.switchChannel);
    expect(command.targetId, 'latest/beta');
  });

  testWidgets('keeps the installed channel disabled', (tester) async {
    await pumpDialog(
      tester,
      snap: createSourceSnapshot(
        testSnapKey,
        installState: InstallState.installed,
      ),
      deb: createSourceSnapshot(testDebKey),
    );
    final l10n = tester.l10n;

    final button = find.ancestor(
      of: find.text(l10n.snapActionSwitchChannelLabel),
      matching: find.byWidgetPredicate((widget) => widget is PushButton),
    );
    expect(tester.widget<PushButton>(button.first).onPressed, isNull);
  });
}
