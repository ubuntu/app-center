import 'dart:async';

import 'package:app_center/ratings/ratings.dart';
import 'package:app_center/snapd/snapd.dart';
import 'package:app_center/system_kind/system_kind.dart';
import 'package:app_center_ratings_client/app_center_ratings_client.dart';
import 'package:clock/clock.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:snapd/snapd.dart';
import 'package:ubuntu_service/ubuntu_service.dart';

import 'test_utils.dart';

void main() {
  final snap = createSnap(
    name: 'firefox',
    id: '1234',
    revision: 42,
  );

  setUp(() {
    registerMockSystemKind(SystemKind.classic);
    registerMockSnapdService(storeSnap: snap);
    registerMockRatingsService(
      rating: const Rating(
        snapId: '1234',
        totalVotes: 1337,
        ratingsBand: RatingsBand.veryGood,
        snapName: 'firefox',
      ),
      snapVotes: [
        Vote(
          snapId: '1234',
          snapRevision: 42,
          voteUp: true,
          dateTime: DateTime(1970),
          snapName: 'firefox',
        ),
      ],
    );
  });

  tearDown(resetAllServices);

  test('init', () async {
    final container = createContainer();
    final ratingsData = await container.read(
      ratingsModelProvider(snap.name).future,
    );
    expect(
      ratingsData.rating,
      equals(
        const Rating(
          snapId: '1234',
          totalVotes: 1337,
          ratingsBand: RatingsBand.veryGood,
          snapName: 'firefox',
        ),
      ),
    );
    expect(ratingsData.voteStatus, equals(VoteStatus.up));
  });

  test('cast vote finishes when the page is closed during the vote', () async {
    final container = createContainer();
    final mockService = getService<RatingsService>();
    final pending = Completer<void>();
    when(
      mockService.vote(
        Vote(
          dateTime: DateTime(1984),
          snapId: '1234',
          snapRevision: 42,
          voteUp: false,
          snapName: 'firefox',
        ),
      ),
    ).thenAnswer((_) => pending.future);
    final subscription = container.listen(
      ratingsModelProvider(snap.name),
      (_, _) {},
    );
    await container.read(ratingsModelProvider(snap.name).future);
    final model = container.read(ratingsModelProvider(snap.name).notifier);

    final vote = withClock(
      Clock.fixed(DateTime(1984)),
      () => model.castVote(VoteStatus.down),
    );
    await Future<void>.delayed(Duration.zero);
    subscription.close();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    pending.complete();

    await expectLater(vote, completes);
  });

  test('does not fail when disposed while the snap is loading', () async {
    final changes = Completer<List<SnapdChange>>();
    when(
      getService<SnapdService>().getChanges(name: anyNamed('name')),
    ).thenAnswer((_) => changes.future);
    final errors = <Object>[];
    final container = createContainer(observers: [_ErrorRecorder(errors)]);

    // An app card leaving the screen before its snap loads.
    container.listen(ratingsModelProvider(snap.name), (_, _) {}).close();
    await settle();
    changes.complete([]);
    await settle();

    expect(errors, isEmpty);
  });

  test('cast vote', () async {
    final container = createContainer();
    final mockService = getService<RatingsService>();
    final model = container.read(ratingsModelProvider(snap.name).notifier);
    container.listen(ratingsModelProvider(snap.name), (_, _) {});
    await container.read(ratingsModelProvider(snap.name).future);
    await withClock(
      Clock.fixed(DateTime(1984)),
      () => model.castVote(VoteStatus.down),
    );
    verify(
      mockService.vote(
        Vote(
          dateTime: DateTime(1984),
          snapId: '1234',
          snapRevision: 42,
          voteUp: false,
          snapName: 'firefox',
        ),
      ),
    ).called(1);
  });

  group('with a pending update', () {
    final installed = createSnap(name: 'firefox', id: '1234', revision: 42);
    final inStore = createSnap(name: 'firefox', id: '1234', revision: 99);

    setUp(() async {
      await resetAllServices();
      registerMockSystemKind(SystemKind.classic);
      registerMockSnapdService(localSnap: installed, storeSnap: inStore);
      registerMockRatingsService(
        rating: const Rating(
          snapId: '1234',
          totalVotes: 1337,
          ratingsBand: RatingsBand.veryGood,
          snapName: 'firefox',
        ),
        snapVotes: [
          Vote(
            snapId: '1234',
            snapRevision: 42,
            voteUp: true,
            dateTime: DateTime(1970),
            snapName: 'firefox',
          ),
        ],
      );
    });

    test('rates the installed revision, not the one in the store', () async {
      final container = createContainer();
      final ratingsData = await container.read(
        ratingsModelProvider('firefox').future,
      );

      expect(ratingsData.snapRevision, equals(42));
      // The earlier vote was cast against the installed revision, so it is
      // found instead of the buttons coming up unset.
      expect(ratingsData.voteStatus, equals(VoteStatus.up));
    });

    test('casts the vote against the installed revision', () async {
      final container = createContainer();
      final mockService = getService<RatingsService>();
      final model = container.read(ratingsModelProvider('firefox').notifier);
      container.listen(ratingsModelProvider('firefox'), (_, _) {});
      await container.read(ratingsModelProvider('firefox').future);

      await withClock(
        Clock.fixed(DateTime(1984)),
        () => model.castVote(VoteStatus.down),
      );

      verify(
        mockService.vote(
          Vote(
            dateTime: DateTime(1984),
            snapId: '1234',
            snapRevision: 42,
            voteUp: false,
            snapName: 'firefox',
          ),
        ),
      ).called(1);
    });
  });
}

base class _ErrorRecorder extends ProviderObserver {
  _ErrorRecorder(this.errors);

  final List<Object> errors;

  @override
  void providerDidFail(
    ProviderObserverContext context,
    Object error,
    StackTrace stackTrace,
  ) => errors.add(error);
}
