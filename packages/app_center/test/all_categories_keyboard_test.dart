import 'dart:ui' show Tristate;

import 'package:app_center/categories/categories.dart';
import 'package:app_center/l10n.dart';
import 'package:app_center/search/search.dart';
import 'package:app_center/snapd/snapd.dart';
import 'package:app_center/store/store_app.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/semantics.dart';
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

  testWidgets('announces the translated heading and each card as one button', (
    tester,
  ) async {
    await _pumpDirectory(
      tester,
      size: const Size(330, 2000),
      locale: const Locale('fr'),
    );
    final l10n = AppLocalizations.of(
      tester.element(find.byType(AllCategoriesPage)),
    );

    final heading = tester.getSemantics(find.text('Toutes les catégories'));
    expect(heading.flagsCollection.isHeader, isTrue);
    expect(heading.flagsCollection.isFocused, Tristate.isTrue);

    final root = tester.getSemantics(find.byType(Viewport));
    final nodes = _semanticsTree(root).toList();
    final buttons = nodes.where(
      (node) => node.getSemanticsData().hasAction(
        SemanticsAction.tap,
      ),
    );
    expect(buttons, hasLength(20));
    for (final category in _categories) {
      final name = category.localize(l10n);
      final description = category.description(l10n);
      final button = buttons.singleWhere(
        (node) => node.label == '$name. $description',
      );
      expect(button.flagsCollection.isButton, isTrue);
      expect(_semanticsTree(button).skip(1), isEmpty);
      expect(nodes.where((node) => node.label.contains(description)), [button]);
      expect(nodes.where((node) => node.label == name), isEmpty);
    }
    expect(nodes.where((node) => node.flagsCollection.isImage), isEmpty);
    expect(
      tester
          .renderObject<RenderParagraph>(
            find.text(l10n.snapCategoryBooksAndReference),
          )
          .didExceedMaxLines,
      isTrue,
    );
    expect(
      tester
          .renderObject<RenderParagraph>(
            find.text(l10n.snapCategoryArtAndDesignDescription),
          )
          .didExceedMaxLines,
      isTrue,
    );
  });

  testWidgets(
    'keyboard reaches the directory from Search and exits to Explore',
    (
      tester,
    ) async {
      registerMockService<GtkApplicationNotifier>(
        createMockGtkApplicationNotifier(),
      );
      registerMockRatingsService();
      registerMockSnapdService();
      registerMockDriversService();
      await tester.pumpApp((_) => const ProviderScope(child: StoreApp()));
      await tester.pumpAndSettle();

      final sidebar = find.byType(YaruMasterTile);
      Finder destination(String name) => find.descendant(
        of: sidebar,
        matching: find.text(name),
      );

      final allCategories = destination(tester.l10n.snapCategoryAll);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await _press(tester, LogicalKeyboardKey.keyF);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      expect(
        tester
            .widget<EditableText>(find.byType(EditableText))
            .focusNode
            .hasFocus,
        isTrue,
      );

      for (var i = 0; i < sidebar.evaluate().length; i++) {
        if (Focus.of(tester.element(allCategories)).hasPrimaryFocus) break;
        await _press(tester, LogicalKeyboardKey.tab, shift: true);
      }
      _expectFocused(allCategories, tester);
      await _press(tester, LogicalKeyboardKey.enter);

      final viewport = find.descendant(
        of: find.byType(AllCategoriesPage),
        matching: find.byType(Viewport),
      );
      final firstCard = _categoryLabel(tester, _categories.first);
      for (var i = 0; i < sidebar.evaluate().length; i++) {
        if (Focus.of(tester.element(firstCard)).hasPrimaryFocus) break;
        await _press(tester, LogicalKeyboardKey.tab);
      }
      for (final category in _categories) {
        _expectVisibleFocus(tester, category, tester.getRect(viewport));
        await _press(tester, LogicalKeyboardKey.tab);
      }
      _expectFocused(destination(tester.l10n.explorePageLabel), tester);
    },
  );

  for (final direction in TextDirection.values) {
    testWidgets('native arrow traversal moves visible focus in $direction', (
      tester,
    ) async {
      await _pumpDirectory(
        tester,
        size: const Size(800, 360),
        direction: direction,
      );

      final towardSecondColumn = switch (direction) {
        TextDirection.ltr => LogicalKeyboardKey.arrowRight,
        TextDirection.rtl => LogicalKeyboardKey.arrowLeft,
      };
      final viewport = tester.getRect(find.byType(Viewport));
      await _press(tester, LogicalKeyboardKey.tab);
      _expectVisibleFocus(tester, SnapCategoryEnum.artAndDesign, viewport);
      await _press(tester, towardSecondColumn);
      _expectVisibleFocus(tester, SnapCategoryEnum.booksAndReference, viewport);
      await _press(tester, LogicalKeyboardKey.arrowDown);
      _expectVisibleFocus(tester, SnapCategoryEnum.devicesAndIot, viewport);
      await _press(tester, LogicalKeyboardKey.arrowUp);
      _expectVisibleFocus(tester, SnapCategoryEnum.booksAndReference, viewport);

      final label = _categoryLabel(tester, SnapCategoryEnum.booksAndReference);
      final border = find.ancestor(
        of: label,
        matching: find.byType(YaruFocusBorder),
      );
      final color = Theme.of(tester.element(label)).colorScheme.primary;
      expect(border, findsOneWidget);
      expect(border, paints..drrect(color: color));
      expect(
        tester.getSemantics(label).flagsCollection.isFocused,
        Tristate.isTrue,
      );
    });

    testWidgets('Tab and Shift+Tab traverse and leave the $direction grid', (
      tester,
    ) async {
      await _pumpDirectory(
        tester,
        size: const Size(800, 360),
        direction: direction,
        surroundWithButtons: true,
      );

      final viewport = tester.getRect(find.byType(Viewport));

      // Entering in reverse must reach the last card, even though the scroll
      // position is still at the top.
      Focus.of(tester.element(find.text('After directory'))).requestFocus();
      await tester.pumpAndSettle();
      _expectFocused(find.text('After directory'), tester);
      for (final category in _categories.toList().reversed) {
        await _press(tester, LogicalKeyboardKey.tab, shift: true);
        _expectVisibleFocus(tester, category, viewport);
      }
      await _press(tester, LogicalKeyboardKey.tab, shift: true);
      _expectFocused(find.text('Before directory'), tester);

      for (final category in _categories) {
        await _press(tester, LogicalKeyboardKey.tab);
        _expectVisibleFocus(tester, category, viewport);
      }
      await _press(tester, LogicalKeyboardKey.tab);
      _expectFocused(find.text('After directory'), tester);
    });
  }

  for (final (keyName, key) in [
    ('Enter', LogicalKeyboardKey.enter),
    ('Space', LogicalKeyboardKey.space),
  ]) {
    testWidgets('$keyName opens snap results; Back restores scroll and focus', (
      tester,
    ) async {
      const category = SnapCategoryEnum.serverAndCloud;
      final result = createSnap(name: 'test-snap', title: 'Matching Snap');
      final snapSearch = createMockSnapSearchProvider({
        SnapSearchParameters(category: category): [result],
      });
      registerMockService<GtkApplicationNotifier>(
        createMockGtkApplicationNotifier(),
      );
      registerMockRatingsService();
      registerMockSnapdService();
      registerMockDriversService();
      addTearDown(tester.view.resetPhysicalSize);
      await tester.pumpApp(
        (_) => ProviderScope(
          overrides: [
            packageFormatProvider.overrideWith((_) => PackageFormat.deb),
            snapSearchProvider.overrideWith((ref, query) => snapSearch(query)),
          ],
          child: const StoreApp(),
        ),
      );
      await tester.pumpAndSettle();

      final tile = find.widgetWithText(
        YaruMasterTile,
        tester.l10n.snapCategoryAll,
      );
      final title = find.descendant(
        of: tile,
        matching: find.text(tester.l10n.snapCategoryAll),
      );
      Focus.of(tester.element(title)).requestFocus();
      await tester.pumpAndSettle();
      await _press(tester, LogicalKeyboardKey.enter);
      final page = find.byType(AllCategoriesPage);
      final viewport = find.descendant(
        of: page,
        matching: find.byType(Viewport),
      );
      final scrollable = find.descendant(
        of: page,
        matching: find.byType(Scrollable),
      );
      final label = find.descendant(
        of: page,
        matching: _categoryLabel(tester, category),
        skipOffstage: false,
      );
      final position = tester.state<ScrollableState>(scrollable).position;
      expect(position.pixels, 0);
      expect(label.hitTestable(), findsNothing);

      // Traverse from the sidebar, through the shell, to the off-screen card.
      for (
        var i = 0;
        i < 40 && !Focus.of(tester.element(label)).hasPrimaryFocus;
        i++
      ) {
        await _press(tester, LogicalKeyboardKey.tab);
      }
      _expectVisibleFocus(tester, category, tester.getRect(viewport));
      final scrollOffset = position.pixels;
      expect(scrollOffset, greaterThan(0));

      await _press(tester, key);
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

      if (key == LogicalKeyboardKey.enter) {
        await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
        await _press(tester, LogicalKeyboardKey.arrowLeft);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
      } else {
        await tester.tap(find.byType(YaruBackButton));
        await tester.pumpAndSettle();
      }
      expect(page, findsOneWidget);
      expect(
        tester.state<ScrollableState>(scrollable).position.pixels,
        scrollOffset,
      );
      _expectVisibleFocus(tester, category, tester.getRect(viewport));
      expect(tester.widget<YaruMasterTile>(tile).selected, isTrue);

      await _press(tester, LogicalKeyboardKey.tab);
      _expectVisibleFocus(
        tester,
        SnapCategoryEnum.social,
        tester.getRect(viewport),
      );
    });
  }
}

