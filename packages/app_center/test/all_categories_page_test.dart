import 'package:app_center/categories/categories.dart';
import 'package:app_center/l10n.dart';
import 'package:app_center/search/search.dart';
import 'package:app_center/snapd/snapd.dart';
import 'package:app_center/store/store_app.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gtk/gtk.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ubuntu_service/ubuntu_service.dart';
import 'package:yaru/yaru.dart';

import 'test_utils.dart';

void main() {
  tearDown(resetAllServices);

  testWidgets(
    'sidebar places All categories after Games and separates Manage',
    (
      tester,
    ) async {
      await _pumpStore(tester);

      final tiles = find.byType(YaruMasterTile);
      final labels = tester
          .widgetList<YaruMasterTile>(tiles)
          .map(
            (tile) => (tile.title! as Text).data,
          )
          .toList();
      final games = labels.indexOf(tester.l10n.gamesPageLabel);
      expect(labels.skip(games).take(3), [
        tester.l10n.gamesPageLabel,
        tester.l10n.snapCategoryAll,
        tester.l10n.managePageLabel,
      ]);
      final all = tiles.at(games + 1);
      final manage = tiles.at(games + 2);
      expect(
        find.descendant(
          of: all,
          matching: find.byIcon(YaruIcons.unordered_list),
        ),
        findsOneWidget,
      );

      final sidebar = find.ancestor(of: all, matching: find.byType(Scrollable));
      final divider = find.descendant(
        of: sidebar,
        matching: find.byType(Divider),
      );
      final line = find.descendant(
        of: divider,
        matching: find.byType(DecoratedBox),
      );
      final lineRect = tester.getRect(line);
      final sidebarRect = tester.getRect(sidebar);
      expect(lineRect.height, 1);
      final midX = lineRect.width / 2;
      expect(
        line,
        paints..path(
          color: DividerTheme.of(tester.element(divider)).color,
          style: PaintingStyle.fill,
          includes: [Offset(midX, 0.01), Offset(midX, 0.99)],
          excludes: [Offset(midX, -0.01), Offset(midX, 1.01)],
        ),
      );
      expect(lineRect.left - sidebarRect.left, 16);
      expect(sidebarRect.right - lineRect.right, 16);
      expect(tester.getTopLeft(manage).dy - lineRect.bottom, 8);
      expect(lineRect.top - tester.getBottomLeft(all).dy, greaterThan(8));
      expect(
        tester.getSemantics(divider),
        same(
          tester.getSemantics(
            find.descendant(
              of: sidebar,
              matching: find.byType(Viewport),
            ),
          ),
        ),
      );

      await tester.tap(all);
      await tester.pumpAndSettle();
      expect(tester.widget<YaruMasterTile>(all).selected, isTrue);
      await tester.tapAt(lineRect.center);
      await tester.pumpAndSettle();
      expect(tester.widget<YaruMasterTile>(all).selected, isTrue);
      Focus.of(
        tester.element(find.text(tester.l10n.snapCategoryAll).first),
      ).requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(
        Focus.of(
          tester.element(find.text(tester.l10n.managePageLabel)),
        ).hasPrimaryFocus,
        isTrue,
      );
    },
    semanticsEnabled: true,
  );

  testWidgets('lists all 20 visible categories in enum order offline', (
    tester,
  ) async {
    await _pumpDirectory(tester, size: const Size(800, 1400));

    final names = _categoryNames(tester);
    expect(names, hasLength(20));
    expect(names.toSet(), hasLength(20));
    expect(names, _visibleCategoryNames(tester));
    expect(names[6], 'Featured');
    expect(find.text('Discover a selection of featured apps'), findsOneWidget);
    expect(find.text('Draw, paint and design graphics'), findsOneWidget);
  });

  testWidgets('uses enum order for translated category names', (tester) async {
    await _pumpDirectory(
      tester,
      size: const Size(800, 1400),
      locale: const Locale('fr'),
    );

    final names = _categoryNames(tester);
    expect(names, _visibleCategoryNames(tester));
    expect(names[6], 'En vedette');
    expect(names, isNot([...names]..sort()));
  });

  for (final (width, columns) in [(868.0, 2), (869.0, 3), (1469.0, 4)]) {
    testWidgets('lays out $columns columns at pane width $width', (
      tester,
    ) async {
      await _pumpDirectory(tester, size: Size(width, 600));

      final cards = find.byType(Card);
      final paintedRects = List.generate(cards.evaluate().length, (index) {
        return tester.getRect(
          find
              .descendant(
                of: cards.at(index),
                matching: find.byType(Material),
              )
              .first,
        );
      });
      final first = paintedRects.first;
      final firstRow = paintedRects
          .takeWhile((rect) => rect.top == first.top)
          .toList();
      expect(firstRow, hasLength(columns));
      final heading = tester.getRect(find.text(tester.l10n.snapCategoryAll));
      expect(heading.left, 24);
      expect(heading.top, 24);
      expect(first.left, heading.left);
      expect(first.top - heading.bottom, 24);
      expect(width - firstRow.last.right, closeTo(24, 0.001));
      expect(firstRow[1].left - first.right, closeTo(16, 0.001));
      expect(paintedRects[columns].top - first.bottom, 16);
      for (final rect in paintedRects) {
        expect(rect.width, closeTo(first.width, 0.001));
        expect(rect.height, first.height);
      }
    });
  }

  for (final category in [
    SnapCategoryEnum.artAndDesign,
    SnapCategoryEnum.productivity,
    SnapCategoryEnum.featured,
    SnapCategoryEnum.games,
  ]) {
    testWidgets(
      'opens ${category.name} snap results and returns to the directory',
      (
        tester,
      ) async {
        final result = createSnap(name: 'test-snap', title: 'Matching Snap');
        final snapSearch = createMockSnapSearchProvider({
          SnapSearchParameters(category: category): [result],
        });
        await _pumpStore(
          tester,
          app: ProviderScope(
            overrides: [
              snapSearchProvider.overrideWith(
                (ref, query) => snapSearch(query),
              ),
            ],
            child: const StoreApp(),
          ),
        );

        final tile = find.widgetWithText(
          YaruMasterTile,
          tester.l10n.snapCategoryAll,
        );
        await tester.tap(tile);
        await tester.pumpAndSettle();
        final page = find.byType(AllCategoriesPage);
        final scrollable = find.descendant(
          of: page,
          matching: find.byType(Scrollable),
        );
        final card = find.descendant(
          of: page,
          matching: find.widgetWithText(Card, category.localize(tester.l10n)),
        );
        await tester.scrollUntilVisible(card, 250, scrollable: scrollable);
        await tester.pumpAndSettle();
        final cardRect = tester.getRect(card);
        await tester.tapAt(cardRect.bottomRight - const Offset(12, 12));
        await tester.pumpAndSettle();

        final results = find.byType(SearchPage);
        expect(
          tester.widget<SearchPage>(results).initialCategoryName,
          category.categoryName,
        );
        expect(
          find.descendant(of: results, matching: find.text('Matching Snap')),
          findsOneWidget,
        );
        expect(tester.widget<YaruMasterTile>(tile).selected, isTrue);

        await tester.tap(find.byType(YaruBackButton));
        await tester.pumpAndSettle();
        expect(page, findsOneWidget);
        expect(tester.getRect(card), cardRect);
        expect(tester.widget<YaruMasterTile>(tile).selected, isTrue);
      },
    );
  }
}

