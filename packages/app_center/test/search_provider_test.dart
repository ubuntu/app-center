import 'dart:async';

import 'package:app_center/apps/app_details_entry.dart';
import 'package:app_center/appstream/appstream.dart';
import 'package:app_center/search/search_provider.dart';
import 'package:app_center/snapd/snapd.dart';
import 'package:app_center/system_kind/system_kind.dart';
import 'package:appstream/appstream.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:snapd/snapd.dart';
import 'package:ubuntu_service/ubuntu_service.dart';

import 'test_utils.dart';
import 'test_utils.mocks.dart';

AppstreamComponent _deb(
  String id, {
  String? package,
  List<String> desktopIds = const [],
  List<String> provides = const [],
  List<String> categories = const [],
}) => AppstreamComponent(
  id: id,
  type: AppstreamComponentType.desktopApplication,
  package: package ?? id,
  name: {'C': id},
  summary: const {'C': ''},
  categories: categories,
  launchables: [
    for (final desktopId in desktopIds) AppstreamLaunchableDesktopId(desktopId),
  ],
  provides: [for (final alias in provides) AppstreamProvidesId(alias)],
);

List<(String?, String?)> _pairs(List<UnifiedSearchResult> results) => [
  for (final result in results) (result.snap?.name, result.deb?.id),
];

