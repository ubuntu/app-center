import 'package:app_center/ratings/rated_category_model.dart';
import 'package:app_center/snapd/snapd.dart';
import 'package:app_center/system_kind/system_kind.dart';
import 'package:app_center_ratings_client/app_center_ratings_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:snapd/snapd.dart';
import 'package:ubuntu_service/ubuntu_service.dart';

import 'test_utils.dart';

const _screenshot = SnapMedia(type: 'screenshot', url: 'https://example.com');

final _strictSnap = createSnap(
  name: 'strict-game',
  confinement: SnapConfinement.strict,
  media: [_screenshot],
);
final _classicSnap = createSnap(
  name: 'classic-game',
  confinement: SnapConfinement.classic,
  media: [_screenshot],
);

ChartData _chartData(String snapName) => ChartData(
  rawRating: 1,
  rating: Rating(
    snapId: snapName,
    totalVotes: 1,
    ratingsBand: RatingsBand.good,
    snapName: snapName,
  ),
);

void main() {
  setUp(() {
    final ratings = registerMockRatingsService();
    when(ratings.getChart(any)).thenAnswer(
      (_) async => [
        _chartData(_classicSnap.name),
        _chartData(_strictSnap.name),
      ],
    );
    final snapd = registerMockSnapdService();
    when(snapd.find(name: _classicSnap.name)).thenAnswer(
      (_) async => [_classicSnap],
    );
    when(snapd.find(name: _strictSnap.name)).thenAnswer(
      (_) async => [_strictSnap],
    );
  });
  tearDown(resetAllServices);

  Future<List<Snap>> readCategory() => createContainer().read(
    ratedCategoryModelProvider(
      const CategoryList([SnapCategoryEnum.games]),
      2,
    ).future,
  );

  test('core leaves out classic-confinement snaps', () async {
    registerMockSystemKind(SystemKind.core);

    expect(await readCategory(), [_strictSnap]);
  });

  test('classic keeps classic-confinement snaps', () async {
    registerMockSystemKind(SystemKind.classic);

    expect(await readCategory(), [_classicSnap, _strictSnap]);
  });
}