Future<void> _pumpStore(
  WidgetTester tester, {
  Widget app = const ProviderScope(child: StoreApp()),
}) async {
  registerMockService<GtkApplicationNotifier>(
    createMockGtkApplicationNotifier(),
  );
  registerMockRatingsService();
  registerMockSnapdService();
  registerMockDriversService();
  await tester.pumpApp((_) => app);
  await tester.pumpAndSettle();
}

Future<void> _pumpDirectory(
  WidgetTester tester, {
  required Size size,
  Locale locale = const Locale('en'),
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  await tester.pumpWidget(
    MaterialApp(
      theme: yaruLight.copyWith(
        textTheme: yaruLight.textTheme.apply(
          fontFamily: 'UbuntuRegular',
        ),
      ),
      locale: locale,
      localizationsDelegates: localizationsDelegates,
      supportedLocales: supportedLocales,
      home: const Scaffold(body: AllCategoriesPage()),
    ),
  );
  await tester.pumpAndSettle();
}

List<String> _categoryNames(WidgetTester tester) {
  final cards = find.byType(Card);
  return List.generate(cards.evaluate().length, (index) {
    return tester
        .widget<Text>(
          find
              .descendant(
                of: cards.at(index),
                matching: find.byType(Text),
              )
              .first,
        )
        .data!;
  });
}

List<String> _visibleCategoryNames(WidgetTester tester) => [
  for (final category in SnapCategoryEnum.values)
    if (!category.hidden) category.localize(tester.l10n),
];
