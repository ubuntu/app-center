import 'package:app_center/apps/apps.dart';
import 'package:app_center/l10n.dart';
import 'package:app_center/ratings/ratings.dart';
import 'package:app_center/snapd/snapd.dart';
import 'package:app_center/widgets/widgets.dart';
import 'package:app_center_ratings_client/app_center_ratings_client.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mockito/mockito.dart';
import 'package:snapd/snapd.dart';
import 'package:ubuntu_service/ubuntu_service.dart';
import 'package:ubuntu_test/ubuntu_test.dart';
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
  setUp(() => registerMockRatingsService(rating: snapRating));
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

  testWidgets('long snap channel details wrap in the localized picker', (
    tester,
  ) async {
    const channel = 'latest/edge';
    const version = '4.1.0-beta+20260430.g12345678901';
    final edge = storeSnap.channels[channel]!.copyWith(version: version);
    registerMockSnapdService(
      storeSnap: storeSnap.copyWith(
        channels: {...storeSnap.channels, channel: edge},
      ),
    );
    final container = createContainer();

    await tester.pumpApp(
      (context) => Localizations.override(
        context: context,
        locale: const Locale('de'),
        child: MediaQuery.withClampedTextScaling(
          minScaleFactor: 1.4,
          maxScaleFactor: 1.4,
          child: UncontrolledProviderScope(
            container: container,
            child: ChannelSwitchDialog(snapName: storeSnap.name),
          ),
        ),
      ),
    );
    final model = snapModelProvider(storeSnap.name);
    await container.read(model.future);
    await tester.pumpAndSettle();

    await tester.tap(find.text('latest/stable 1.0.0'));
    await tester.pumpAndSettle();

    final versionText = find.text(version);
    final dateText = find.text(DateFormat.yMd().format(edge.releasedAt));
    expect(find.text('Zuletzt aktualisiert'), findsNWidgets(2));
    expect(
      tester.renderObject<RenderParagraph>(versionText).didExceedMaxLines,
      isFalse,
    );
    expect(
      tester.getTopLeft(dateText).dy,
      greaterThanOrEqualTo(tester.getBottomLeft(versionText).dy),
    );

    await tester.ensureVisible(versionText);
    await tester.pumpAndSettle();
    await tester.tap(versionText);
    await tester.pumpAndSettle();
    expect(container.read(model).requireValue.selectedChannel, channel);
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
}
