import 'package:app_center/apps/apps.dart';
import 'package:app_center/l10n.dart';
import 'package:app_center/ratings/ratings.dart';
import 'package:app_center/snapd/snapd.dart';
import 'package:app_center/system_kind/system_kind.dart';
import 'package:app_center/widgets/widgets.dart';
import 'package:app_center_ratings_client/app_center_ratings_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mockito/mockito.dart';
import 'package:snapd/snapd.dart';
import 'package:ubuntu_service/ubuntu_service.dart';
import 'package:ubuntu_test/ubuntu_test.dart';
import 'package:ubuntu_widgets/ubuntu_widgets.dart';
import 'package:yaru/yaru.dart';

import 'test_utils.dart';
import 'test_utils.mocks.dart';

const snapId = 'r4LxMVp7zWramXsJQAKdamxy6TAWlaDD';
const snapName = 'signal-desktop';
const snapRating = Rating(
  snapId: snapId,
  totalVotes: 123,
  ratingsBand: RatingsBand.good,
  snapName: snapName,
);

final localSnap = createSnap(
  name: 'testsnap',
  title: 'Testsnap',
  publisher: const SnapPublisher(id: '', displayName: 'testPublisher'),
  version: '2.0.0',
  revision: 42,
  website: 'https://example.com',
  confinement: SnapConfinement.classic,
  license: 'MIT',
  description: 'this is the **description**',
  trackingChannel: 'latest/edge',
  channel: 'latest/edge',
  installDate: DateTime(1970),
  id: 'r4LxMVp7zWramXsJQAKdamxy6TAWlaDD',
);

final storeSnap = createSnap(
  name: 'testsnap',
  title: 'Testsnap',
  publisher: const SnapPublisher(id: '', displayName: 'testPublisher'),
  version: '1.0.0',
  revision: 42,
  website: 'https://example.com',
  confinement: SnapConfinement.strict,
  license: 'MIT',
  description: 'this is the **description**',
  downloadSize: 1337,
  channels: {
    'latest/stable': SnapChannel(
      confinement: SnapConfinement.strict,
      size: 1337,
      releasedAt: DateTime(1970),
      version: '1.0.0',
    ),
    'latest/edge': SnapChannel(
      confinement: SnapConfinement.classic,
      size: 31337,
      releasedAt: DateTime(1970, 1, 2),
      version: '2.0.0',
    ),
  },
  media: const [
    SnapMedia(type: 'screenshot', url: 'http://example.com/example.jpg'),
  ],
);

void expectSnapInfos(
  WidgetTester tester,
  Snap snap, [
  String? channel = 'latest/stable',
]) {
  expect(find.text(snap.title!), findsOneWidget);
  expect(find.text(snap.publisher!.displayName), findsOneWidget);
  expect(find.markdownBody(snap.description), findsOneWidget);
  expect(find.text(snap.license!), findsOneWidget);

  expect(find.text(tester.l10n.snapPageConfinementLabel), findsOneWidget);
  expect(find.text(tester.l10n.snapPageLicenseLabel), findsOneWidget);
  expect(find.text(tester.l10n.snapPageVersionLabel), findsOneWidget);
  expect(find.text(tester.l10n.snapPagePublishedLabel), findsOneWidget);

  final snapChannel = snap.channels[channel];
  if (snapChannel != null) {
    expect(
      find.text(
        AppConfinement.fromSnap(snapChannel.confinement).localize(tester.l10n),
      ),
      findsOneWidget,
    );
    expect(find.text(tester.l10n.snapPageDownloadSizeLabel), findsOneWidget);
    expect(
      find.text(tester.context.formatByteSize(snapChannel.size)),
      findsOneWidget,
    );
    expect(
      find.text(DateFormat.yMMMd().format(snapChannel.releasedAt)),
      findsOneWidget,
    );
  }
}

