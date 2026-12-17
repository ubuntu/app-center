import 'package:app_center/appstream/appstream.dart';
import 'package:app_center/search/search.dart';
import 'package:app_center/snapd/snapd.dart';
import 'package:app_center/system_kind/system_kind.dart';
import 'package:appstream/appstream.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mockito/mockito.dart';
import 'package:ubuntu_service/ubuntu_service.dart';

import 'test_utils.dart';

abstract class StringCallback {
  void call(String? arg) {}
}

class MockStringCallback extends Mock implements StringCallback {}

void main() {
  tearDown(resetAllServices);

  final mockSnapSearchProvider = createMockSnapSearchProvider({
    const SnapSearchParameters(query: 'testsn'): [
      createSnap(name: 'testsnap', title: 'Test Snap'),
      createSnap(name: 'testsnap2', title: 'Another Test Snap'),
    ],
  });

  final mockDebSearchProvider = createMockDebSearchProvider({
    'testsn': const [
      AppstreamComponent(
        id: 'testsnImeanDeb.desktop',
        type: AppstreamComponentType.desktopApplication,
        package: 'testsn',
        name: {'C': 'Test Sn..I mean deb'},
        summary: {'C': 'The infamous Test snap as a debian package!'},
      ),
    ],
  });

  group('autocomplete options', () {
    testWidgets('only snap results', (tester) async {
      await tester.pumpApp(
        (_) => ProviderScope(
          overrides: [
            snapSearchProvider.overrideWith(
              (ref, searchParameters) =>
                  mockSnapSearchProvider(searchParameters),
            ),
            appstreamSearchProvider.overrideWith(
              (ref, query) => Stream.value([]),
            ),
          ],
          child: SearchField(
            onSearch: (_) {},
            onSnapSelected: (_) {},
            onDebSelected: (_) {},
            searchFocus: FocusNode(),
          ),
        ),
      );

      final testSnapFinder = find.text('Test Snap');
      final anotherTestSnapFinder = find.text('Another Test Snap');
      final searchForQueryFinder = find.text(
        tester.l10n.searchFieldSearchForLabel('testsn'),
      );

      expect(testSnapFinder, findsNothing);
      expect(anotherTestSnapFinder, findsNothing);
      expect(searchForQueryFinder, findsNothing);

      final textField = find.byType(TextField);
      await tester.enterText(textField, 'testsn');
      await tester.pumpAndSettle();

      expect(testSnapFinder, findsOneWidget);
      expect(anotherTestSnapFinder, findsOneWidget);
      expect(searchForQueryFinder, findsOneWidget);

      expect(find.text(tester.l10n.searchFieldSnapSection), findsOneWidget);
      expect(find.text(tester.l10n.searchFieldDebSection), findsNothing);
    });

    testWidgets('snap and deb results', (tester) async {
      await tester.pumpApp(
        (_) => ProviderScope(
          overrides: [
            snapSearchProvider.overrideWith(
              (ref, searchParameters) =>
                  mockSnapSearchProvider(searchParameters),
            ),
            appstreamSearchProvider.overrideWith(
              (ref, query) => mockDebSearchProvider(query),
            ),
          ],
          child: SearchField(
            onSearch: (_) {},
            onSnapSelected: (_) {},
            onDebSelected: (_) {},
            searchFocus: FocusNode(),
          ),
        ),
      );

      final testSnapFinder = find.text('Test Snap');
      final anotherTestSnapFinder = find.text('Another Test Snap');
      final testDebFinder = find.text('Test Sn..I mean deb');
      final searchForQueryFinder = find.text(
        tester.l10n.searchFieldSearchForLabel('testsn'),
      );

      expect(testSnapFinder, findsNothing);
      expect(anotherTestSnapFinder, findsNothing);
      expect(testDebFinder, findsNothing);
      expect(searchForQueryFinder, findsNothing);

      final textField = find.byType(TextField);
      await tester.enterText(textField, 'testsn');
      await tester.pumpAndSettle();

      expect(testSnapFinder, findsOneWidget);
      expect(testDebFinder, findsOneWidget);
      expect(anotherTestSnapFinder, findsOneWidget);
      expect(searchForQueryFinder, findsOneWidget);

      expect(find.text(tester.l10n.searchFieldSnapSection), findsOneWidget);
      expect(find.text(tester.l10n.searchFieldDebSection), findsOneWidget);
    });

    testWidgets('only snap results on core', (tester) async {
      registerMockSystemKind(SystemKind.core);
      final appstream = createMockAppstreamService();
      when(appstream.search(any)).thenAnswer(
        (invocation) => mockDebSearchProvider(
          invocation.positionalArguments.first as String,
        ).first,
      );
      await tester.pumpApp(
        (_) => ProviderScope(
          overrides: [
            snapSearchProvider.overrideWith(
              (ref, searchParameters) =>
                  mockSnapSearchProvider(searchParameters),
            ),
          ],
          child: SearchField(
            onSearch: (_) {},
            onSnapSelected: (_) {},
            onDebSelected: (_) {},
            searchFocus: FocusNode(),
          ),
        ),
      );

      await tester.enterText(find.byType(TextField), 'testsn');
      await tester.pumpAndSettle();

      expect(find.text('Test Snap'), findsOneWidget);
      expect(find.text('Another Test Snap'), findsOneWidget);
      expect(find.text('Test Sn..I mean deb'), findsNothing);
      expect(find.text(tester.l10n.searchFieldSnapSection), findsOneWidget);
      expect(find.text(tester.l10n.searchFieldDebSection), findsNothing);
      verifyNever(appstream.search(any));
    });
  });

  group('unified options', () {
    final snapSearch = createMockSnapSearchProvider({
      const SnapSearchParameters(query: 'edit'): [
        createSnap(
          name: 'editor',
          title: 'Editor Snap',
          commonIds: ['org.example.Editor'],
        ),
        createSnap(name: 'writer', title: 'Writer Snap'),
      ],
    });
    final debSearch = createMockDebSearchProvider({
      'edit': [
        createAppstreamComponent(id: 'org.example.Notes', name: 'Notes Deb'),
        createAppstreamComponent(id: 'org.example.Editor', name: 'Editor Deb'),
        createAppstreamComponent(id: 'org.example.Paper', name: 'Paper Deb'),
      ],
    });

    Future<void> pumpUnifiedField(
      WidgetTester tester, {
      ValueChanged<UnifiedSearchResult>? onResultSelected,
    }) async {
      await tester.pumpApp(
        (_) => ProviderScope(
          overrides: [
            snapSearchProvider.overrideWith(
              (ref, searchParameters) => snapSearch(searchParameters),
            ),
            appstreamSearchProvider.overrideWith(
              (ref, query) => debSearch(query),
            ),
          ],
          child: SearchField(
            onSearch: (_) {},
            onSnapSelected: (_) {},
            onDebSelected: (_) {},
            onResultSelected: onResultSelected ?? (_) {},
            searchFocus: FocusNode(),
            unifiedResults: true,
          ),
        ),
      );
      await tester.enterText(find.byType(TextField), 'edit');
      await tester.pumpAndSettle();
    }

    testWidgets('lists the first 3 merged results', (
      tester,
    ) async {
      await pumpUnifiedField(tester);

      final tops = [
        for (final title in ['Editor Snap', 'Writer Snap', 'Notes Deb'])
          tester.getTopLeft(find.text(title)).dy,
      ];
      expect(tops, [...tops]..sort());
      expect(find.text('Editor Deb'), findsNothing);
      expect(find.text('Paper Deb'), findsNothing);
      expect(find.text(tester.l10n.searchFieldSnapSection), findsNothing);
      expect(find.text(tester.l10n.searchFieldDebSection), findsNothing);
      expect(
        find.text(tester.l10n.searchFieldSearchForLabel('edit')),
        findsOneWidget,
      );
    });

    testWidgets('opens the selected app', (tester) async {
      final selected = <UnifiedSearchResult>[];
      await pumpUnifiedField(tester, onResultSelected: selected.add);

      await tester.tap(find.text('Editor Snap'));
      await tester.pumpAndSettle();

      expect(selected.single.snap?.name, 'editor');
      expect(selected.single.deb?.id, 'org.example.Editor');
    });
  });

  testWidgets('options still load when rebuilt during a slow search', (
    tester,
  ) async {
    final rebuild = ValueNotifier(0);
    await tester.pumpApp(
      (_) => ProviderScope(
        overrides: [
          snapSearchProvider.overrideWith((ref, searchParameters) async* {
            await Future<void>.delayed(const Duration(milliseconds: 400));
            yield [createSnap(name: 'testsnap', title: 'Test Snap')];
          }),
          appstreamSearchProvider.overrideWith(
            (ref, query) => Stream.value([]),
          ),
        ],
        child: ValueListenableBuilder<int>(
          valueListenable: rebuild,
          builder: (_, _, _) => SearchField(
            onSearch: (_) {},
            onSnapSelected: (_) {},
            onDebSelected: (_) {},
            searchFocus: FocusNode(),
          ),
        ),
      ),
    );

    await tester.enterText(find.byType(TextField), 'testsn');
    await tester.pump(const Duration(milliseconds: 150));
    rebuild.value++;
    // Small steps so a frame is built while the search is still running.
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(find.text('Test Snap'), findsOneWidget);
  });

  group('callbacks', () {
    testWidgets('onSelected', (tester) async {
      final mockSearchCallback = MockStringCallback();
      final mockSelectedCallback = MockStringCallback();

      await tester.pumpApp(
        (_) => ProviderScope(
          overrides: [
            snapSearchProvider.overrideWith(
              (ref, searchParameters) =>
                  mockSnapSearchProvider(searchParameters),
            ),
            appstreamSearchProvider.overrideWith(
              (ref, query) => Stream.value([]),
            ),
          ],
          child: SearchField(
            onSearch: mockSearchCallback.call,
            onSnapSelected: mockSelectedCallback.call,
            onDebSelected: (_) {},
            searchFocus: FocusNode(),
          ),
        ),
      );

      final textField = find.byType(TextField);
      await tester.enterText(textField, 'testsn');
      await tester.pumpAndSettle();

      final anotherTestSnapFinder = find.text('Another Test Snap');
      await tester.tap(anotherTestSnapFinder);
      await tester.pumpAndSettle();
      verify(mockSelectedCallback('testsnap2')).called(1);
      verifyNever(mockSearchCallback(any));
    });
    testWidgets('onSearch from dropdown', (tester) async {
      final mockSearchCallback = MockStringCallback();
      final mockSelectedCallback = MockStringCallback();

      await tester.pumpApp(
        (_) => ProviderScope(
          overrides: [
            snapSearchProvider.overrideWith(
              (ref, searchParameters) =>
                  mockSnapSearchProvider(searchParameters),
            ),
            appstreamSearchProvider.overrideWith(
              (ref, query) => Stream.value([]),
            ),
          ],
          child: SearchField(
            onSearch: mockSearchCallback.call,
            onSnapSelected: mockSelectedCallback.call,
            onDebSelected: (_) {},
            searchFocus: FocusNode(),
          ),
        ),
      );

      final textField = find.byType(TextField);
      await tester.enterText(textField, 'testsn');
      await tester.pumpAndSettle();

      final searchForQueryFinder = find.text(
        tester.l10n.searchFieldSearchForLabel('testsn'),
      );
      await tester.tap(searchForQueryFinder);
      await tester.pumpAndSettle();
      verify(mockSearchCallback('testsn')).called(1);
      verifyNever(mockSelectedCallback(any));
    });
    testWidgets('onSearch fallback', (tester) async {
      final mockSearchCallback = MockStringCallback();
      final mockSelectedCallback = MockStringCallback();

      await tester.pumpApp(
        (_) => ProviderScope(
          overrides: [
            snapSearchProvider.overrideWith(
              (ref, searchParameters) =>
                  mockSnapSearchProvider(searchParameters),
            ),
            appstreamSearchProvider.overrideWith(
              (ref, query) => Stream.value([]),
            ),
          ],
          child: SearchField(
            onSearch: mockSearchCallback.call,
            onSnapSelected: mockSelectedCallback.call,
            onDebSelected: (_) {},
            searchFocus: FocusNode(),
          ),
        ),
      );

      final textField = find.byType(TextField);
      await tester.enterText(textField, 'testsn');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();

      verify(mockSearchCallback('testsn')).called(1);
      verifyNever(mockSelectedCallback(any));
    });
  });

  group('error handling', () {
    testWidgets('gracefully handles autocomplete error', (tester) async {
      await tester.pumpApp(
        (_) => ProviderScope(
          retry: (_, _) => null,
          overrides: [
            snapSearchProvider(
              const SnapSearchParameters(query: 'test'),
            ).overrideWithValue(
              AsyncValue.error(
                Exception('Network error'),
                StackTrace.empty,
              ),
            ),
            appstreamSearchProvider.overrideWith(
              (ref, query) => Stream.value([]),
            ),
          ],
          child: SearchField(
            onSearch: (_) {},
            onSnapSelected: (_) {},
            onDebSelected: (_) {},
            searchFocus: FocusNode(),
          ),
        ),
      );

      final textField = find.byType(TextField);
      await tester.enterText(textField, 'test');
      await tester.pumpAndSettle();

      // The failed autocomplete must not surface an exception to the
      // framework, and no options view may appear.
      expect(tester.takeException(), isNull);
      expect(find.byType(TextField), findsOneWidget);
      expect(
        find.text(tester.l10n.searchFieldSearchForLabel('test')),
        findsNothing,
      );
    });
  });
}
