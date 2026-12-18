import 'package:app_center/categories/categories.dart';
import 'package:app_center/layout.dart';
import 'package:app_center/snapd/snapd.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ubuntu_service/ubuntu_service.dart';
import 'package:yaru/yaru.dart';

import 'test_utils.dart';

final _categories = SnapCategoryEnum.values.where((c) => !c.hidden).toList();

void main() {
  tearDown(resetAllServices);

  testWidgets('lists all visible categories offline in a stable order', (
    tester,
  ) async {
    for (final language in ['en', 'fr']) {
      await _pumpAllCategoriesPage(tester, 330, locale: Locale(language));
      final l10n = tester.l10n;
      final cards = tester.widgetList<CategoryCard>(find.byType(CategoryCard));
      expect(cards.map((card) => card.category), _categories);
      expect(cards, hasLength(20));
      expect(cards.elementAt(6).category, SnapCategoryEnum.featured);
      final heading = tester.getSemantics(find.text(l10n.snapCategoryAll));
      expect(heading.flagsCollection.isHeader, isTrue);

      // Even when the text is shortened, announce the full label once.
      expect(find.semantics.byAction(SemanticsAction.tap), findsNWidgets(20));
      final descriptions = <String>{};
      for (final category in _categories) {
        final name = category.localize(l10n);
        final description = category.description(l10n);
        expect(description.trim(), isNotEmpty);
        if (language == 'en') expect(descriptions.add(description), isTrue);
        expect(find.text(description), findsOneWidget);
        final button = tester.getSemantics(find.text(name));
        expect(button.label, '$name. $description');
        expect(button.flagsCollection.isButton, isTrue);
        expect(
          button.getSemanticsData().hasAction(SemanticsAction.tap),
          isTrue,
        );
      }
    }
  });

  for (final (width, columns) in [(868.0, 2), (869.0, 3), (1469.0, 4)]) {
    testWidgets('keeps $columns columns at $width with enlarged text', (
      tester,
    ) async {
      for (final scale in [1.0, 1.25, 1.5, 2.0]) {
        await _pumpAllCategoriesPage(tester, width, scale: scale);
        final cards = find.byType(CategoryCard);
        final first = tester.getRect(cards.first);
        final last = tester.getRect(cards.at(columns - 1));
        final nextRow = tester.getRect(cards.at(columns));
        final gutter = ResponsiveLayout.paddingOf(
          tester.element(cards.first),
        ).left;
        expect(first.left, gutter);
        expect(width - last.right, closeTo(gutter, 0.01));
        expect(last.top, first.top);
        expect(nextRow.top - first.bottom, kSpacingSmall);
        final icon = tester.getRect(find.byIcon(_categories.first.icon(true)));
        final title = tester.getRect(
          find.text(_categories.first.localize(tester.l10n)),
        );
        expect(icon.size, const Size.square(kIconSize));
        expect(icon.top, title.top);
        expect(title.left - icon.right, kCardSpacing);

        // Long Hungarian titles must remain distinguishable after truncation.
        final prefixes = <String>{};
        for (final category in _categories) {
          final name = category.localize(tester.l10n);
          final text = tester.renderObject<RenderParagraph>(find.text(name));
          final end = text.didExceedMaxLines
              ? text
                    .getPositionForOffset(text.size.centerRight(Offset.zero))
                    .offset
              : name.length;
          expect(prefixes.add(name.substring(0, end)), isTrue, reason: name);
        }
      }
    });
  }

  for (final direction in TextDirection.values) {
    testWidgets('arrows and Tab follow $direction reading order', (
      tester,
    ) async {
      await tester.pumpApp(
        (_) => Directionality(
          textDirection: direction,
          child: Column(
            children: [
              TextButton(onPressed: () {}, child: const Text('Before')),
              const Expanded(child: AllCategoriesPage()),
              TextButton(onPressed: () {}, child: const Text('After')),
            ],
          ),
        ),
        viewport: const Size(800, 360),
      );
      await tester.pumpAndSettle();
      final viewport = tester.getRect(find.byType(Viewport));
      Future<void> move(
        LogicalKeyboardKey key,
        SnapCategoryEnum category,
      ) async {
        await tester.sendKeyEvent(key);
        await tester.pumpAndSettle();
        final name = category.localize(tester.l10n);
        expect(
          Focus.of(tester.element(find.text(name))).hasPrimaryFocus,
          isTrue,
        );
        final card = tester.getRect(find.widgetWithText(CategoryCard, name));
        expect(card.top, greaterThanOrEqualTo(viewport.top));
        expect(card.bottom, lessThanOrEqualTo(viewport.bottom));
      }

      // Enter from the end while the grid is still scrolled to the top.
      Focus.of(tester.element(find.text('After'))).requestFocus();
      await tester.pumpAndSettle();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      for (final category in _categories.reversed) {
        await move(LogicalKeyboardKey.tab, category);
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pumpAndSettle();
      expect(
        Focus.of(tester.element(find.text('Before'))).hasPrimaryFocus,
        isTrue,
      );

      await move(LogicalKeyboardKey.tab, _categories.first);
      final forward = direction == TextDirection.ltr
          ? LogicalKeyboardKey.arrowRight
          : LogicalKeyboardKey.arrowLeft;
      await move(forward, SnapCategoryEnum.booksAndReference);
      await move(LogicalKeyboardKey.arrowDown, SnapCategoryEnum.devicesAndIot);
      await move(
        LogicalKeyboardKey.arrowUp,
        SnapCategoryEnum.booksAndReference,
      );
      for (final category in _categories.skip(2)) {
        await move(LogicalKeyboardKey.tab, category);
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      expect(
        Focus.of(tester.element(find.text('After'))).hasPrimaryFocus,
        isTrue,
      );
    });
  }

  testWidgets('resizing preserves focus and Tab reveals the next card', (
    tester,
  ) async {
    await _pumpAllCategoriesPage(tester, 1000, height: 500);
    final title = find.text(tester.l10n.snapCategoryDevicesAndIot);
    Focus.of(tester.element(title)).requestFocus();
    await tester.pumpAndSettle();
    await _pumpAllCategoriesPage(tester, 640, height: 500, scale: 2);
    expect(Focus.of(tester.element(title)).hasPrimaryFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    final next = tester.l10n.snapCategoryEducation;
    expect(Focus.of(tester.element(find.text(next))).hasPrimaryFocus, isTrue);
    expect(
      tester.getRect(find.widgetWithText(CategoryCard, next)).bottom,
      lessThanOrEqualTo(500),
    );
  });
}

Future<void> _pumpAllCategoriesPage(
  WidgetTester tester,
  double width, {
  double height = 2500,
  double scale = 1,
  Locale locale = const Locale('hu'),
}) async {
  await tester.pumpApp(
    (_) => const AllCategoriesPage(),
    theme: yaruLight.copyWith(
      textTheme: yaruLight.textTheme.apply(fontFamily: 'UbuntuRegular'),
    ),
    locale: locale,
    viewport: Size(width, height),
    textScaler: TextScaler.linear(scale),
  );
  await tester.pumpAndSettle();
}