// TODO agree with design team on what snap metadata should be shown depending on:
// - whether a snap is installed locally
// - whether a snap is available in the store
// - which channel is currently selected
// - any combination of the above
void main() {
  setUp(() {
    registerMockRatingsService(rating: snapRating);
    registerMockSystemKind(SystemKind.classic);
  });
  tearDown(resetAllServices);

  testWidgets('local + store', (tester) async {
    final service = registerMockSnapdService(
      localSnap: localSnap,
      storeSnap: storeSnap,
    );
    final ratingsService = getService<RatingsService>() as MockRatingsService;

    final snapLauncher = createMockSnapLauncher(isLaunchable: true);

    final container = createContainer(
      overrides: [
        launchProvider.overrideWith((ref, arg) => snapLauncher),
      ],
    );
    await tester.pumpApp(
      (_) => UncontrolledProviderScope(
        container: container,
        child: const SnapPage(snapName: 'testsnap'),
      ),
    );
    await container.read(snapModelProvider('testsnap').future);
    await container.read(ratingsModelProvider('testsnap').future);
    await tester.pumpAndSettle();
    expectSnapInfos(tester, storeSnap, 'latest/edge');
    expect(find.byType(ScreenshotGallery), findsOneWidget);
    expect(find.text(tester.l10n.snapActionInstallLabel), findsNothing);

    await tester.tap(find.text(tester.l10n.snapActionOpenLabel));
    verify(snapLauncher.open()).called(1);

    await tester.tap(find.byIcon(Icons.thumb_up_outlined));
    verify(
      ratingsService.vote(
        argThat(
          isA<Vote>().having((v) => v.voteUp, 'voteUp', true),
        ),
      ),
    ).called(1);

    await tester.tap(find.byIcon(Icons.thumb_down_outlined));
    verify(
      ratingsService.vote(
        argThat(
          isA<Vote>().having((v) => v.voteUp, 'voteUp', false),
        ),
      ),
    ).called(1);

    final viewMoreButton = find.descendant(
      of: find.byType(YaruPopupMenuButton),
      matching: find.byIcon(YaruIcons.view_more),
    );
    expect(viewMoreButton, findsOneWidget);

    final removeButton = find.text(tester.l10n.snapActionRemoveLabel);
    expect(removeButton, findsOneWidget);
    await tester.tap(removeButton);
    await tester.pumpAndSettle();
    verify(service.remove(any)).called(1);

    expect(find.text(tester.l10n.snapActionUpdateLabel), findsNothing);
    final l10n = tester.l10n;
    expect(
      find.text(tester.l10n.snapRatingsVotes(snapRating.totalVotes)),
      findsOneWidget,
    );
    expect(find.text(snapRating.ratingsBand.localize(l10n)), findsOneWidget);
  });

  testWidgets('local + store with update', (tester) async {
    final service = registerMockSnapdService(
      localSnap: localSnap,
      storeSnap: storeSnap,
      refreshableSnaps: [localSnap],
    );
    final ratingsService = getService<RatingsService>() as MockRatingsService;
    final snapLauncher = createMockSnapLauncher(isLaunchable: true);

    final container = createContainer(
      overrides: [
        launchProvider.overrideWith((ref, arg) => snapLauncher),
      ],
    );

    await tester.pumpApp(
      (_) => UncontrolledProviderScope(
        container: container,
        child: SnapPage(snapName: storeSnap.name),
      ),
    );
    await container.read(snapModelProvider(storeSnap.name).future);
    await container.read(ratingsModelProvider(storeSnap.name).future);
    await tester.pumpAndSettle();
    expectSnapInfos(tester, storeSnap, 'latest/edge');
    expect(find.byType(ScreenshotGallery), findsOneWidget);
    expect(find.text(tester.l10n.snapActionInstallLabel), findsNothing);
    expect(find.text(tester.l10n.snapActionUpdateLabel), findsOneWidget);

    await tester.tap(find.byIcon(Icons.thumb_up_outlined));
    verify(
      ratingsService.vote(
        argThat(
          isA<Vote>().having((v) => v.voteUp, 'voteUp', true),
        ),
      ),
    ).called(1);

    await tester.tap(find.byIcon(Icons.thumb_down_outlined));
    verify(
      ratingsService.vote(
        argThat(
          isA<Vote>().having((v) => v.voteUp, 'voteUp', false),
        ),
      ),
    ).called(1);

    final openButton = find.text(tester.l10n.snapActionOpenLabel);
    expect(openButton, findsNothing);

    final viewMoreButton = find.descendant(
      of: find.byType(YaruPopupMenuButton),
      matching: find.byIcon(YaruIcons.view_more),
    );
    expect(viewMoreButton, findsOneWidget);

    await tester.tap(find.text(tester.l10n.snapActionRemoveLabel));
    await tester.pumpAndSettle();
    verify(service.remove(any)).called(1);

    expect(
      find.text(tester.l10n.snapRatingsVotes(snapRating.totalVotes)),
      findsOneWidget,
    );
    expect(
      find.text(snapRating.ratingsBand.localize(tester.l10n)),
      findsOneWidget,
    );
  });

  testWidgets('store-only', (tester) async {
    final service = registerMockSnapdService(
      storeSnap: storeSnap,
    );
    final container = createContainer(
      overrides: [
        launchProvider.overrideWith((ref, arg) => createMockSnapLauncher()),
      ],
    );

    await tester.pumpApp(
      (_) => UncontrolledProviderScope(
        container: container,
        child: SnapPage(snapName: storeSnap.name),
      ),
    );
    await container.read(snapModelProvider(storeSnap.name).future);
    await tester.pump();
    expectSnapInfos(tester, storeSnap);
    expect(find.byType(ScreenshotGallery), findsOneWidget);
    expect(find.text(tester.l10n.snapActionRemoveLabel), findsNothing);
    expect(find.text(tester.l10n.snapActionOpenLabel), findsNothing);
    expect(find.text(tester.l10n.snapActionUpdateLabel), findsNothing);
    expect(find.byIcon(Icons.thumb_up_outlined), findsNothing);
    expect(find.byIcon(Icons.thumb_down_outlined), findsNothing);

    await tester.tap(find.text(tester.l10n.snapActionInstallLabel));
    final l10n = tester.l10n;
    await tester.pumpAndSettle();
    expect(
      find.text(tester.l10n.snapRatingsVotes(snapRating.totalVotes)),
      findsOneWidget,
    );
    expect(find.text(snapRating.ratingsBand.localize(l10n)), findsOneWidget);
    verify(service.install(any, channel: anyNamed('channel'))).called(1);
  });

  testWidgets('local-only', (tester) async {
    final service = registerMockSnapdService(localSnap: localSnap);
    final ratingsService = getService<RatingsService>() as MockRatingsService;
    final snapLauncher = createMockSnapLauncher(isLaunchable: true);

    await tester.pumpApp(
      (_) => ProviderScope(
        overrides: [
          launchProvider.overrideWith((ref, arg) => snapLauncher),
        ],
        child: SnapPage(snapName: localSnap.name),
      ),
    );
    await tester.pumpAndSettle();
    expectSnapInfos(tester, localSnap);
    expect(find.byType(ScreenshotGallery), findsNothing);
    expect(find.text(tester.l10n.snapActionInstallLabel), findsNothing);

    await tester.tap(find.byIcon(Icons.thumb_up_outlined));
    verify(
      ratingsService.vote(
        argThat(
          isA<Vote>().having((v) => v.voteUp, 'voteUp', true),
        ),
      ),
    ).called(1);

    await tester.tap(find.byIcon(Icons.thumb_down_outlined));
    verify(
      ratingsService.vote(
        argThat(
          isA<Vote>().having((v) => v.voteUp, 'voteUp', false),
        ),
      ),
    ).called(1);

    await tester.tap(find.text(tester.l10n.snapActionOpenLabel));
    verify(snapLauncher.open()).called(1);
    await tester.pump();

    final removeButton = find.text(tester.l10n.snapActionRemoveLabel);
    expect(removeButton, findsOneWidget);
    await tester.tap(removeButton);
    await tester.pumpAndSettle();
    verify(service.remove(any)).called(1);

    expect(find.text(tester.l10n.snapActionUpdateLabel), findsNothing);
    final l10n = tester.l10n;
    expect(
      find.text(tester.l10n.snapRatingsVotes(snapRating.totalVotes)),
      findsOneWidget,
    );
    expect(find.text(snapRating.ratingsBand.localize(l10n)), findsOneWidget);
  });

  testWidgets(
    'revert reports when the previous revision is no longer available',
    (tester) async {
      final name = localSnap.name;
      final service = registerMockSnapdService(
        localSnap: localSnap,
        storeSnap: storeSnap,
      );
      var hasPreviousRevision = true;
      when(
        service.hasPreviousRevision(name),
      ).thenAnswer((_) async => hasPreviousRevision);
      when(service.getLocalRevisions(name)).thenAnswer(
        (_) async => [
          LocalRevisionInfo(
            revision: localSnap.revision,
            version: localSnap.version,
            active: true,
          ),
          const LocalRevisionInfo(
            revision: 41,
            version: '1.0.0',
            active: false,
          ),
        ],
      );
      when(service.revert(name)).thenThrow(
        SnapdException(
          statusCode: 400,
          message: 'cannot revert "$name": no revision to revert to',
        ),
      );

      final snapLauncher = createMockSnapLauncher(isLaunchable: true);

      final container = createContainer(
        overrides: [
          launchProvider.overrideWith((ref, arg) => snapLauncher),
        ],
      );

      await tester.pumpApp(
        (_) => UncontrolledProviderScope(
          container: container,
          child: SnapPage(snapName: name),
        ),
      );
      final model = snapModelProvider(name);
      await container.read(model.future);
      await container.read(ratingsModelProvider(name).future);
      await tester.pumpAndSettle();

      final viewMoreButton = find.descendant(
        of: find.byType(YaruPopupMenuButton),
        matching: find.byIcon(YaruIcons.view_more),
      );
      expect(viewMoreButton, findsOneWidget);
      await tester.tap(viewMoreButton);
      await tester.pumpAndSettle();

      final l10n = tester.l10n;
      final revertButton = find.text(l10n.snapActionRevertLabel);
      await tester.tap(revertButton);
      await tester.pumpAndSettle();
      expect(find.text(l10n.snapRevertConfirmMessage), findsOneWidget);

      hasPreviousRevision = false;
      await tester.tap(find.text(l10n.snapRevertConfirmRevert));
      await tester.pumpAndSettle();

      verify(service.revert(name)).called(1);
      expect(
        find.text(l10n.snapRevertNoPreviousRevisionMessage),
        findsOneWidget,
      );
      expect(container.read(model).requireValue.canRevert, isFalse);
    },
  );

  testWidgets('share is offered without a website', (tester) async {
    // The share link is the snapcraft.io page, which every snap has, so the
    // button must not depend on the snap declaring a website.
    final snap = createSnap(name: 'nosite', id: '4');
    registerMockSnapdService(localSnap: snap, storeSnap: snap);
    final snapLauncher = createMockSnapLauncher(isLaunchable: true);

    await tester.pumpApp(
      (_) => ProviderScope(
        overrides: [
          launchProvider.overrideWith((ref, arg) => snapLauncher),
        ],
        child: const SnapPage(snapName: 'nosite'),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byIcon(YaruIcons.share), findsOneWidget);
  });

  testWidgets('switch channel appears in dropdown', (tester) async {
    registerMockSnapdService(
      storeSnap: storeSnap,
    );
    final container = createContainer(
      overrides: [
        launchProvider.overrideWith((ref, arg) => createMockSnapLauncher()),
      ],
    );

    await tester.pumpApp(
      (_) => UncontrolledProviderScope(
        container: container,
        child: SnapPage(snapName: storeSnap.name),
      ),
    );
    await container.read(snapModelProvider(storeSnap.name).future);
    await tester.pumpAndSettle();

    final viewMoreButton = find.descendant(
      of: find.byType(YaruPopupMenuButton),
      matching: find.byIcon(YaruIcons.view_more),
    );
    expect(viewMoreButton, findsOneWidget);
    await tester.tap(viewMoreButton);
    await tester.pumpAndSettle();

    final switchChannelButton = find.text(
      tester.l10n.snapActionSwitchChannelLabel,
    );
    expect(switchChannelButton, findsOneWidget);
  });

  testWidgets('loading', (tester) async {
    registerMockSnapdService(localSnap: localSnap, storeSnap: storeSnap);
    final snapLauncher = createMockSnapLauncher(isLaunchable: true);

    final container = createContainer(
      overrides: [
        launchProvider.overrideWith((ref, arg) => snapLauncher),
      ],
    );

    await tester.pumpApp(
      (_) => UncontrolledProviderScope(
        container: container,
        child: SnapPage(snapName: storeSnap.name),
      ),
    );
    await tester.pump();
    container.read(snapModelProvider(storeSnap.name).notifier).state =
        const AsyncLoading();
    await tester.pump();
    expect(find.text(tester.l10n.snapActionRemoveLabel), findsNothing);
    expect(find.text(tester.l10n.snapActionInstallLabel), findsNothing);
    expect(find.byIcon(Icons.thumb_up_outlined), findsNothing);
    expect(find.byIcon(Icons.thumb_down_outlined), findsNothing);
    expect(find.byType(YaruCircularProgressIndicator), findsOneWidget);
    final l10n = tester.l10n;
    expect(
      find.text(tester.l10n.snapRatingsVotes(snapRating.totalVotes)),
      findsNothing,
    );
    expect(find.text(snapRating.ratingsBand.localize(l10n)), findsNothing);
  });

  // TODO: test loading states with snap change in progress

  group('classic confinement', () {
    SnapChannel channel(SnapConfinement confinement, String version) =>
        SnapChannel(
          confinement: confinement,
          size: 1,
          releasedAt: DateTime(1970),
          version: version,
        );

    final classicSnap = createSnap(
      name: 'classicsnap',
      title: 'Classicsnap',
      confinement: SnapConfinement.classic,
      channels: {
        'latest/stable': channel(SnapConfinement.classic, '1.0'),
        'latest/edge': channel(SnapConfinement.classic, '2.0'),
      },
    );
    final mixedSnap = createSnap(
      name: 'mixedsnap',
      title: 'Mixedsnap',
      confinement: SnapConfinement.classic,
      channels: {
        'latest/stable': channel(SnapConfinement.classic, '1.0'),
        'latest/edge': channel(SnapConfinement.strict, '2.0'),
      },
    );

    Future<MockSnapdService> pumpSnapPage(
      WidgetTester tester,
      Snap snap,
    ) async {
      final service = registerMockSnapdService(storeSnap: snap);
      final container = createContainer(
        overrides: [
          launchProvider.overrideWith((ref, arg) => createMockSnapLauncher()),
        ],
      );
      await tester.pumpApp(
        (_) => UncontrolledProviderScope(
          container: container,
          child: SnapPage(snapName: snap.name),
        ),
      );
      await container.read(snapModelProvider(snap.name).future);
      await tester.pumpAndSettle();
      return service;
    }

    bool installEnabled(WidgetTester tester, {Finder? within}) {
      final button = find.ancestor(
        of: find.text(tester.l10n.snapActionInstallLabel),
        matching: find.byType(YaruSplitButton),
      );
      return tester
              .widget<YaruSplitButton>(
                within == null
                    ? button.first
                    : find.descendant(of: within, matching: button).first,
              )
              .onPressed !=
          null;
    }

    for (final (kind, snap, enabled) in [
      (SystemKind.core, classicSnap, false),
      (SystemKind.core, mixedSnap, true),
      (SystemKind.core, storeSnap, true),
      (SystemKind.classic, classicSnap, true),
      (SystemKind.classic, mixedSnap, true),
    ]) {
      testWidgets(
        'install of ${snap.name} on ${kind.name} is '
        '${enabled ? 'enabled' : 'disabled'}',
        (tester) async {
          registerMockSystemKind(kind);
          await pumpSnapPage(tester, snap);

          expect(installEnabled(tester), enabled);
          expect(
            find.byTooltip(tester.l10n.appInstallClassicUnavailableTooltip),
            enabled ? findsNothing : findsOneWidget,
          );
          // On core, the mixed snap falls back to its strict channel.
          expect(
            find.text(AppConfinement.classic.localize(tester.l10n)),
            snap == storeSnap || (kind == SystemKind.core && snap == mixedSnap)
                ? findsNothing
                : findsOneWidget,
          );
        },
      );
    }

    for (final (withUpdate, label) in [
      (false, (AppLocalizations l10n) => l10n.snapActionOpenLabel),
      (true, (AppLocalizations l10n) => l10n.snapActionUpdateLabel),
    ]) {
      testWidgets(
        'installed classic-confinement snap on Core Desktop shows no install tooltip with '
        '${withUpdate ? 'Update' : 'Open'} as the main action',
        (tester) async {
          registerMockSystemKind(SystemKind.core);
          registerMockSnapdService(
            localSnap: classicSnap,
            storeSnap: classicSnap,
            refreshableSnaps: [if (withUpdate) classicSnap],
          );
          final container = createContainer(
            overrides: [
              launchProvider.overrideWith(
                (ref, arg) => createMockSnapLauncher(isLaunchable: true),
              ),
            ],
          );
          await tester.pumpApp(
            (_) => UncontrolledProviderScope(
              container: container,
              child: SnapPage(snapName: classicSnap.name),
            ),
          );
          await container.read(snapModelProvider(classicSnap.name).future);
          await tester.pumpAndSettle();

          expect(find.text(label(tester.l10n)), findsOneWidget);
          expect(
            tester
                .widget<YaruSplitButton>(
                  find.ancestor(
                    of: find.text(label(tester.l10n)),
                    matching: find.byType(YaruSplitButton),
                  ),
                )
                .onPressed,
            isNotNull,
          );
          expect(find.text(tester.l10n.snapActionInstallLabel), findsNothing);
          expect(
            find.byTooltip(tester.l10n.appInstallClassicUnavailableTooltip),
            findsNothing,
          );
        },
      );
    }

    testWidgets(
      'mixed snap installs its strict channel from the page on core',
      (
        tester,
      ) async {
        registerMockSystemKind(SystemKind.core);
        final service = await pumpSnapPage(tester, mixedSnap);

        await tester.tap(find.text(tester.l10n.snapActionInstallLabel).first);
        await tester.pumpAndSettle();
        verify(service.install(mixedSnap.name, channel: 'latest/edge'))
            .called(1);
      },
    );

    Future<MockSnapdService> pumpChannelSwitchDialog(
      WidgetTester tester,
      Snap snap,
    ) async {
      final service = registerMockSnapdService(storeSnap: snap);
      final container = createContainer();
      await tester.pumpApp(
        (_) => UncontrolledProviderScope(
          container: container,
          child: ChannelSwitchDialog(snapName: snap.name),
        ),
      );
      await container.read(snapModelProvider(snap.name).future);
      await tester.pumpAndSettle();
      return service;
    }

    Future<void> openChannelMenu(WidgetTester tester) async {
      await tester.tap(find.byType(MenuButtonBuilder<String>));
      await tester.pumpAndSettle();
    }

    Finder menuItem(String channel) => find.descendant(
      of: find.byType(MenuItemButton),
      matching: find.text(channel),
    );

    for (final (kind, selected) in [
      (SystemKind.core, 'latest/edge 2.0'),
      (SystemKind.classic, 'latest/stable 1.0'),
    ]) {
      testWidgets(
        'channel switch dialog for mixedsnap on ${kind.name} selects $selected',
        (tester) async {
          registerMockSystemKind(kind);
          await pumpChannelSwitchDialog(tester, mixedSnap);

          expect(find.text(selected), findsOneWidget);
        },
      );
    }

    for (final (kind, snap, channels) in [
      (SystemKind.core, classicSnap, <String>[]),
      (SystemKind.core, mixedSnap, ['latest/edge']),
      (SystemKind.core, storeSnap, ['latest/stable']),
      (SystemKind.classic, mixedSnap, ['latest/stable', 'latest/edge']),
    ]) {
      testWidgets(
        'channel switch dialog for ${snap.name} on ${kind.name} lists $channels',
        (tester) async {
          registerMockSystemKind(kind);
          await pumpChannelSwitchDialog(tester, snap);
          await openChannelMenu(tester);

          for (final channel in ['latest/stable', 'latest/edge']) {
            expect(
              menuItem(channel),
              channels.contains(channel) ? findsOneWidget : findsNothing,
            );
          }
        },
      );
    }

    testWidgets('all-classic snap stays uninstallable in the dialog on core', (
      tester,
    ) async {
      registerMockSystemKind(SystemKind.core);
      await pumpChannelSwitchDialog(tester, classicSnap);
      await openChannelMenu(tester);
      await tester.tapAt(Offset.zero);
      await tester.pumpAndSettle();

      expect(
        installEnabled(tester, within: find.byType(ChannelSwitchDialog)),
        isFalse,
      );
    });

    testWidgets('mixed snap installs from its strict channel on core', (
      tester,
    ) async {
      registerMockSystemKind(SystemKind.core);
      final service = await pumpChannelSwitchDialog(tester, mixedSnap);
      final dialog = find.byType(ChannelSwitchDialog);
      expect(find.text('latest/edge 2.0'), findsOneWidget);
      expect(installEnabled(tester, within: dialog), isTrue);

      await tester.tap(
        find.descendant(
          of: dialog,
          matching: find.text(tester.l10n.snapActionInstallLabel),
        ),
      );
      await tester.pumpAndSettle();
      verify(service.install(mixedSnap.name, channel: 'latest/edge')).called(1);
    });
  });
}
