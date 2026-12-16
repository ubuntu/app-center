import 'package:app_center/apps/app_details_entry.dart';
import 'package:app_center/apps/app_details_model.dart';
import 'package:app_center/apps/app_details_state.dart';
import 'package:app_center/apps/package_details_backend.dart';
import 'package:app_center/apps/package_format_dialog.dart';
import 'package:app_center/l10n.dart';
import 'package:app_center/mapping/package_source_descriptor.dart';
import 'package:app_center/system_kind/system_kind.dart';
import 'package:app_center/widgets/active_change_content.dart';
import 'package:app_center/widgets/channel_dropdown.dart';
import 'package:app_center/widgets/hyperlink_text.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ubuntu_service/ubuntu_service.dart';
import 'package:yaru/yaru.dart';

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
    bool hasDeb = true,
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
          ).overrideWith((ref) async => createResolvedIdentity(deb: hasDeb)),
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
          home: Scaffold(body: PackageFormatDialog(entry: _entry)),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('lists every format without a warning when none installed', (
    tester,
  ) async {
    await pumpDialog(
      tester,
      snap: createSourceSnapshot(testSnapKey),
      deb: createSourceSnapshot(testDebKey),
    );
    final l10n = tester.l10n;

    expect(find.text(l10n.appDetailsChoosePackageFormatTitle), findsOneWidget);
    expect(find.text(l10n.managePagePackageTypeSnap), findsOneWidget);
    expect(find.text(l10n.managePagePackageTypeDeb), findsOneWidget);
    expect(find.text('latest/stable'), findsOneWidget);
    expect(find.byTooltip('2.0'), findsOneWidget);
    expect(find.byTooltip('Snap Publisher'), findsOneWidget);
    expect(find.byTooltip('Deb Publisher'), findsOneWidget);
    expect(find.byTooltip('1.0-1'), findsOneWidget);
    expect(find.text(l10n.snapActionInstallLabel), findsNWidgets(2));
    expect(find.byType(YaruInfoBox), findsNothing);
    expect(find.text(l10n.appDetailsPackageFormatsLearnMore), findsOneWidget);
  });

  testWidgets('shows package details with links on request', (tester) async {
    await pumpDialog(
      tester,
      snap: createSourceSnapshot(
        testSnapKey,
        installState: InstallState.installed,
      ),
      deb: createSourceSnapshot(testDebKey),
    );
    final l10n = tester.l10n;
    Finder details(String sourceId) => find.descendant(
      of: find.byKey(ValueKey(sourceId)),
      matching: find.byType(AnimatedCrossFade),
    );

    expect(
      tester.widget<AnimatedCrossFade>(details('snap:testsnap')).crossFadeState,
      CrossFadeState.showSecond,
    );

    await tester.tap(find.text(l10n.managePagePackageTypeSnap));
    await tester.pumpAndSettle();

    expect(
      tester.widget<AnimatedCrossFade>(details('snap:testsnap')).crossFadeState,
      CrossFadeState.showFirst,
    );
    // Turned a quarter more than YaruExpandable's own turn, pointing up.
    expect(
      tester
          .widget<AnimatedRotation>(
            find
                .ancestor(
                  of: find
                      .descendant(
                        of: find.byKey(const ValueKey('snap:testsnap')),
                        matching: find.byIcon(YaruIcons.pan_down),
                      )
                      .last,
                  matching: find.byType(AnimatedRotation),
                )
                .first,
          )
          .turns,
      .25,
    );
    expect(
      find.descendant(
        of: find.byType(SelectionArea),
        matching: find.text('testsnap'),
      ),
      findsOneWidget,
    );
    final links = tester
        .widgetList<HyperlinkText>(find.byType(HyperlinkText))
        .map((link) => link.link);
    expect(links, contains('https://snapcraft.io/testsnap'));
    expect(
      links,
      contains(
        'https://packages.ubuntu.com/search?keywords=test-app&searchon=names&exact=1',
      ),
    );
    expect(find.text('testsnap'), findsOneWidget);
    expect(find.text(l10n.appDetailsInstalledSizeLabel), findsOneWidget);
    expect(find.text(l10n.appConfinementStrictTooltip), findsOneWidget);
    expect(find.text(l10n.appConfinementUnrestrictedTooltip), findsOneWidget);
  });

  testWidgets('explains the publisher badge', (tester) async {
    await pumpDialog(
      tester,
      snap: createSourceSnapshot(testSnapKey).copyWith(
        publisher: const FieldState.value(
          Publisher(
            name: 'Snap Publisher',
            validation: PublisherValidation.verified,
          ),
        ),
      ),
      deb: createSourceSnapshot(testDebKey),
    );

    expect(
      findMaterialTooltip(tester.l10n.appDetailsVerifiedPublisherTooltip),
      findsOneWidget,
    );
  });

  testWidgets('blocks installing another format while one is installed', (
    tester,
  ) async {
    await pumpDialog(
      tester,
      snap: createSourceSnapshot(
        testSnapKey,
        installState: InstallState.installed,
      ),
      deb: createSourceSnapshot(testDebKey),
    );
    final l10n = tester.l10n;

    expect(
      find.text(
        l10n.appDetailsInstalledAsFormat(l10n.managePagePackageTypeSnap),
      ),
      findsOneWidget,
    );
    expect(
      find.text(l10n.appDetailsUninstallToChangeFormat(1)),
      findsOneWidget,
    );
    expect(find.text(l10n.snapActionInstalledLabel), findsOneWidget);
    expect(find.text(l10n.snapActionRemoveLabel), findsOneWidget);

    final install = find.widgetWithText(
      OutlinedButton,
      l10n.snapActionInstallLabel,
    );
    expect(tester.widget<OutlinedButton>(install).onPressed, isNull);
  });

  testWidgets('keeps the warning and shows progress while uninstalling', (
    tester,
  ) async {
    await pumpDialog(
      tester,
      snap: createSourceSnapshot(
        testSnapKey,
        activeOperation: const ObservedOperation(
          kind: OperationKind.remove,
          progress: 0.4,
        ),
      ),
      deb: createSourceSnapshot(testDebKey),
    );
    final l10n = tester.l10n;

    expect(
      find.text(
        l10n.appDetailsInstalledAsFormat(l10n.managePagePackageTypeSnap),
      ),
      findsOneWidget,
    );
    expect(
      tester.widget<ActiveChangeStatus>(find.byType(ActiveChangeStatus)),
      isA<ActiveChangeStatus>()
          .having((s) => s.actionLabel, 'label', l10n.snapActionRemovingLabel)
          .having((s) => s.progress, 'progress', 0.4),
    );
  });

  testWidgets('does not warn when the only format is installed', (
    tester,
  ) async {
    await pumpDialog(
      tester,
      snap: createSourceSnapshot(
        testSnapKey,
        installState: InstallState.installed,
      ),
      deb: createSourceSnapshot(testDebKey),
      hasDeb: false,
    );

    expect(find.text(tester.l10n.snapActionRemoveLabel), findsOneWidget);
    expect(find.byType(YaruInfoBox), findsNothing);
  });

  testWidgets('warns when several formats are installed', (tester) async {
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
      find.text(
        l10n.appDetailsInstalledAsTwoFormats(
          l10n.managePagePackageTypeSnap,
          l10n.managePagePackageTypeDeb,
        ),
      ),
      findsOneWidget,
    );
    expect(
      find.text(l10n.appDetailsUninstallToChangeFormat(2)),
      findsOneWidget,
    );
    expect(find.text(l10n.snapActionRemoveLabel), findsNWidgets(2));
  });

  Future<void> selectChannel(
    WidgetTester tester,
    String from,
    String to,
  ) async {
    await tester.ensureVisible(find.text(from));
    await tester.tap(find.text(from));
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

    expect(find.text('4.0-beta'), findsNothing);
    await selectChannel(tester, 'latest/stable', 'latest/beta');
    expect(find.byTooltip('4.0-beta'), findsOneWidget);
    expect(find.text('2.0'), findsNothing);

    final install = find
        .widgetWithText(OutlinedButton, l10n.snapActionInstallLabel)
        .first;
    await tester.ensureVisible(install);
    await tester.tap(install);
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

    expect(find.text(l10n.snapActionRemoveLabel), findsOneWidget);
    await selectChannel(tester, 'latest/stable', 'latest/beta');
    expect(find.text(l10n.snapActionRemoveLabel), findsNothing);
    await selectChannel(tester, 'latest/beta', 'latest/stable');
    expect(find.text(l10n.snapActionRemoveLabel), findsOneWidget);
    await selectChannel(tester, 'latest/stable', 'latest/beta');

    final switchChannel = find.widgetWithText(
      OutlinedButton,
      l10n.snapActionSwitchChannelLabel,
    );
    await tester.ensureVisible(switchChannel);
    await tester.tap(switchChannel);
    await tester.pump();

    final (key, command) = backend.executed.single;
    expect(key, testSnapKey);
    expect(command.kind, OperationKind.switchChannel);
    expect(command.targetId, 'latest/beta');
  });

  group('classic confinement', () {
    // latest/stable is strict and latest/beta is classic; the first is default.
    Future<void> pumpSnapOnly(WidgetTester tester, List<String> channels) =>
        pumpDialog(
          tester,
          snap: createSourceSnapshot(testSnapKey, channels: channels),
          deb: createSourceSnapshot(testDebKey),
          hasDeb: false,
        );

    bool installEnabled(WidgetTester tester) =>
        tester
            .widget<OutlinedButton>(
              find.widgetWithText(
                OutlinedButton,
                tester.l10n.snapActionInstallLabel,
              ),
            )
            .onPressed !=
        null;

    Finder menuItem(String channel) => find.descendant(
      of: find.byType(MenuItemButton),
      matching: find.text(channel),
    );

    testWidgets('all-classic snap has no channel to pick on core', (
      tester,
    ) async {
      registerMockSystemKind(SystemKind.core);
      await pumpSnapOnly(tester, ['latest/beta']);

      expect(find.byType(ChannelDropdown), findsNothing);
      expect(installEnabled(tester), isFalse);
    });

    testWidgets('strict snap lists only strict channels on core', (
      tester,
    ) async {
      registerMockSystemKind(SystemKind.core);
      await pumpSnapOnly(tester, ['latest/stable', 'latest/beta']);

      expect(find.byType(ChannelDropdown), findsNothing);
      expect(find.text('latest/stable'), findsOneWidget);
      expect(installEnabled(tester), isTrue);
    });

    testWidgets('mixed snap installs from its strict channel on core', (
      tester,
    ) async {
      registerMockSystemKind(SystemKind.core);
      await pumpSnapOnly(tester, ['latest/beta', 'latest/stable']);
      expect(installEnabled(tester), isFalse);

      await tester.tap(find.byType(ChannelDropdown));
      await tester.pumpAndSettle();
      expect(menuItem('latest/beta'), findsNothing);
      await tester.tap(menuItem('latest/stable'));
      await tester.pumpAndSettle();
      expect(installEnabled(tester), isTrue);

      final install = find.widgetWithText(
        OutlinedButton,
        tester.l10n.snapActionInstallLabel,
      );
      await tester.ensureVisible(install);
      await tester.tap(install);
      await tester.pump();
      final (key, command) = backend.executed.single;
      expect(key, testSnapKey);
      expect(command.targetId, 'latest/stable');
    });

    testWidgets('mixed snap lists every channel on classic', (tester) async {
      registerMockSystemKind(SystemKind.classic);
      await pumpSnapOnly(tester, ['latest/beta', 'latest/stable']);
      expect(installEnabled(tester), isTrue);

      await tester.tap(find.byType(ChannelDropdown));
      await tester.pumpAndSettle();
      expect(menuItem('latest/beta'), findsOneWidget);
      expect(menuItem('latest/stable'), findsOneWidget);
    });
  });
}
