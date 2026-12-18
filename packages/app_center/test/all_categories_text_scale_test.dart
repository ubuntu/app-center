import 'package:app_center/categories/categories.dart';
import 'package:app_center/layout.dart';
import 'package:app_center/snapd/snapd.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ubuntu_service/ubuntu_service.dart';
import 'package:yaru/yaru.dart';

import 'test_utils.dart';

void main() {
  tearDown(resetAllServices);

  for (final (width, columns) in [(640.0, 2), (869.0, 3), (1469.0, 4)]) {
    testWidgets('keeps $columns columns readable at 100–200% text', (
      tester,
    ) async {
      for (final scale in [1.0, 1.25, 1.5, 2.0]) {
        await _pumpAllCategoriesPage(tester, width: width, scale: scale);
        expect(tester.takeException(), isNull, reason: 'At $scale text scale');

        final cards = find.byType(CategoryCard);
        expect(cards, findsNWidgets(20));
        final rects = [
          for (var index = 0; index < 20; index++)
            tester.getRect(cards.at(index)),
        ];
        final first = rects.first;
        expect(
          rects.where((rect) => rect.top == first.top),
          hasLength(columns),
        );

        final leadingText = <String>{};
        var containsTruncatedTitle = false;
        var containsTruncatedDescription = false;
        for (var index = 0; index < rects.length; index++) {
          final card = cards.at(index);
          final surface = find.descendant(
            of: card,
            matching: find.byType(Card),
          );
          final paragraphs = find.descendant(
            of: surface,
            matching: find.byWidgetPredicate(
              (widget) => widget is RichText && widget.maxLines != null,
            ),
          );
          expect(paragraphs, findsNWidgets(2));
          final title = tester.renderObject<RenderParagraph>(paragraphs.first);
          final description = tester.renderObject<RenderParagraph>(
            paragraphs.last,
          );
          final icon = tester.getRect(
            find.descendant(of: surface, matching: find.byType(Icon)),
          );
          final titleRect = tester.getRect(paragraphs.first);
          final descriptionRect = tester.getRect(paragraphs.last);
          final painted = tester.getRect(
            find.descendant(of: surface, matching: find.byType(Material)).first,
          );
          expect(rects[index].height, first.height);
          expect(icon.size, const Size.square(kIconSize));
          expect(icon.top - painted.top, kCardSpacing);
          expect(titleRect.top, icon.top);
          expect(icon.right, lessThan(titleRect.left));
          expect(titleRect.bottom, lessThan(descriptionRect.top));
          expect(painted.contains(titleRect.topLeft), isTrue);
          expect(painted.contains(descriptionRect.bottomRight), isTrue);

          final name = title.text.toPlainText();
          final lastVisible = title.didExceedMaxLines
              ? title
                    .getPositionForOffset(
                      Offset(title.size.width, title.size.height / 2),
                    )
                    .offset
              : name.length;
          // Compare the visible prefixes, rather than the underlying full labels.
          expect(
            leadingText.add(name.substring(0, lastVisible)),
            isTrue,
            reason: '$name should be distinguishable at $scale text scale',
          );
          containsTruncatedTitle |= title.didExceedMaxLines;
          containsTruncatedDescription |= description.didExceedMaxLines;
        }
        if (scale == 2) {
          expect(containsTruncatedTitle, isTrue);
          expect(containsTruncatedDescription, isTrue);
        }
      }
    });
  }

  testWidgets('resizing preserves focus and Tab reveals the next category', (
    tester,
  ) async {
    await _pumpAllCategoriesPage(tester, width: 860, scale: 1, height: 500);
    final title = tester.l10n.snapCategoryDevicesAndIot;
    for (final category in SnapCategoryEnum.values.where((c) => !c.hidden)) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      if (category == SnapCategoryEnum.devicesAndIot) break;
    }
    for (final (width, scale) in [(640.0, 1.0), (860.0, 2.0)]) {
      await _pumpAllCategoriesPage(
        tester,
        width: width,
        scale: scale,
        height: 500,
      );
      expect(
        Focus.of(tester.element(find.text(title))).hasPrimaryFocus,
        isTrue,
      );
    }

    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    final next = tester.l10n.snapCategoryEducation;
    expect(Focus.of(tester.element(find.text(next))).hasPrimaryFocus, isTrue);
    final card = tester.getRect(find.widgetWithText(CategoryCard, next));
    final viewport = tester.getRect(find.byType(Viewport));
    expect(card.top, greaterThanOrEqualTo(viewport.top));
    expect(card.bottom, lessThanOrEqualTo(viewport.bottom));
  });
}

Future<void> _pumpAllCategoriesPage(
  WidgetTester tester, {
  required double width,
  required double scale,
  double height = 2400,
}) async {
  await tester.pumpApp(
    (_) => const AllCategoriesPage(),
    theme: yaruLight.copyWith(
      textTheme: yaruLight.textTheme.apply(fontFamily: 'UbuntuRegular'),
    ),
    // Hungarian has several long category names, e.g. Devices and IoT.
    locale: const Locale('hu'),
    viewport: Size(width, height),
    textScaler: TextScaler.linear(scale),
  );
  await tester.pumpAndSettle();
}
