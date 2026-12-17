import 'dart:async';

import 'package:app_center/apps/app_details_entry.dart';
import 'package:app_center/deb/deb_model.dart';
import 'package:app_center/mapping/mapping.dart';
import 'package:app_center/packagekit/packagekit.dart';
import 'package:app_center/snapd/snap_data.dart';
import 'package:app_center/system_kind/system_kind.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:ubuntu_service/ubuntu_service.dart';

import 'test_utils.dart';

class _FakeAdapter implements PackageFormatAdapter {
  _FakeAdapter(this.format, this.descriptors, {this.fail = false});

  @override
  final PackageFormat format;
  final List<PackageSourceDescriptor> descriptors;
  final bool fail;
  int lookups = 0;

  PackageSourceDescriptor? _find(bool Function(PackageSourceDescriptor) test) {
    lookups++;
    if (fail) throw Exception('lookup failed');
    for (final descriptor in descriptors) {
      if (test(descriptor)) return descriptor;
    }
    return null;
  }

  @override
  Future<void> initialize() async {}

  @override
  Future<PackageSourceDescriptor?> findByCommonId(String commonId) async =>
      _find((d) => d.commonIds.contains(commonId));

  @override
  Future<PackageSourceDescriptor?> findByDesktopId(String desktopId) async =>
      _find((d) => d.desktopId == desktopId);

  @override
  Future<PackageSourceDescriptor?> findByAlias(String alias) async =>
      _find((d) => d.aliases.contains(alias));

  @override
  Future<PackageSourceDescriptor?> findByPackageName(String name) async =>
      _find((d) => d.packageName == name);

  @override
  Future<PackageRuntimeState> getRuntimeState(String packageId) async =>
      const PackageRuntimeState(isInstalled: false);
}

class _FakeDebAdapter extends _FakeAdapter implements DebPackageAdapter {
  _FakeDebAdapter(List<PackageSourceDescriptor> descriptors)
    : super(PackageFormat.deb, descriptors);
}

class _PendingResolver extends AppDetailsIdentityResolver {
  _PendingResolver(this.result)
    : super(
        snapAdapter: _FakeAdapter(PackageFormat.snap, const []),
        debAdapter: _FakeAdapter(PackageFormat.deb, const []),
        mappingService: PackageMappingService(adapters: const []),
      );

  final Future<ResolvedAppIdentity> result;

  @override
  Future<ResolvedAppIdentity> resolve(AppDetailsEntry entry) => result;
}

const _snapDescriptor = PackageSourceDescriptor(
  format: PackageFormat.snap,
  packageId: 'testsnap',
  packageName: 'testsnap',
  commonIds: ['org.test.app'],
  isDesktopApplication: true,
);

const _debDescriptor = PackageSourceDescriptor(
  format: PackageFormat.deb,
  packageId: 'test-app',
  packageName: 'test-app',
  commonIds: ['org.test.app'],
  isDesktopApplication: true,
);

AppDetailsIdentityResolver _resolver({
  List<PackageSourceDescriptor> snaps = const [_snapDescriptor],
  List<PackageSourceDescriptor> debs = const [_debDescriptor],
  bool snapFails = false,
  bool debFails = false,
  _FakeAdapter? snapAdapter,
}) {
  snapAdapter ??= _FakeAdapter(
    PackageFormat.snap,
    snaps,
    fail: snapFails,
  );
  final debAdapter = _FakeAdapter(PackageFormat.deb, debs, fail: debFails);
  return AppDetailsIdentityResolver(
    snapAdapter: snapAdapter,
    debAdapter: debAdapter,
    mappingService: PackageMappingService(adapters: [snapAdapter, debAdapter]),
  );
}