final _categories = SnapCategoryEnum.values.where(
  (category) => !category.hidden,
);

Iterable<SemanticsNode> _semanticsTree(SemanticsNode node) sync* {
  yield node;
  for (final child in node.debugListChildrenInOrder(
    DebugSemanticsDumpOrder.traversalOrder,
  )) {
    if (!child.isMergedIntoParent) yield* _semanticsTree(child);
  }
}

Future<void> _pumpDirectory(
  WidgetTester tester, {
  required Size size,
  TextDirection direction = TextDirection.ltr,
  bool surroundWithButtons = false,
  Locale locale = const Locale('en'),
}) async {
  await tester.pumpApp((context) {
    const directory = YaruTheme(child: AllCategoriesPage());
    final body = Directionality(
      textDirection: direction,
      child: surroundWithButtons
          ? Column(
              children: [
                TextButton(
                  onPressed: () {},
                  child: const Text('Before directory'),
                ),
                const Expanded(child: directory),
                TextButton(
                  onPressed: () {},
                  child: const Text('After directory'),
                ),
              ],
            )
          : directory,
    );
    return Localizations.override(
      context: context,
      locale: locale,
      child: body,
    );
  });
  tester.view.physicalSize = size * tester.view.devicePixelRatio;
  addTearDown(tester.view.resetPhysicalSize);
  await tester.pumpAndSettle();
}

Future<void> _press(
  WidgetTester tester,
  LogicalKeyboardKey key, {
  bool shift = false,
}) async {
  if (shift) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
  await tester.sendKeyEvent(key);
  if (shift) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
  await tester.pumpAndSettle();
}

void _expectFocused(Finder label, WidgetTester tester) {
  expect(label, findsOneWidget);
  expect(
    Focus.of(tester.element(label)).hasPrimaryFocus,
    isTrue,
    reason: '$label',
  );
}

Finder _categoryLabel(WidgetTester tester, SnapCategoryEnum category) =>
    find.descendant(
      of: find.byType(Card, skipOffstage: false),
      matching: find.text(category.localize(tester.l10n), skipOffstage: false),
      skipOffstage: false,
    );

void _expectVisibleFocus(
  WidgetTester tester,
  SnapCategoryEnum category,
  Rect viewport,
) {
  final label = _categoryLabel(tester, category);
  _expectFocused(label, tester);
  final rect = tester.getRect(
    find.ancestor(of: label, matching: find.byType(Card)),
  );
  expect(rect.top, greaterThanOrEqualTo(viewport.top - 0.01));
  expect(rect.bottom, lessThanOrEqualTo(viewport.bottom + 0.01));
}
