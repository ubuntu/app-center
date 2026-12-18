import 'package:app_center/categories/categories.dart';
import 'package:app_center/search/search.dart';
import 'package:app_center/snapd/snapd.dart';
import 'package:app_center/store/store_app.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ubuntu_service/ubuntu_service.dart';
import 'package:yaru/yaru.dart';

import 'test_utils.dart';

void main() {
  setUp(() {
    registerMockGtkApplicationNotifier();
    registerMockRatingsService();
    registerMockSnapdService();
    registerMockDriversService();
  });
  tearDown(resetAllServices);

  testWidgets('All categories follows Games and Tab skips the divider', (
    tester,
  ) async {
    await _pumpStore(tester);
    final tiles = find.byType(YaruMasterTile);
    final labels = tester
        .widgetList<YaruMasterTile>(tiles)
        .map((tile) => (tile.title! as Text).data)
        .toList();
    final games = labels.indexOf(tester.l10n.gamesPageLabel);
    expect(labels.skip(games).take(3), [
      tester.l10n.gamesPageLabel,
      tester.l10n.snapCategoryAll,
      tester.l10n.managePageLabel,
    ]);
    final all = tiles.at(games + 1);
    final divider = find.descendant(
      of: find.ancestor(of: all, matching: find.byType(Scrollable)),
      matching: find.byType(Divider),
    );
    expect(
      tester.getCenter(divider).dy,
      greaterThan(tester.getBottomLeft(all).dy),
    );
    expect(
      tester.getCenter(divider).dy,
      lessThan(tester.getTopLeft(tiles.at(games + 2)).dy),
    );
    await tester.tap(all);
    await tester.pumpAndSettle();
    await tester.tap(divider);
    await tester.pumpAndSettle();
    expect(tester.widget<YaruMasterTile>(all).selected, isTrue);
    Focus.of(
      tester.element(_sidebarLabel(tester.l10n.snapCategoryAll)),
    ).requestFocus();
    await tester.pumpAndSettle();
    await _press(tester, LogicalKeyboardKey.tab);
    expect(
      _focused(tester, _sidebarLabel(tester.l10n.managePageLabel)),
      isTrue,
    );
  });

  testWidgets(
    'tapping a card opens filtered results even for sidebar shortcuts',
    (
      tester,
    ) async {
      const shortcuts = [SnapCategoryEnum.featured, SnapCategoryEnum.games];
      await _pumpStore(tester, shortcuts);
      await tester.tap(_sidebarLabel(tester.l10n.snapCategoryAll));
      await tester.pumpAndSettle();
      for (final category in shortcuts) {
        final card = find.widgetWithText(
          CategoryCard,
          category.localize(tester.l10n),
        );
        await tester.ensureVisible(card);
        await tester.pumpAndSettle();
        final rect = tester.getRect(card);
        await tester.tapAt(rect.bottomRight - const Offset(12, 12));
        await tester.pumpAndSettle();
        _expectResults(tester, category);
        await tester.tap(find.byType(YaruBackButton));
        await tester.pumpAndSettle();
        expect(tester.getRect(card), rect);
      }
    },
  );

  testWidgets('keyboard opens results, resumes browsing and exits to Explore', (
    tester,
  ) async {
    const targets = {
      SnapCategoryEnum.serverAndCloud: LogicalKeyboardKey.enter,
      SnapCategoryEnum.social: LogicalKeyboardKey.space,
    };
    await _pumpStore(tester, targets.keys);
    await _press(
      tester,
      LogicalKeyboardKey.keyF,
      modifier: LogicalKeyboardKey.controlLeft,
    );
    final all = _sidebarLabel(tester.l10n.snapCategoryAll);
    final tileCount = find.byType(YaruMasterTile).evaluate().length;
    for (var i = 0; i < tileCount && !_focused(tester, all); i++) {
      await _press(
        tester,
        LogicalKeyboardKey.tab,
        modifier: LogicalKeyboardKey.shiftLeft,
      );
    }
    expect(_focused(tester, all), isTrue);
    await _press(tester, LogicalKeyboardKey.enter);
    final first = find.text(tester.l10n.snapCategoryArtAndDesign);
    for (var i = 0; i < tileCount && !_focused(tester, first); i++) {
      await _press(tester, LogicalKeyboardKey.tab);
    }
    for (final category in SnapCategoryEnum.values.where((c) => !c.hidden)) {
      final name = category.localize(tester.l10n);
      final label = find.descendant(
        of: find.byType(CategoryCard),
        matching: find.text(name),
      );
      expect(_focused(tester, label), isTrue, reason: name);
      final key = targets[category];
      if (key != null) {
        final rect = tester.getRect(label);
        await _press(tester, key);
        _expectResults(tester, category);
        await _press(
          tester,
          LogicalKeyboardKey.arrowLeft,
          modifier: LogicalKeyboardKey.altLeft,
        );
        expect(tester.getRect(label), rect);
        expect(_focused(tester, label), isTrue);
      }
      await _press(tester, LogicalKeyboardKey.tab);
    }
    expect(
      _focused(tester, _sidebarLabel(tester.l10n.explorePageLabel)),
      isTrue,
    );
  });
}

Future<void> _pumpStore(
  WidgetTester tester, [
  Iterable<SnapCategoryEnum> categories = const [],
]) async {
  final search = createMockSnapSearchProvider({
    for (final category in categories)
      SnapSearchParameters(category: category): [
        createSnap(
          name: category.categoryName,
          title: 'Result for ${category.name}',
        ),
      ],
  });
  await tester.pumpApp(
    (_) => ProviderScope(
      overrides: [
        packageFormatProvider.overrideWith((_) => PackageFormat.deb),
        snapSearchProvider.overrideWith((ref, query) => search(query)),
      ],
      child: const StoreApp(),
    ),
  );
  await tester.pumpAndSettle();
}

void _expectResults(WidgetTester tester, SnapCategoryEnum category) {
  expect(
    find.widgetWithText(SearchPage, 'Result for ${category.name}'),
    findsOneWidget,
  );
  final tile = find.widgetWithText(YaruMasterTile, tester.l10n.snapCategoryAll);
  expect(tester.widget<YaruMasterTile>(tile).selected, isTrue);
}

Finder _sidebarLabel(String name) =>
    find.descendant(of: find.byType(YaruMasterTile), matching: find.text(name));

bool _focused(WidgetTester tester, Finder label) =>
    Focus.of(tester.element(label)).hasPrimaryFocus;

Future<void> _press(
  WidgetTester tester,
  LogicalKeyboardKey key, {
  LogicalKeyboardKey? modifier,
}) async {
  if (modifier != null) await tester.sendKeyDownEvent(modifier);
  await tester.sendKeyEvent(key);
  if (modifier != null) await tester.sendKeyUpEvent(modifier);
  await tester.pumpAndSettle();
}