void main() {
  tearDown(resetAllServices);

  group('entry', () {
    setUp(() => registerMockSystemKind(SystemKind.classic));

    test('converts legacy data to typed references', () {
      final snapData = SnapData(
        name: 'testsnap',
        localSnap: null,
        storeSnap: createSnap(name: 'testsnap'),
      );
      final subscription = const Stream<PackageKitServiceError>.empty().listen(
        null,
      );
      addTearDown(subscription.cancel);
      final debData = DebData(
        id: 'org.test.app',
        component: createAppstreamComponent(id: 'org.test.app'),
        hasUpdate: false,
        errorStream: subscription,
      );

      expect(
        AppDetailsEntry.fromSnapData(snapData),
        const AppDetailsEntry.snap('testsnap'),
      );
      expect(
        AppDetailsEntry.fromDebData(debData),
        const AppDetailsEntry.debComponent('org.test.app'),
      );
    });

    test('rejects empty identifiers', () async {
      expect(const AppDetailsEntry.snap(' ').isValid, isFalse);
      expect(const AppDetailsEntry.debComponent('').isValid, isFalse);
      expect(
        const AppDetailsEntry.identity(
          UnifiedAppIdentity(
            unifiedId: 'x',
            appStreamId: 'x',
            sources: [
              PackageSourceDescriptor(
                format: PackageFormat.deb,
                packageId: 'x',
              ),
            ],
          ),
        ).isValid,
        isFalse,
      );
      await expectLater(
        _resolver().resolve(const AppDetailsEntry.snap('')),
        throwsA(isA<InvalidAppDetailsEntry>()),
      );
    });
  });

  group('source key', () {
    test('uses each backend namespace', () {
      expect(SourceKey.fromDescriptor(_snapDescriptor), testSnapKey);
      expect(SourceKey.fromDescriptor(_debDescriptor), testDebKey);
      expect(
        SourceKey.fromDescriptor(
          const PackageSourceDescriptor(
            format: PackageFormat.deb,
            packageId: 'test-app',
          ),
        ),
        isNull,
      );
      expect(
        const AppDetailsEntry.debComponent('org.test.app').sourceKey,
        testDebKey,
      );
    });
  });

  group('resolution', () {
    test('snap entry finds its deb counterpart', () async {
      final resolved = await _resolver().resolve(
        const AppDetailsEntry.snap('testsnap'),
      );
      expect(resolved.discoveryFailed, isFalse);
      expect(resolved.sourceKeys, [testSnapKey, testDebKey]);
    });

    test(
      'entries from either format deduplicate to the same sources',
      () async {
        final resolver = _resolver();
        final fromSnap = await resolver.resolve(
          const AppDetailsEntry.snap('testsnap'),
        );
        final fromDeb = await resolver.resolve(
          const AppDetailsEntry.debComponent('org.test.app'),
        );
        expect(fromSnap.sourceKeys, fromDeb.sourceKeys);
        expect(fromSnap.identity.unifiedId, fromDeb.identity.unifiedId);
      },
    );

    test('identity entries are used as given', () async {
      final identity = createResolvedIdentity().identity;
      final resolved = await _resolver().resolve(
        AppDetailsEntry.identity(identity),
      );
      expect(resolved.identity, identity);
    });

    test('confirmed no-match yields a deterministic single source', () async {
      final resolver = _resolver(debs: const []);
      final first = await resolver.resolve(
        const AppDetailsEntry.snap('testsnap'),
      );
      final second = await resolver.resolve(
        const AppDetailsEntry.snap('testsnap'),
      );
      expect(first.discoveryFailed, isFalse);
      expect(first.sourceKeys, [testSnapKey]);
      expect(first.identity, second.identity);
      expect(first.identity.appStreamId, 'org.test.app');
    });

    test('unknown snap falls back to the typed name', () async {
      final resolved = await _resolver(snaps: const []).resolve(
        const AppDetailsEntry.snap('local-only'),
      );
      expect(resolved.sourceKeys, [
        const SourceKey(format: PackageFormat.snap, id: 'local-only'),
      ]);
    });

    test('lookup failure is not a confirmed no-match', () async {
      final resolved = await _resolver(snapFails: true).resolve(
        const AppDetailsEntry.snap('testsnap'),
      );
      expect(resolved.discoveryFailed, isTrue);
      expect(resolved.sourceKeys, [testSnapKey]);
    });

    test('counterpart lookup failure keeps the known source', () async {
      final resolved = await _resolver(debFails: true).resolve(
        const AppDetailsEntry.snap('testsnap'),
      );
      expect(resolved.discoveryFailed, isTrue);
      expect(resolved.sourceKeys, [testSnapKey]);
    });

    test('deb entry keeps its component ID as key', () async {
      final resolved = await _resolver(
        debs: [
          _debDescriptor.copyWith(commonIds: ['org.test.other']),
        ],
        snaps: const [],
      ).resolve(const AppDetailsEntry.debComponent('org.test.other'));
      expect(resolved.sourceKeys, [
        const SourceKey(format: PackageFormat.deb, id: 'org.test.other'),
      ]);
    });
  });

  test('provider resolves through the injected resolver', () async {
    final container = createContainer(
      overrides: [
        appDetailsIdentityResolverProvider.overrideWithValue(_resolver()),
      ],
    );
    final resolved = await container.read(
      appDetailsIdentityProvider(const AppDetailsEntry.snap('testsnap')).future,
    );
    expect(resolved.sourceKeys, [testSnapKey, testDebKey]);
  });

  group('provider on each system kind', () {
    late _FakeDebAdapter debs;

    setUp(() {
      final snapd = registerMockSnapdService();
      when(
        snapd.find(name: anyNamed('name'), scope: anyNamed('scope')),
      ).thenAnswer(
        (_) async => [
          createSnap(name: 'testsnap', commonIds: ['org.test.app']),
        ],
      );
      debs = _FakeDebAdapter([_debDescriptor]);
      registerMockService<DebPackageAdapter>(debs);
    });

    Future<ResolvedAppIdentity> resolve(AppDetailsEntry entry) =>
        createContainer()
            .read(appDetailsIdentityResolverProvider)
            .resolve(entry);

    test('classic finds the deb counterpart', () async {
      registerMockSystemKind(SystemKind.classic);
      final resolved = await resolve(const AppDetailsEntry.snap('testsnap'));
      expect(resolved.sourceKeys, [testSnapKey, testDebKey]);
    });

    test('core resolves a snap without its deb counterpart', () async {
      registerMockSystemKind(SystemKind.core);
      final resolved = await resolve(const AppDetailsEntry.snap('testsnap'));
      expect(resolved.discoveryFailed, isFalse);
      expect(resolved.sourceKeys, [testSnapKey]);
      expect(resolved.identity.sources.map((s) => s.format), [
        PackageFormat.snap,
      ]);
      expect(debs.lookups, 0);
    });

    test('core drops deb sources from given identities', () async {
      registerMockSystemKind(SystemKind.core);
      final resolved = await resolve(
        AppDetailsEntry.identity(createResolvedIdentity().identity),
      );
      expect(resolved.sourceKeys, [testSnapKey]);
    });

    test('core finds no app for a deb entry', () async {
      registerMockSystemKind(SystemKind.core);
      await expectLater(
        resolve(const AppDetailsEntry.debComponent('org.test.app')),
        throwsA(isA<AppNotFound>()),
      );
      expect(debs.lookups, 0);
    });
  });

  group('known identities', () {
    const entry = AppDetailsEntry.snap('testsnap');

    Future<void> open(ProviderContainer container) async {
      final subscription = container.listen(
        appDetailsIdentityProvider(entry),
        (_, _) {},
      );
      await container.read(appDetailsIdentityProvider(entry).future);
      subscription.close();
      await settle();
    }

    test('looks up again on every open', () async {
      final snaps = _FakeAdapter(PackageFormat.snap, [_snapDescriptor]);
      final container = createContainer(
        overrides: [
          appDetailsIdentityResolverProvider.overrideWithValue(
            _resolver(snapAdapter: snaps),
          ),
        ],
      );

      await open(container);
      final lookups = snaps.lookups;
      await open(container);

      expect(snaps.lookups, greaterThan(lookups));
    });

    test('shares a lookup with the other format', () async {
      final container = createContainer(
        overrides: [
          appDetailsIdentityResolverProvider.overrideWithValue(_resolver()),
        ],
      );

      await open(container);
      final known = container.read(knownAppIdentitiesProvider);
      expect(known[testSnapKey]?.sourceKeys, [testSnapKey, testDebKey]);
      expect(known[testDebKey], known[testSnapKey]);
    });

    test('does not share failed lookups', () async {
      final container = createContainer(
        overrides: [
          appDetailsIdentityResolverProvider.overrideWithValue(
            _resolver(debFails: true),
          ),
        ],
      );

      await open(container);
      expect(container.read(knownAppIdentitiesProvider), isEmpty);
    });

    test('ignores lookups abandoned before they finish', () async {
      final lookup = Completer<ResolvedAppIdentity>();
      final container = createContainer(
        overrides: [
          appDetailsIdentityResolverProvider.overrideWithValue(
            _PendingResolver(lookup.future),
          ),
        ],
      );
      container.listen(appDetailsIdentityProvider(entry), (_, _) {}).close();
      await settle();

      lookup.complete(createResolvedIdentity());
      await settle();
      expect(container.read(knownAppIdentitiesProvider), isEmpty);
    });
  });
}
