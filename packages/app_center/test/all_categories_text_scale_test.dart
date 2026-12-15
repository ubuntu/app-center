import 'dart:ui' show PointerDeviceKind;

import 'package:app_center/categories/categories.dart';
import 'package:app_center/l10n.dart';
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
      double? previousHeight;
      for (final scale in [1.0, 1.25, 1.5, 2.0]) {
        await _pumpDirectory(tester, width: width, scale: scale);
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
        if (previousHeight != null) {
          expect(first.height, greaterThan(previousHeight));
        }
        previousHeight = first.height;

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
          expect(title.maxLines, 1);
          expect(description.maxLines, 2);
          expect(title.overflow, TextOverflow.ellipsis);
          expect(description.overflow, TextOverflow.ellipsis);
          final icon = tester.getRect(
            find.descendant(of: surface, matching: find.byType(Icon)),
          );
          final titleRect = tester.getRect(paragraphs.first);
          final descriptionRect = tester.getRect(paragraphs.last);
          final painted = tester.getRect(
            find.descendant(of: surface, matching: find.byType(Material)).first,
          );
          expect(rects[index].height, first.height);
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

  testWidgets('reveals the full truncated title on pointer hover', (
    tester,
  ) async {
    await _pumpDirectory(tester, width: 640, scale: 2);
    final title = tester.l10n.snapCategoryDevicesAndIot;
    final card = find.widgetWithText(CategoryCard, title);
    final visibleTitle = find.text(title, findRichText: true);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);

    expect(visibleTitle, findsOneWidget);
    await mouse.moveTo(tester.getTopLeft(card) + const Offset(20, 20));
    await tester.pumpAndSettle(const Duration(milliseconds: 750));
    expect(visibleTitle, findsNWidgets(2));
    expect(find.bySemanticsLabel(title), findsNothing);

    await mouse.moveTo(Offset.zero);
    await tester.pumpAndSettle();
    expect(visibleTitle, findsOneWidget);
  }, semanticsEnabled: true);

  testWidgets('reveals the full truncated title on keyboard focus', (
    tester,
  ) async {
    await _pumpDirectory(tester, width: 640, scale: 2);
    final title = tester.l10n.snapCategoryDevicesAndIot;
    final visibleTitle = find.text(title, findRichText: true);
    expect(visibleTitle, findsOneWidget);

    final categories = SnapCategoryEnum.values.where(
      (category) => !category.hidden,
    );
    for (final category in categories) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      if (category == SnapCategoryEnum.devicesAndIot) break;
    }
    expect(visibleTitle, findsNWidgets(2));
    expect(find.bySemanticsLabel(title), findsNothing);

    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    expect(visibleTitle, findsOneWidget);
  }, semanticsEnabled: true);
}

Future<void> _pumpDirectory(
  WidgetTester tester, {
  required double width,
  required double scale,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, 2400);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  await tester.pumpWidget(
    MaterialApp(
      theme: yaruLight.copyWith(
        textTheme: yaruLight.textTheme.apply(fontFamily: 'UbuntuRegular'),
      ),
      // Hungarian has several long category names, e.g. Devices and IoT.
      locale: const Locale('hu'),
      localizationsDelegates: localizationsDelegates,
      supportedLocales: supportedLocales,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(scale)),
        child: child!,
      ),
      home: const Scaffold(body: AllCategoriesPage()),
    ),
  );
  await tester.pumpAndSettle();
}
