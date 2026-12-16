import 'dart:io';

import 'package:app_center/appstream/appstream.dart';
import 'package:app_center/system_kind/system_kind.dart';
import 'package:appstream/appstream.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/annotations.dart';
import 'package:mockito/mockito.dart';

import 'appstream_service_test.mocks.dart';

@GenerateMocks([AppstreamPool])
void main() {
  late AppstreamPool pool;
  late List<AppstreamComponent> components;
  late AppstreamService service;

  const component1 = AppstreamComponent(
    id: 'com.play0ad.zeroad',
    type: AppstreamComponentType.desktopApplication,
    package: '0ad',
    name: {'C': '0 A.D.'},
    summary: {'C': 'Real-Time Strategy Game of Ancient Warfare'},
    description: {
      'C': '''0 A.D. is a real-time strategy (RTS) game of ancient warfare.
          Each civilization is complete with substantially unique artwork,
          technologies and civilization bonuses.''',
    },
    keywords: {
      'C': [
        'RTS',
        'Real-Time Strategy',
        'Economic Simulation Game',
        'History',
        'Warfare',
      ],
    },
    provides: [AppstreamProvidesMediatype('application/x-pyromod+zip')],
  );

  const component2 = AppstreamComponent(
    id: 'qbrew.desktop',
    type: AppstreamComponentType.desktopApplication,
    package: 'qbrew',
    name: {'C': 'QBrew'},
    summary: {},
  );

  const component3 = AppstreamComponent(
    id: 'gperiodic.desktop',
    type: AppstreamComponentType.desktopApplication,
    package: 'gperiodic',
    name: {'C': 'GPeriodic'},
    summary: {},
  );

  const componentWithIdentityMetadata = AppstreamComponent(
    id: 'org.videolan.vlc',
    type: AppstreamComponentType.desktopApplication,
    package: 'vlc',
    name: {'C': 'VLC'},
    summary: {},
    launchables: [AppstreamLaunchableDesktopId('vlc.desktop')],
    provides: [AppstreamProvidesId('vlc-legacy.desktop')],
  );

  setUp(() {
    pool = MockAppstreamPool();
    components = [];
    when(pool.components).thenReturn(components);
    service = AppstreamService(pool: pool);
  });

  test('initialize service', () async {
    verifyNever(pool.load());
    expect(service.initialized, isFalse);
    await service.init();
    verify(pool.load()).called(1);
    expect(service.cacheSize, 0);
    expect(service.initialized, isTrue);
  });

  test('never loads metadata on core', () async {
    service = AppstreamService(pool: pool, systemKind: SystemKind.core);

    await service.init();

    verifyNever(pool.load());
    expect(service.cacheSize, 0);
    expect(service.initialized, isTrue);
  });

  test('load and cache components', () async {
    components.add(component1);
    await service.init();
    expect(service.cacheSize, 1);
  });

  test('search', () async {
    components.addAll([component1, component2, component3]);
    await service.init();
    expect(service.cacheSize, 3);

    // Match on package ID
    var results = await service.search('play0ad');
    expect(results.length, 1);
    expect(results[0], component1);

    // Match on name
    results = await service.search('A.D.');
    expect(results.length, 1);
    expect(results[0], component1);

    // Match on keywords
    results = await service.search('rts');
    expect(results.length, 1);
    expect(results[0], component1);

    // Match on summary
    results = await service.search('game');
    expect(results.length, 1);
    expect(results[0], component1);

    // Match on description
    results = await service.search('artwork');
    expect(results.length, 1);
    expect(results[0], component1);

    // Match on package name
    results = await service.search('0ad');
    expect(results.length, 1);
    expect(results[0], component1);

    // Match on media type
    results = await service.search('pyromod');
    expect(results.length, 1);
    expect(results[0], component1);

    // Match several components
    results = await service.search('desktop');
    expect(results.length, 2);
    expect(results.contains(component2), isTrue);
    expect(results.contains(component3), isTrue);

    // Empty search matches all components
    results = await service.search('');
    expect(results.length, 3);

    // Invalid search
    results = await service.search('<html>');
    expect(results, isEmpty);

    // 'application' is grey-listed
    results = await service.search('foobar application');
    expect(results, isEmpty);

    // 'application' and 'tool' are grey-listed
    results = await service.search('package tool');
    expect(results, isEmpty);
  });

  test('getComponentsByPackage', () async {
    const duplicateComponent = AppstreamComponent(
      id: 'duplicate.desktop',
      type: AppstreamComponentType.desktopApplication,
      package: '0ad',
      name: {'C': 'Duplicate'},
      summary: {},
    );

    const emptyPackageComponent = AppstreamComponent(
      id: 'empty.desktop',
      type: AppstreamComponentType.desktopApplication,
      package: '',
      name: {'C': 'Empty Package'},
      summary: {},
    );

    components.addAll([
      component1,
      component2,
      duplicateComponent,
      emptyPackageComponent,
    ]);
    await service.init();

    final result = service.getComponentsByPackage();

    expect(result.length, 2);
    expect(result['0ad'], component1);
    expect(result['qbrew'], component2);
    expect(result.containsKey(''), isFalse);
    expect(result.keys, unorderedEquals(['0ad', 'qbrew']));
    expect(() => result['x'] = component1, throwsUnsupportedError);
  });

  test('indexes component identity metadata', () async {
    components.add(componentWithIdentityMetadata);
    await service.init();

    expect(
      await service.findById(' ORG.VIDEOLAN.VLC '),
      componentWithIdentityMetadata,
    );
    expect(
      await service.findByDesktopId(' VLC.DESKTOP '),
      componentWithIdentityMetadata,
    );
    expect(
      await service.findByAlias(' VLC-LEGACY.DESKTOP '),
      componentWithIdentityMetadata,
    );
    expect(
      await service.findByPackageName(' VLC '),
      componentWithIdentityMetadata,
    );
  });

  test('selects duplicate index entries deterministically', () async {
    const duplicate = AppstreamComponent(
      id: 'org.videolan.vlc',
      type: AppstreamComponentType.desktopApplication,
      package: 'z-vlc',
      name: {'C': 'VLC duplicate'},
      summary: {},
    );
    components.addAll([duplicate, componentWithIdentityMetadata]);
    await service.init();

    expect(
      await service.findById('org.videolan.vlc'),
      componentWithIdentityMetadata,
    );
  });

  test('reload rebuilds the indices', () async {
    components.add(component1);
    await service.init();
    expect(await service.findByPackageName('0ad'), component1);

    components
      ..clear()
      ..add(component2);
    await service.reload();

    expect(await service.findByPackageName('0ad'), isNull);
    expect(await service.findByPackageName('QBrew'), component2);
    verify(pool.load()).called(2);
  });

  test('serves every lookup from a pool loaded from catalog files', () async {
    final tempDir = await Directory.systemTemp.createTemp('appstream_service');
    addTearDown(() => tempDir.delete(recursive: true));
    final yamlDir = Directory('${tempDir.path}/swcatalog/yaml');
    await yamlDir.create(recursive: true);

    String entry(String id, String package, String name) =>
        '---\nType: desktop-application\nID: $id\nPackage: $package\n'
        'Name:\n  C: $name\nSummary:\n  C: About $name\n'
        'Launchable:\n  desktop-id:\n  - $id.desktop\n';
    const header = '---\nFile: DEP-11\nVersion: "0.12"\nOrigin: test\n';
    // The preferred duplicate comes second, in a file of its own.
    await File('${yamlDir.path}/a.yml').writeAsString(
      header +
          entry('org.example.One', 'z-one', 'One duplicate') +
          entry('org.example.Two', 'two', 'Second'),
    );
    await File('${yamlDir.path}/b.yml').writeAsString(
      header +
          entry('org.example.One', 'one', 'One') +
          entry('org.example.Three', 'three', 'Third'),
    );
    service = AppstreamService(
      pool: AppstreamPool(catalogDirPrefixes: [tempDir.path]),
    );
    await service.init();

    final two = await service.findById('org.example.two');
    expect(two!.getLocalizedName(), 'Second');
    expect(identical(await service.findById('org.example.Two'), two), isTrue);
    expect((await service.findById('org.example.One'))!.package, 'one');
    expect(
      (await service.findByDesktopId('org.example.Three.desktop'))!.package,
      'three',
    );
    expect((await service.findByPackageName('three'))!.id, 'org.example.Three');
    expect(service.getComponentsByPackage()['two'], same(two));
    expect((await service.search('third')).single.package, 'three');
    expect(service.getFromId('org.example.Three').package, 'three');
  });
}