void main() {
  setUp(() => registerMockSystemKind(SystemKind.classic));
  tearDown(resetAllServices);

  group('UnifiedSearchResult', () {
    String folded(UnifiedSearchResult result) =>
        result.fold(onSnap: (snap) => 'snap', onDeb: (deb) => 'deb');

    test('folds to the snap when it has one', () {
      final snap = createSnap(name: 'vlc', title: 'VLC');

      expect(folded(UnifiedSearchResult(snap: snap)), 'snap');
      expect(
        folded(UnifiedSearchResult(snap: snap, deb: _deb('org.videolan.vlc'))),
        'snap',
      );
      expect(
        UnifiedSearchResult(snap: snap, deb: _deb('org.videolan.vlc')).title,
        'VLC',
      );
    });

    test('folds to the deb otherwise', () {
      final result = UnifiedSearchResult(deb: _deb('org.videolan.vlc'));

      expect(folded(result), 'deb');
      expect(result.title, 'org.videolan.vlc');
    });
  });

  group('mergeSearchResults', () {
    test('lists apps in both formats first, then alternates the rest', () {
      final results = mergeSearchResults(
        [
          createSnap(name: 'gimp', commonIds: ['org.gimp.GIMP']),
          createSnap(name: 'krita'),
          createSnap(name: 'vlc', commonIds: ['org.videolan.vlc']),
        ],
        [
          _deb('org.kde.kdenlive'),
          _deb('org.videolan.vlc', package: 'vlc'),
          _deb('org.gimp.GIMP', package: 'gimp'),
          _deb('org.inkscape.Inkscape'),
        ],
      );

      expect(_pairs(results), [
        ('gimp', 'org.gimp.GIMP'),
        ('vlc', 'org.videolan.vlc'),
        ('krita', null),
        (null, 'org.kde.kdenlive'),
        (null, 'org.inkscape.Inkscape'),
      ]);
    });

    test('pairs hidden debs with snaps without listing them alone', () {
      final results = mergeSearchResults(
        [
          createSnap(name: 'vlc', commonIds: ['org.videolan.vlc']),
        ],
        [
          _deb('org.videolan.vlc'),
          _deb('org.example.Hidden'),
          _deb('org.example.Shown'),
        ],
        showDeb: (deb) => deb.id == 'org.example.Shown',
      );

      expect(_pairs(results), [
        ('vlc', 'org.videolan.vlc'),
        (null, 'org.example.Shown'),
      ]);
    });

    test('matches by desktop file, alias and package name', () {
      final results = mergeSearchResults(
        [
          createSnap(
            name: 'code-editor',
            apps: const [
              SnapApp(
                name: 'editor',
                desktopFile: 'code-editor_texteditor.desktop',
              ),
            ],
          ),
          createSnap(name: 'firefox'),
          createSnap(
            name: 'shotwell',
            apps: const [SnapApp(name: 'shotwell')],
          ),
        ],
        [
          _deb('org.gnome.Shotwell', package: 'shotwell'),
          _deb(
            'org.mozilla.Firefox',
            package: 'firefox-esr',
            provides: ['firefox'],
          ),
          _deb(
            'org.example.TextEditor',
            package: 'text-editor',
            desktopIds: ['texteditor.desktop'],
          ),
        ],
      );

      expect(_pairs(results), [
        ('code-editor', 'org.example.TextEditor'),
        ('firefox', 'org.mozilla.Firefox'),
        ('shotwell', 'org.gnome.Shotwell'),
      ]);
    });

    test('gives a deb to its strongest match', () {
      final results = mergeSearchResults(
        [
          createSnap(
            name: 'editor-a',
            apps: const [
              SnapApp(name: 'editor', desktopFile: 'editor-a_editor.desktop'),
            ],
          ),
          createSnap(name: 'editor-b', commonIds: ['org.example.Editor']),
        ],
        [
          _deb('org.example.Editor', desktopIds: ['editor.desktop']),
        ],
      );

      expect(_pairs(results), [
        ('editor-b', 'org.example.Editor'),
        ('editor-a', null),
      ]);
    });

    test('gives a deb to one snap only', () {
      final results = mergeSearchResults(
        [
          createSnap(name: 'one', commonIds: ['org.example.App']),
          createSnap(name: 'two', commonIds: ['org.example.App']),
        ],
        [_deb('org.example.App')],
      );

      expect(_pairs(results), [
        ('one', 'org.example.App'),
        ('two', null),
      ]);
    });

    test('matches store snaps, which list no apps, by package name', () {
      final results = mergeSearchResults(
        [createSnap(name: 'shotwell', type: 'app')],
        [_deb('org.gnome.Shotwell.desktop', package: 'shotwell')],
      );

      expect(_pairs(results), [('shotwell', 'org.gnome.Shotwell.desktop')]);
    });
  });

  group('searchResultEntry', () {
    List<String> sourcesOf(AppDetailsEntry entry) => [
      for (final key in entry.provisionalIdentity.sourceKeys) key.value,
    ];

    test('carries the matched pair', () {
      final entry = searchResultEntry(
        UnifiedSearchResult(
          snap: createSnap(name: 'shotwell', type: 'app'),
          deb: _deb('org.gnome.Shotwell.desktop', package: 'shotwell'),
        ),
      );

      expect(entry, isA<IdentityEntry>());
      expect(sourcesOf(entry), [
        'snap:shotwell',
        'deb:org.gnome.Shotwell.desktop',
      ]);
    });

    test('names a single source otherwise', () {
      expect(
        searchResultEntry(UnifiedSearchResult(snap: createSnap(name: 'vlc'))),
        const AppDetailsEntry.snap('vlc'),
      );
      expect(
        searchResultEntry(UnifiedSearchResult(deb: _deb('org.videolan.vlc'))),
        const AppDetailsEntry.debComponent('org.videolan.vlc'),
      );
    });
  });

  group('sortSearchResults', () {
    final results = <UnifiedSearchResult>[
      UnifiedSearchResult(
        snap: createSnap(name: 'b', title: 'b', downloadSize: 20),
      ),
      UnifiedSearchResult(deb: _deb('a')),
      UnifiedSearchResult(
        snap: createSnap(name: 'c', title: 'c', downloadSize: 10),
      ),
    ];
    List<String?> sorted(SnapSortOrder? order) => [
      for (final (snap, deb) in _pairs(sortSearchResults(results, order)))
        snap ?? deb,
    ];

    test('keeps the order for relevance', () {
      expect(sorted(null), ['b', 'a', 'c']);
    });

    test('sorts snaps and debs together by name', () {
      expect(sorted(SnapSortOrder.alphabeticalAsc), ['a', 'b', 'c']);
      expect(sorted(SnapSortOrder.alphabeticalDesc), ['c', 'b', 'a']);
    });

    test('sorts by size with debs last', () {
      expect(sorted(SnapSortOrder.downloadSizeAsc), ['c', 'b', 'a']);
      expect(sorted(SnapSortOrder.downloadSizeDesc), ['b', 'c', 'a']);
    });
  });

  group('packageFormatProvider', () {
    test('selects debs on classic', () {
      final container = createContainer();
      container.listen(packageFormatProvider, (_, _) {});

      expect(container.read(packageFormatProvider), PackageFormat.snap);
      container.read(packageFormatProvider.notifier).select(PackageFormat.deb);
      expect(container.read(packageFormatProvider), PackageFormat.deb);
    });

    test('stays on snaps on core', () {
      registerMockSystemKind(SystemKind.core);
      final container = createContainer();
      container.listen(packageFormatProvider, (_, _) {});

      container.read(packageFormatProvider.notifier).select(PackageFormat.deb);
      expect(container.read(packageFormatProvider), PackageFormat.snap);
    });
  });

  group('AppStream search providers', () {
    const query = 'edit';

    MockAppstreamService appstreamWithResults() {
      final appstream = createMockAppstreamService();
      when(
        appstream.search(query),
      ).thenAnswer((_) async => [_deb('org.example.Notes')]);
      return appstream;
    }

    ProviderContainer listeningContainer() {
      final container = createContainer();
      container
        ..listen(appstreamSearchProvider(query), (_, _) {})
        ..listen(appstreamResultsProvider(query), (_, _) {});
      return container;
    }

    test('search deb packages on classic', () async {
      appstreamWithResults();
      final container = listeningContainer();

      final search = await container.read(
        appstreamSearchProvider(query).future,
      );
      final results = await container.read(
        appstreamResultsProvider(query).future,
      );

      expect(search.map((deb) => deb.id), ['org.example.Notes']);
      expect(results.map((deb) => deb.id), ['org.example.Notes']);
    });

    test('return nothing without calling AppStream on core', () async {
      registerMockSystemKind(SystemKind.core);
      final appstream = appstreamWithResults();
      final container = listeningContainer();

      expect(await container.read(appstreamSearchProvider(query).future), []);
      expect(await container.read(appstreamResultsProvider(query).future), []);
      verifyZeroInteractions(appstream);
    });
  });

  group('unifiedSearchProvider', () {
    const query = 'edit';

    // Snap search fails when [snaps] is null.
    Future<AsyncValue<List<UnifiedSearchResult>>> search({
      required List<AppstreamComponent> debs,
      List<Snap>? snaps,
      SnapCategoryEnum? category,
    }) async {
      final parameters = (query: query, category: category);
      final container = createContainer(
        overrides: [
          snapSearchProvider.overrideWith(
            (ref, _) => snaps == null
                ? Stream.error(Exception('offline'))
                : Stream.value(snaps),
          ),
          appstreamResultsProvider.overrideWith((ref, _) async => debs),
        ],
      );
      container.listen(unifiedSearchProvider(parameters), (_, _) {});
      await container
          .read(
            snapSearchProvider(
              SnapSearchParameters(query: query, category: category),
            ).future,
          )
          .catchError((_) => <Snap>[]);
      await container.read(appstreamResultsProvider(query).future);
      return container.read(unifiedSearchProvider(parameters));
    }

    test('waits for AppStream to load', () async {
      final loaded = Completer<void>();
      final appstream = createMockAppstreamService(initialized: false);
      when(appstream.init()).thenAnswer((_) => loaded.future);
      when(
        appstream.search(query),
      ).thenAnswer((_) async => [_deb('org.example.Notes')]);
      const parameters = (query: query, category: null);
      final container = createContainer(
        overrides: [
          snapSearchProvider.overrideWith((ref, _) => Stream.value([])),
        ],
      );
      container.listen(unifiedSearchProvider(parameters), (_, _) {});
      await container.read(
        snapSearchProvider(const SnapSearchParameters(query: query)).future,
      );
      await Future<void>.delayed(Duration.zero);

      expect(
        container.read(unifiedSearchProvider(parameters)).isLoading,
        isTrue,
      );

      loaded.complete();
      await container.read(appstreamResultsProvider(query).future);

      expect(
        _pairs(
          container.read(unifiedSearchProvider(parameters)).requireValue,
        ),
        [(null, 'org.example.Notes')],
      );
    });

    test('shows the other results when one source fails', () async {
      final results = await search(debs: [_deb('org.example.Notes')]);

      expect(_pairs(results.requireValue), [
        (null, 'org.example.Notes'),
      ]);
    });

    test('fails when a source fails and there are no results', () async {
      final results = await search(debs: []);

      expect(results.hasError, isTrue);
    });

    test('keeps only debs of the selected category', () async {
      final results = await search(
        snaps: [
          createSnap(name: 'editor', commonIds: ['org.example.Editor']),
        ],
        debs: [
          _deb('org.example.Editor'),
          _deb('org.example.Ide', categories: ['Development']),
          _deb('org.example.Game', categories: ['Game']),
        ],
        category: SnapCategoryEnum.development,
      );

      expect(_pairs(results.requireValue), [
        ('editor', 'org.example.Editor'),
        (null, 'org.example.Ide'),
      ]);
    });
  });
}
