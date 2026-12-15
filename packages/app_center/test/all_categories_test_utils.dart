import 'package:app_center/search/search.dart';
import 'package:app_center/snapd/snapd.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yaru/yaru.dart';

import 'test_utils.dart';

const _matchingSnapTitle = 'Matching Snap';
final matchingCategorySnap = createSnap(
  name: 'test-snap',
  title: _matchingSnapTitle,
);

void registerAllCategoriesStoreServices() {
  registerMockGtkApplicationNotifier();
  registerMockRatingsService();
  registerMockSnapdService();
  registerMockDriversService();
}

void expectCategoryResults(WidgetTester tester, SnapCategoryEnum category) {
  final results = find.byType(SearchPage);
  expect(
    tester.widget<SearchPage>(results).initialCategoryName,
    category.categoryName,
  );
  expect(
    find.descendant(of: results, matching: find.text(_matchingSnapTitle)),
    findsOneWidget,
  );
  expectAllCategoriesSelected(tester);
}

void expectAllCategoriesSelected(WidgetTester tester) {
  final tile = find.widgetWithText(YaruMasterTile, tester.l10n.snapCategoryAll);
  expect(tester.widget<YaruMasterTile>(tile).selected, isTrue);
}
