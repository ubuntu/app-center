import 'dart:ui';

import 'package:app_center/widgets/dialogs.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ubuntu_service/ubuntu_service.dart';

import 'test_utils.dart';

void main() {
  tearDown(resetAllServices);

  testWidgets('error dialog text can be selected and copied', (tester) async {
    const title = 'Something went wrong';
    const message = 'An error message users want to copy';

    String? clipboardText;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          clipboardText =
              (call.arguments as Map<String, dynamic>)['text'] as String?;
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );

    await tester.pumpApp(
      (context) => ElevatedButton(
        onPressed: () => showErrorDialog(
          context: context,
          title: title,
          message: message,
        ),
        child: const Text('open'),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    final dialog = find.byType(AlertDialog);
    final selectionArea = find.descendant(
      of: dialog,
      matching: find.byType(SelectionArea),
    );
    expect(selectionArea, findsOneWidget);
    expect(
      find.descendant(of: selectionArea, matching: find.byType(Icon)),
      findsNothing,
    );

    // Drag across the message to select it, then copy it.
    final messageText = find.text(message);
    final gesture = await tester.startGesture(
      tester.getTopLeft(messageText) + const Offset(1, 1),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pump();
    await gesture.moveTo(
      tester.getBottomRight(messageText) - const Offset(1, 1),
    );
    await tester.pump();
    await gesture.up();
    await tester.pump();

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();

    expect(clipboardText, message);

    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('Tab skips the selectable text and focuses the button', (
    tester,
  ) async {
    await tester.pumpApp(
      (context) => ElevatedButton(
        onPressed: () => showErrorDialog(
          context: context,
          title: 'Something went wrong',
          message: 'An error message',
        ),
        child: const Text('open'),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();

    expect(Focus.of(tester.element(find.text('OK'))).hasPrimaryFocus, isTrue);
  });

  testWidgets('confirm dialog text is selectable', (tester) async {
    await tester.pumpApp(
      (context) => confirmDialogContent(
        context,
        title: 'Remove the app?',
        message: 'Its data will be deleted',
      ),
    );

    final area = find.byType(DialogSelectionArea);
    expect(
      find.descendant(of: area, matching: find.text('Remove the app?')),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: area,
        matching: find.text('Its data will be deleted'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('selectable dialog text stays out of the tab order', (
    tester,
  ) async {
    await tester.pumpApp(
      (_) => const DialogSelectionArea(child: Text('Dialog text')),
    );

    final selectionArea = tester.widget<SelectionArea>(
      find.descendant(
        of: find.byType(DialogSelectionArea),
        matching: find.byType(SelectionArea),
      ),
    );
    expect(selectionArea.focusNode?.skipTraversal, isTrue);
  });
}
