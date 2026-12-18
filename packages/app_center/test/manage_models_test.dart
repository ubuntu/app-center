import 'dart:async';

import 'package:app_center/appstream/appstream_utils.dart';
import 'package:app_center/manage/app_providers.dart';
import 'package:app_center/manage/local_deb_providers.dart';
import 'package:app_center/manage/local_deb_updates_model.dart';
import 'package:app_center/manage/local_snap_providers.dart';
import 'package:app_center/manage/manage_app_data.dart';
import 'package:app_center/manage/snap_updates_model.dart';
import 'package:app_center/manage/third_party_deb_providers.dart';
import 'package:app_center/packagekit/packagekit.dart';
import 'package:appstream/appstream.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:packagekit/packagekit.dart';
import 'package:snapd/snapd.dart';
import 'package:ubuntu_service/ubuntu_service.dart';

import 'test_utils.dart';
import 'test_utils.mocks.dart';

void main() {
  test('no updates available', () async {
    registerMockSnapdService(
      installedSnaps: [
        createSnap(name: 'firefox'),
        createSnap(name: 'thunderbird'),
      ],
    );
    final container = createContainer();
    container.read(showLocalSystemAppsProvider.notifier).state = true;
    final nonRefreshableSnaps = await container.read(
      filteredLocalSnapsProvider.future,
    );
    final refreshableSnaps = await container.read(
      snapUpdatesModelProvider.future,
    );

    expect(
      nonRefreshableSnaps,
      equals(
        SnapListState(
          snaps: [
            createSnap(name: 'firefox'),
            createSnap(name: 'thunderbird'),
          ],
        ),
      ),
    );
    expect(refreshableSnaps.isEmpty, isTrue);
  });

  test('update available', () async {
    registerMockSnapdService(
      installedSnaps: [
        createSnap(name: 'firefox'),
        createSnap(name: 'thunderbird'),
      ],
      refreshableSnaps: [
        createSnap(name: 'firefox'),
      ],
    );
    final container = createContainer();
    container.read(showLocalSystemAppsProvider.notifier).state = true;
    final nonRefreshableSnaps = await container.read(
      filteredLocalSnapsProvider.future,
    );
    final refreshableSnaps = await container.read(
      snapUpdatesModelProvider.future,
    );

    expect(
      nonRefreshableSnaps,
      equals(
        SnapListState(snaps: [createSnap(name: 'thunderbird')]),
      ),
    );
    expect(
      refreshableSnaps,
      equals(
        SnapListState(snaps: [createSnap(name: 'firefox')]),
      ),
    );
  });

  group('localDebs provider', () {
    tearDown(resetAllServices);

    test('returns installed debs from appstream components', () async {
      createMockAppstreamService(
        components: [
          gimpComponent(),
          createAppstreamComponent(
            id: 'inkscape',
            name: 'Inkscape',
            packageName: 'inkscape',
          ),
        ],
      );
      createMockPackageKitService(
        installedPackages: [
          gimpPackage,
          const PackageKitPackageEvent(
            info: PackageKitInfo.installed,
            packageId: PackageKitPackageId(name: 'inkscape', version: '1.2'),
            summary: 'Vector Graphics Editor',
          ),
        ],
        packageDetailsMany: {
          'gimp': PackageKitDetailsEvent(
            packageId: const PackageKitPackageId(name: 'gimp', version: '2.10'),
            size: 50000,
          ),
          'inkscape': PackageKitDetailsEvent(
            packageId: const PackageKitPackageId(
              name: 'inkscape',
              version: '1.2',
            ),
            size: 30000,
          ),
        },
      );

      final container = createContainer();
      final debs = await container.read(localDebsProvider.future);

      expect(debs, hasLength(2));
      expect(debs.map((d) => d.id), containsAll(['gimp', 'inkscape']));

      final gimp = debs.firstWhere((d) => d.id == 'gimp');
      expect(gimp.component?.getLocalizedName(), equals('GIMP'));
      expect(gimp.packageInfo.packageId.version, equals('2.10'));
      expect(gimp.details?.size, equals(50000));
    });

    test('skips packages without appstream entries', () async {
      createMockAppstreamService(
        components: [gimpComponent()],
      );
      createMockPackageKitService(
        installedPackages: [
          gimpPackage,
          const PackageKitPackageEvent(
            info: PackageKitInfo.installed,
            packageId: PackageKitPackageId(name: 'system-pkg', version: '1.0'),
            summary: 'System Package',
          ),
        ],
      );

      final container = createContainer();
      final debs = await container.read(localDebsProvider.future);

      expect(debs, hasLength(1));
      expect(debs.first.id, equals('gimp'));
    });

    test('includes update info when available', () async {
      createMockAppstreamService(
        components: [gimpComponent()],
      );
      createMockPackageKitService(
        installedPackages: [
          gimpPackage,
        ],
        availableUpdates: [
          const PackageKitPackageEvent(
            info: PackageKitInfo.available,
            packageId: PackageKitPackageId(name: 'gimp', version: '2.11'),
            summary: 'GIMP update',
          ),
        ],
      );

      final container = createContainer();
      final debs = await container.read(localDebsProvider.future);

      expect(debs, hasLength(1));
      expect(debs.first.hasUpdate, isTrue);
      expect(debs.first.updateVersion, equals('2.11'));
    });

    test('lists only snaps when PackageKit is unavailable', () async {
      createMockAppstreamService();
      final packageKit = createMockPackageKitService(available: false);
      registerMockSnapdService(installedSnaps: [createSnap(name: 'firefox')]);

      final container = createContainer();
      container.read(showLocalSystemAppsProvider.notifier).state = true;
      container.listen(installedAppsProvider, (_, _) {});
      await pumpEventQueue();
      final apps = await container.read(installedAppsProvider.future);
      await container
          .read(localDebUpdatesModelProvider.notifier)
          .silentUpdatesCheck();

      expect(apps.single, isA<ManageSnapData>());
      verifyNever(packageKit.getInstalledPackages());
      verifyNever(packageKit.getUpdates());
    });
  });

  group('third-party debs', () {
    tearDown(resetAllServices);

    test('lists manually installed packages with a desktop entry', () async {
      createMockAppstreamService(
        components: [gimpComponent()],
      );
      createMockPackageKitService(
        installedPackages: [
          chromePackage,
          const PackageKitPackageEvent(
            info: PackageKitInfo.installed,
            packageId: PackageKitPackageId(
              name: 'apport-gtk',
              version: '2.0',
              data: 'auto:ubuntu-resolute-main',
            ),
            summary: 'Dependency with a desktop file',
          ),
          const PackageKitPackageEvent(
            info: PackageKitInfo.installed,
            packageId: PackageKitPackageId(
              name: 'tailscale',
              version: '1.0',
              data: 'manual:local',
            ),
            summary: 'No desktop file',
          ),
          const PackageKitPackageEvent(
            info: PackageKitInfo.installed,
            packageId: PackageKitPackageId(
              name: 'ac-test-app',
              version: '1.0',
              data: 'manual:local',
            ),
            summary: 'Installed from a local file',
          ),
          const PackageKitPackageEvent(
            info: PackageKitInfo.installed,
            packageId: PackageKitPackageId(
              name: 'gnome-authenticator',
              version: '4.0',
              data: 'manual:ubuntu-resolute-universe',
            ),
            summary: 'Manually installed from the Ubuntu archive',
          ),
        ],
        packageFiles: {
          'google-chrome-stable': [
            '/opt/google/chrome/chrome',
            '/usr/share/applications/google-chrome.desktop',
          ],
          'apport-gtk': ['/usr/share/applications/apport-gtk.desktop'],
          'tailscale': ['/usr/sbin/tailscaled'],
          'ac-test-app': ['/usr/share/applications/ac-test-app.desktop'],
          'gnome-authenticator': [
            '/usr/share/applications/com.belmoussaoui.Authenticator.desktop',
          ],
        },
      );

      final container = createContainer();
      final debs = await readThirdPartyDebs(container);

      expect(debs.map((d) => d.id), ['google-chrome-stable', 'ac-test-app']);
      final chrome = ManageAppData.localDeb(debInfo: debs.first);
      expect(chrome.isLaunchable, isTrue);
      expect(chrome.name, 'google-chrome-stable');
      expect(await container.read(localDebsProvider.future), isEmpty);
    });

    test('merge into the installed list once their files are listed', () async {
      registerMockSnapdService(
        installedSnaps: [
          createSnap(
            name: 'firefox',
            title: 'Firefox',
            apps: [const SnapApp(name: 'firefox')],
          ),
        ],
      );
      createMockAppstreamService(components: [gimpComponent()]);
      final packageKit = createMockPackageKitService(
        installedPackages: [gimpPackage, chromePackage],
      );
      final files = Completer<Map<String, List<String>>>();
      when(packageKit.getFiles(any)).thenAnswer((_) => files.future);
      final container = createContainer(
        overrides: [showLocalSystemAppsProvider.overrideWith((ref) => true)],
      );
      container.listen(installedAppsProvider, (_, _) {});
      Future<List<String>> installedNames() async => [
        for (final app in await container.read(installedAppsProvider.future))
          app.name,
      ];

      // The regular lists load while the file lookup is still running.
      expect(await installedNames(), unorderedEquals(['Firefox', 'GIMP']));

      // The third-party deb joins the same list once discovered.
      files.complete(chromeFiles);
      await pumpEventQueue();
      expect(
        await installedNames(),
        unorderedEquals(['Firefox', 'GIMP', 'google-chrome-stable']),
      );
    });

    test('are left out when listing files fails', () async {
      registerMockSnapdService(installedSnaps: []);
      createMockAppstreamService(components: [gimpComponent()]);
      final packageKit = createMockPackageKitService(
        installedPackages: [gimpPackage, chromePackage],
      );
      when(
        packageKit.getFiles(any),
      ).thenAnswer((_) async => throw Exception('GetFiles failed'));
      final container = createContainer();
      container.listen(installedAppsProvider, (_, _) {});

      expect(await readThirdPartyDebs(container), isEmpty);
      final installed = await container.read(installedAppsProvider.future);
      expect(installed.map((a) => a.name), ['GIMP']);
    });

    test('list files after the regular list has its details', () async {
      createMockAppstreamService(components: [gimpComponent()]);
      final packageKit = createMockPackageKitService(
        installedPackages: [gimpPackage, chromePackage],
        packageFiles: chromeFiles,
      );

      await readThirdPartyDebs(createContainer());

      verifyInOrder([
        packageKit.getDetails([gimpPackage.packageId]),
        packageKit.getFiles([chromeId]),
        packageKit.getDetails([chromeId]),
      ]);
    });

    test('lists files only for new or changed packages', () async {
      PackageKitPackageId id(String name, String version) =>
          PackageKitPackageId(
            name: name,
            version: version,
            data: 'manual:local',
          );
      PackageKitPackageEvent installed(PackageKitPackageId id) =>
          PackageKitPackageEvent(
            info: PackageKitInfo.installed,
            packageId: id,
            summary: id.name,
          );
      createMockAppstreamService();
      final packageKit = createMockPackageKitService(
        installedPackages: [
          installed(id('chrome', '1')),
          installed(id('slack', '1')),
        ],
        packageFiles: {
          'chrome': ['/usr/share/applications/chrome.desktop'],
          'slack': ['/usr/bin/slack'],
        },
      );
      final container = createContainer();

      await readThirdPartyDebs(container);
      expect(verify(packageKit.getFiles(captureAny)).captured.single, [
        id('chrome', '1'),
        id('slack', '1'),
      ]);

      container.invalidate(installedPackagesProvider);
      await readThirdPartyDebs(container);
      verifyNever(packageKit.getFiles(any));

      when(packageKit.getInstalledPackages()).thenAnswer(
        (_) async => [
          installed(id('chrome', '2')),
          installed(id('slack', '1')),
        ],
      );
      container.invalidate(installedPackagesProvider);
      final debs = await readThirdPartyDebs(container);
      expect(verify(packageKit.getFiles(captureAny)).captured.single, [
        id('chrome', '2'),
      ]);
      expect(debs.map((d) => d.packageInfo.packageId), [id('chrome', '2')]);
    });

    test('stay out of the Updates section', () async {
      registerMockSnapdService(installedSnaps: []);
      createMockAppstreamService();
      createMockPackageKitService(
        installedPackages: [chromePackage],
        packageFiles: chromeFiles,
        availableUpdates: [chromeUpdate],
      );
      final container = createContainer();
      container.listen(localDebUpdatesModelProvider, (_, _) {});

      final debs = await readThirdPartyDebs(container);
      await container
          .read(localDebUpdatesModelProvider.notifier)
          .silentUpdatesCheck();

      expect(debs.single.hasUpdate, isFalse);
      expect(container.read(localDebUpdatesModelProvider).value, isEmpty);
    });

    test('removing a merged deb shows its progress and drops it', () async {
      registerMockSnapdService(installedSnaps: []);
      createMockAppstreamService();
      final removal = Completer<void>();
      final packageKit = createMockPackageKitService(
        installedPackages: [chromePackage],
        packageFiles: chromeFiles,
        transactionId: 7,
        waitTransaction: removal.future,
      );
      final emitMutation = stubMutationEvents(packageKit);
      // The third-party provider mirrors the discovery chain: it lists the
      // package until the removal ends with the package gone.
      var thirdParty = <LocalDebInfo>[
        LocalDebInfo(id: 'google-chrome-stable', packageInfo: chromePackage),
      ];
      final container = createContainer(
        overrides: [
          thirdPartyDebsProvider.overrideWith((ref) async => thirdParty),
        ],
      );
      container.listen(installedAppsProvider, (_, _) {});
      await container.read(installedAppsProvider.future);
      // The merged third-party list arrives just after the initial build.
      await pumpEventQueue();
      var installed = await container.read(installedAppsProvider.future);
      expect(installed.map((a) => a.name), ['google-chrome-stable']);

      when(packageKit.activeMutations).thenReturn([removalOf(chromePackage)]);
      final remove = container
          .read(installedAppsProvider.notifier)
          .removeDeb('google-chrome-stable');
      emitMutation(removalOf(chromePackage));
      await pumpEventQueue();

      installed = await container.read(installedAppsProvider.future);
      final chrome = installed.whereType<ManageDebData>().single.debInfo;
      expect(chrome.activeTransactionId, 7);
      expect(chrome.activeTransactionKind, PackageKitMutationKind.remove);
      verify(packageKit.remove(chromeId, allowDeps: true)).called(1);

      when(packageKit.activeMutations).thenReturn([]);
      when(packageKit.getInstalledPackages()).thenAnswer((_) async => []);
      thirdParty = [];
      // Mirror the discovery chain dropping the package: the third-party
      // provider re-runs and merges nothing into the installed list.
      container.invalidate(thirdPartyDebsProvider);
      removal.complete();
      emitMutation(
        removalOf(chromePackage, PackageKitMutationOutcome.success),
      );
      await remove;
      await pumpEventQueue();

      installed = await container.read(installedAppsProvider.future);
      expect(installed, isEmpty);
    });

    test('a cancelled removal clears the transaction state', () async {
      registerMockSnapdService(installedSnaps: []);
      createMockAppstreamService();
      final packageKit = createMockPackageKitService(
        installedPackages: [chromePackage],
        packageFiles: chromeFiles,
      );
      when(packageKit.waitTransaction(any)).thenAnswer(
        (_) async => throw PackageKitTransactionCancelled('cancelled'),
      );
      final container = createContainer(
        overrides: [
          thirdPartyDebsProvider.overrideWith(
            (ref) async => [
              LocalDebInfo(
                id: 'google-chrome-stable',
                packageInfo: chromePackage,
              ),
            ],
          ),
        ],
      );
      container.listen(installedAppsProvider, (_, _) {});
      await container.read(installedAppsProvider.future);
      // The merged third-party list arrives just after the initial build.
      await pumpEventQueue();

      await container
          .read(installedAppsProvider.notifier)
          .removeDeb('google-chrome-stable');

      final installed = await container.read(installedAppsProvider.future);
      final chrome = installed.whereType<ManageDebData>().single.debInfo;
      expect(chrome.activeTransactionId, isNull);
    });

    test('a failed removal reports the PackageKit error', () async {
      registerMockSnapdService(installedSnaps: []);
      createMockAppstreamService(
        components: [
          gimpComponent(),
          createAppstreamComponent(
            id: 'inkscape',
            name: 'Inkscape',
            packageName: 'inkscape',
          ),
        ],
      );
      const inkscapePackage = PackageKitPackageEvent(
        info: PackageKitInfo.installed,
        packageId: PackageKitPackageId(name: 'inkscape', version: '1.2'),
        summary: 'Vector Graphics Editor',
      );
      final packageKit = createMockPackageKitService(
        installedPackages: [gimpPackage, inkscapePackage],
      );
      var removals = 0;
      when(packageKit.remove(any, allowDeps: anyNamed('allowDeps'))).thenAnswer(
        (_) async => 7 + removals++,
      );
      when(packageKit.waitTransaction(any)).thenAnswer(
        (_) async => throw PackageKitTransactionError('removal failed'),
      );
      // What PackageKit reported is more useful than the generic exit message.
      const failure = PackageKitServiceError(
        code: PackageKitError.internalError,
        details: 'The package could not be removed',
      );
      when(packageKit.lastErrorFor(7)).thenReturn(failure);
      // ignore: close_sinks
      final errors = registerMockErrorStreamControllerService();
      final container = createContainer(
        overrides: [showLocalSystemAppsProvider.overrideWith((ref) => true)],
      );
      container.listen(installedAppsProvider, (_, _) {});
      await container.read(installedAppsProvider.future);

      await container.read(installedAppsProvider.notifier).removeDeb('gimp');
      verify(errors.add(failure)).called(1);

      // Without an error from PackageKit the thrown one is reported as is.
      await container
          .read(installedAppsProvider.notifier)
          .removeDeb('inkscape');
      verify(errors.add(isA<PackageKitTransactionError>())).called(1);
    });

    test('a removal that cannot start reports an error', () async {
      registerMockSnapdService(installedSnaps: []);
      createMockAppstreamService(components: [gimpComponent()]);
      final packageKit = createMockPackageKitService(
        installedPackages: [gimpPackage],
      );
      when(
        packageKit.remove(any, allowDeps: anyNamed('allowDeps')),
      ).thenAnswer((_) async => throw Exception('PackageKit is not available'));
      // ignore: close_sinks
      final errors = registerMockErrorStreamControllerService();
      final container = createContainer(
        overrides: [showLocalSystemAppsProvider.overrideWith((ref) => true)],
      );
      container.listen(installedAppsProvider, (_, _) {});
      await container.read(installedAppsProvider.future);

      await container.read(installedAppsProvider.notifier).removeDeb('gimp');

      final reported = verify(errors.add(captureAny)).captured.single;
      expect(reported, isA<PackageKitServiceError>());
      expect(
        (reported as PackageKitServiceError).details,
        contains('not available'),
      );
    });

    test('disposing mid-load cancels the transaction subscription', () async {
      createMockAppstreamService();
      final packageKit = createMockPackageKitService(
        installedPackages: [chromePackage],
      );
      final mutations = StreamController<PackageKitMutation>.broadcast();
      addTearDown(mutations.close);
      when(packageKit.mutationEvents).thenAnswer((_) => mutations.stream);
      final discovery = Completer<List<LocalDebInfo>>();
      final container = createContainer(
        overrides: [
          thirdPartyDebPackagesProvider.overrideWith((ref) => discovery.future),
        ],
      );
      container.listen(thirdPartyDebsProvider, (_, _) {});
      await pumpEventQueue();
      expect(mutations.hasListener, isTrue);

      // Leaving Manage while the third-party debs are still being discovered.
      container.dispose();
      discovery.complete([]);
      await pumpEventQueue();

      expect(mutations.hasListener, isFalse);
      // A transaction ending later must be ignored rather than throw.
      mutations.add(
        removalOf(chromePackage, PackageKitMutationOutcome.success),
      );
      await pumpEventQueue();
    });

    test('a removal mid-batch drops the deb from the installed list', () async {
      registerMockSnapdService(installedSnaps: []);
      createMockAppstreamService(components: [gimpComponent()]);
      final packageKit = createMockPackageKitService(
        packageFiles: chromeFiles,
        availableUpdates: [
          const PackageKitPackageEvent(
            info: PackageKitInfo.available,
            packageId: PackageKitPackageId(name: 'gimp', version: '2.11'),
            summary: 'GIMP update',
          ),
        ],
      );
      // The removal takes the package out of the installed set.
      var installed = [gimpPackage, chromePackage];
      when(
        packageKit.getInstalledPackages(),
      ).thenAnswer((_) async => installed);
      final emitMutation = stubMutationEvents(packageKit);
      final container = createContainer(
        overrides: [showLocalSystemAppsProvider.overrideWith((ref) => true)],
      );
      container.listen(installedAppsProvider, (_, _) {});
      await container.read(installedAppsProvider.future);
      // The merged third-party list arrives just after the initial build.
      await pumpEventQueue();
      expect(
        (await container.read(installedAppsProvider.future)).map((a) => a.name),
        ['google-chrome-stable'],
      );

      // "Update all" is running when the deb is removed from another tile.
      container.read(currentlyUpdatingAllDebsProvider.notifier).state = [
        'gimp',
      ];
      installed = [gimpPackage];
      final remove = container
          .read(installedAppsProvider.notifier)
          .removeDeb('google-chrome-stable');
      emitMutation(removalOf(chromePackage, PackageKitMutationOutcome.success));
      await remove;
      await pumpEventQueue();

      expect(await container.read(installedAppsProvider.future), isEmpty);
    });
  });

  group('localDebUpdatesModel provider', () {
    tearDown(resetAllServices);

    test('no updates available when no debs have updates', () async {
      final container = createContainer(
        overrides: [
          localDebsProvider.overrideWith((ref) async => [defaultInstalledDeb]),
        ],
      );
      final updates = await container.read(localDebUpdatesModelProvider.future);
      expect(updates, isEmpty);
    });
  });

  group('appUpdates provider', () {
    tearDown(resetAllServices);

    test('includes both snap and deb updates', () async {
      registerMockSnapdService(
        refreshableSnaps: [createSnap(name: 'firefox', title: 'Firefox')],
        installedSnaps: [createSnap(name: 'firefox', title: 'Firefox')],
      );

      final container = createContainer(
        overrides: [
          localDebsProvider.overrideWith((ref) async => [defaultDebWithUpdate]),
          localDebUpdatesModelProvider.overrideWith(LocalDebUpdatesModel.new),
        ],
      );

      final updates = await container.read(appUpdatesProvider.future);

      expect(updates, hasLength(2));
      expect(updates[0].name, equals('Firefox'));
      expect(updates[0], isA<ManageSnapData>());
      expect(updates[1].name, equals('Inkscape'));
      expect(updates[1], isA<ManageDebData>());
    });
  });

  group('localDebUpdatesModel actions', () {
    tearDown(resetAllServices);

    test('updateAll updates all debs in one transaction', () async {
      registerMockSnapdService(installedSnaps: []);

      final debUpdate2 = createLocalDebInfo(
        id: 'blender',
        name: 'Blender',
        packageName: 'blender',
        version: '3.0',
        updatePackageId: const PackageKitPackageId(
          name: 'blender',
          version: '3.1',
        ),
      );

      final mockPackageKit = createMockPackageKitService();

      final container = createContainer(
        overrides: [
          localDebsProvider.overrideWith(
            (ref) async => [defaultDebWithUpdate, debUpdate2],
          ),
          showLocalSystemAppsProvider.overrideWith((ref) => true),
        ],
      );

      // Initialize installedApps provider (needed for addDebToList)
      await container.read(installedAppsProvider.future);

      // Verify initial state
      var updates = await container.read(localDebUpdatesModelProvider.future);
      expect(updates, hasLength(2));

      // Trigger updateAll
      await container.read(localDebUpdatesModelProvider.notifier).updateAll();

      // One transaction for the whole batch, after a single pre-check.
      verify(mockPackageKit.isTrusted(any)).called(1);
      verify(
        mockPackageKit.updateAllPackages(
          [
            defaultDebWithUpdate.updatePackageId!,
            debUpdate2.updatePackageId!,
          ],
          onlyTrusted: true,
        ),
      ).called(1);
      verifyNever(
        mockPackageKit.update(any, onlyTrusted: anyNamed('onlyTrusted')),
      );

      // Verify list is now empty (both removed after update)
      updates = container.read(localDebUpdatesModelProvider).value!;
      expect(updates, isEmpty);
    });

    test('cancelAll during the trust check stops the batch', () async {
      registerMockSnapdService(installedSnaps: []);

      final mockPackageKit = createMockPackageKitService();
      final check = Completer<bool>();
      when(mockPackageKit.isTrusted(any)).thenAnswer((_) => check.future);
      // ignore: close_sinks
      final errorStream = registerMockErrorStreamControllerService();

      final container = createContainer(
        overrides: [
          localDebsProvider.overrideWith((ref) async => [defaultDebWithUpdate]),
          showLocalSystemAppsProvider.overrideWith((ref) => true),
        ],
      );
      await container.read(installedAppsProvider.future);
      await container.read(localDebUpdatesModelProvider.future);
      final model = container.read(localDebUpdatesModelProvider.notifier);

      final batch = model.updateAll();
      await settle();
      await model.cancelAll();
      check.complete(true);
      await batch;

      verifyNever(
        mockPackageKit.updateAllPackages(
          any,
          onlyTrusted: anyNamed('onlyTrusted'),
        ),
      );
      verifyNever(errorStream.add(any));
      expect(container.read(currentlyUpdatingAllDebsProvider), isEmpty);
    });

    test('cancelling one deb during its trust check keeps it quiet', () async {
      registerMockSnapdService(installedSnaps: []);

      final mockPackageKit = createMockPackageKitService();
      final check = Completer<bool>();
      when(mockPackageKit.isTrusted(any)).thenAnswer((_) => check.future);
      // ignore: close_sinks
      final errorStream = registerMockErrorStreamControllerService();

      final container = createContainer(
        overrides: [
          localDebsProvider.overrideWith((ref) async => [defaultDebWithUpdate]),
        ],
      );
      await container.read(localDebUpdatesModelProvider.future);
      final model = container.read(localDebUpdatesModelProvider.notifier);

      final update = model.updateDeb(defaultDebWithUpdate.id);
      await settle();
      await model.cancelTransaction(defaultDebWithUpdate.id);
      check.complete(true);
      await expectLater(update, throwsA(isA<PackageKitTransactionCancelled>()));

      verifyNever(
        mockPackageKit.update(any, onlyTrusted: anyNamed('onlyTrusted')),
      );
      verifyNever(errorStream.add(any));
    });

    test('a second update during the trust check does nothing', () async {
      registerMockSnapdService(installedSnaps: []);

      final mockPackageKit = createMockPackageKitService();
      final check = Completer<bool>();
      when(mockPackageKit.isTrusted(any)).thenAnswer((_) => check.future);

      final container = createContainer(
        overrides: [
          localDebsProvider.overrideWith((ref) async => [defaultDebWithUpdate]),
          showLocalSystemAppsProvider.overrideWith((ref) => true),
        ],
      );
      await container.read(installedAppsProvider.future);
      await container.read(localDebUpdatesModelProvider.future);
      final model = container.read(localDebUpdatesModelProvider.notifier);

      final first = model.updateDeb(defaultDebWithUpdate.id);
      await settle();
      expect(
        container.read(preparingDebUpdatesProvider),
        {defaultDebWithUpdate.id},
      );
      // The second call must not clear a cancel requested for the first one.
      await model.cancelTransaction(defaultDebWithUpdate.id);
      await model.updateDeb(defaultDebWithUpdate.id);
      check.complete(true);
      await expectLater(first, throwsA(isA<PackageKitTransactionCancelled>()));

      verifyNever(
        mockPackageKit.update(any, onlyTrusted: anyNamed('onlyTrusted')),
      );
      expect(container.read(preparingDebUpdatesProvider), isEmpty);
    });

    test('a second update during the trust check starts only one', () async {
      registerMockSnapdService(installedSnaps: []);

      final mockPackageKit = createMockPackageKitService();
      final check = Completer<bool>();
      when(mockPackageKit.isTrusted(any)).thenAnswer((_) => check.future);

      final container = createContainer(
        overrides: [
          localDebsProvider.overrideWith((ref) async => [defaultDebWithUpdate]),
          showLocalSystemAppsProvider.overrideWith((ref) => true),
        ],
      );
      container.listen(installedAppsProvider, (_, _) {});
      await container.read(installedAppsProvider.future);
      await container.read(localDebUpdatesModelProvider.future);
      final model = container.read(localDebUpdatesModelProvider.notifier);

      final first = model.updateDeb(defaultDebWithUpdate.id);
      await settle();
      await model.updateDeb(defaultDebWithUpdate.id);
      check.complete(true);
      await first;

      verify(
        mockPackageKit.update(any, onlyTrusted: anyNamed('onlyTrusted')),
      ).called(1);
    });

    test('updateAll during a single update does not start another', () async {
      registerMockSnapdService(installedSnaps: []);

      final mockPackageKit = createMockPackageKitService(transactionId: 42);
      final running = Completer<void>();
      when(
        mockPackageKit.waitTransaction(any),
      ).thenAnswer((_) => running.future);

      final container = createContainer(
        overrides: [
          localDebsProvider.overrideWith((ref) async => [defaultDebWithUpdate]),
          showLocalSystemAppsProvider.overrideWith((ref) => true),
        ],
      );
      container.listen(installedAppsProvider, (_, _) {});
      await container.read(installedAppsProvider.future);
      await container.read(localDebUpdatesModelProvider.future);
      final model = container.read(localDebUpdatesModelProvider.notifier);

      final single = model.updateDeb(defaultDebWithUpdate.id);
      await settle();
      expect(
        container
            .read(localDebUpdatesModelProvider)
            .value!
            .single
            .activeTransactionId,
        42,
      );

      await model.updateAll();
      running.complete();
      await single;

      verify(
        mockPackageKit.update(any, onlyTrusted: anyNamed('onlyTrusted')),
      ).called(1);
      verifyNever(mockPackageKit.updateAllPackages(any));
    });

    test(
      'a deb of a preparing batch cannot start or cancel on its own',
      () async {
        registerMockSnapdService(installedSnaps: []);

        final mockPackageKit = createMockPackageKitService();
        final check = Completer<bool>();
        when(mockPackageKit.isTrusted(any)).thenAnswer((_) => check.future);
        // ignore: close_sinks
        final errorStream = registerMockErrorStreamControllerService();

        final container = createContainer(
          overrides: [
            localDebsProvider.overrideWith(
              (ref) async => [defaultDebWithUpdate],
            ),
            showLocalSystemAppsProvider.overrideWith((ref) => true),
          ],
        );
        container.listen(installedAppsProvider, (_, _) {});
        await container.read(installedAppsProvider.future);
        await container.read(localDebUpdatesModelProvider.future);
        final model = container.read(localDebUpdatesModelProvider.notifier);

        final batch = model.updateAll();
        await settle();
        expect(
          container.read(preparingDebUpdatesProvider),
          {defaultDebWithUpdate.id},
        );

        // Updating the deb alone while its batch is preparing does nothing, and
        // cancelling its row cancels the batch.
        await model.updateDeb(defaultDebWithUpdate.id);
        await model.cancelTransaction(defaultDebWithUpdate.id);
        check.complete(true);
        await batch;

        verifyNever(
          mockPackageKit.update(any, onlyTrusted: anyNamed('onlyTrusted')),
        );
        verifyNever(
          mockPackageKit.updateAllPackages(
            any,
            onlyTrusted: anyNamed('onlyTrusted'),
          ),
        );
        verifyNever(errorStream.add(any));
        expect(container.read(preparingDebUpdatesProvider), isEmpty);
      },
    );

    test('updateAll reports errors to error stream', () async {
      registerMockSnapdService(installedSnaps: []);

      final mockPackageKit = createMockPackageKitService();
      when(
        mockPackageKit.updateAllPackages(
          any,
          onlyTrusted: anyNamed('onlyTrusted'),
        ),
      ).thenThrow(Exception('Update failed'));

      // ignore: close_sinks
      final errorStream = registerMockErrorStreamControllerService();

      final container = createContainer(
        overrides: [
          localDebsProvider.overrideWith((ref) async => [defaultDebWithUpdate]),
        ],
      );

      await container.read(localDebUpdatesModelProvider.future);

      // Trigger updateAll which should fail
      await container.read(localDebUpdatesModelProvider.notifier).updateAll();

      // Verify error was reported
      verify(errorStream.add(any)).called(1);
    });

    test('updateDeb does not report cancellation to error stream', () async {
      registerMockSnapdService(installedSnaps: []);

      final mockPackageKit = createMockPackageKitService();
      when(mockPackageKit.waitTransaction(any)).thenAnswer(
        (_) async => throw PackageKitTransactionCancelled(
          'Transaction 0 was cancelled',
        ),
      );

      // ignore: close_sinks
      final errorStream = registerMockErrorStreamControllerService();

      final container = createContainer(
        overrides: [
          localDebsProvider.overrideWith((ref) async => [defaultDebWithUpdate]),
        ],
      );

      await container.read(localDebUpdatesModelProvider.future);

      await expectLater(
        container
            .read(localDebUpdatesModelProvider.notifier)
            .updateDeb(defaultDebWithUpdate.id),
        throwsA(isA<PackageKitTransactionCancelled>()),
      );

      verifyNever(errorStream.add(any));
      final updates = container.read(localDebUpdatesModelProvider).value!;
      expect(updates.first.activeTransactionId, isNull);
    });

    test(
      'updateDeb reports failure to error stream and clears transaction',
      () async {
        registerMockSnapdService(installedSnaps: []);

        final mockPackageKit = createMockPackageKitService();
        when(mockPackageKit.waitTransaction(any)).thenAnswer(
          (_) async => throw PackageKitTransactionError(
            'Transaction 0 exited with exit failed',
          ),
        );

        // ignore: close_sinks
        final errorStream = registerMockErrorStreamControllerService();

        final container = createContainer(
          overrides: [
            localDebsProvider.overrideWith(
              (ref) async => [defaultDebWithUpdate],
            ),
          ],
        );

        await container.read(localDebUpdatesModelProvider.future);

        await container
            .read(localDebUpdatesModelProvider.notifier)
            .updateDeb(defaultDebWithUpdate.id);

        verify(errorStream.add(any)).called(1);
        final updates = container.read(localDebUpdatesModelProvider).value!;
        expect(updates.first.activeTransactionId, isNull);
        expect(updates.first.updatePackageId, isNotNull);
      },
    );

    test('updateAll reports a failed batch once and keeps every deb', () async {
      registerMockSnapdService(installedSnaps: []);

      final debUpdate2 = createLocalDebInfo(
        id: 'blender',
        name: 'Blender',
        packageName: 'blender',
        version: '3.0',
        updatePackageId: const PackageKitPackageId(
          name: 'blender',
          version: '3.1',
        ),
      );

      final mockPackageKit = createMockPackageKitService();
      when(mockPackageKit.waitTransaction(any)).thenAnswer(
        (_) async => throw PackageKitTransactionError(
          'Transaction 0 exited with failed',
        ),
      );

      // ignore: close_sinks
      final errorStream = registerMockErrorStreamControllerService();

      final container = createContainer(
        overrides: [
          localDebsProvider.overrideWith(
            (ref) async => [defaultDebWithUpdate, debUpdate2],
          ),
        ],
      );

      await container.read(installedAppsProvider.future);
      await container.read(localDebUpdatesModelProvider.future);

      await container.read(localDebUpdatesModelProvider.notifier).updateAll();

      verify(
        mockPackageKit.updateAllPackages(any, onlyTrusted: true),
      ).called(1);
      verify(errorStream.add(any)).called(1);

      final updates = container.read(localDebUpdatesModelProvider).value!;
      expect(updates, hasLength(2));
      expect(updates.every((d) => d.activeTransactionId == null), isTrue);
    });

    test('updateAll drops the trusted-only flag for untrusted debs', () async {
      registerMockSnapdService(installedSnaps: []);
      final mockPackageKit = createMockPackageKitService();
      when(mockPackageKit.isTrusted(any)).thenAnswer((_) async => false);

      final container = createContainer(
        overrides: [
          localDebsProvider.overrideWith((ref) async => [defaultDebWithUpdate]),
        ],
      );
      await container.read(installedAppsProvider.future);
      await container.read(localDebUpdatesModelProvider.future);

      await container.read(localDebUpdatesModelProvider.notifier).updateAll();

      verify(
        mockPackageKit.updateAllPackages(any, onlyTrusted: false),
      ).called(1);
    });

    test('cancelling a second batch row does not report an error', () async {
      registerMockSnapdService(installedSnaps: []);

      final mockPackageKit = createMockPackageKitService();
      final transaction = Completer<void>();
      when(
        mockPackageKit.waitTransaction(any),
      ).thenAnswer((_) => transaction.future);

      // ignore: close_sinks
      final errorStream = registerMockErrorStreamControllerService();

      final container = createContainer(
        overrides: [
          localDebsProvider.overrideWith(
            (ref) async => [
              defaultDebWithUpdate,
              createLocalDebInfo(
                id: 'krita',
                packageName: 'krita',
                updatePackageId: const PackageKitPackageId(
                  name: 'krita',
                  version: '2.0',
                ),
              ),
            ],
          ),
          showLocalSystemAppsProvider.overrideWith((ref) => true),
        ],
      );
      await container.read(localDebUpdatesModelProvider.future);
      final model = container.read(localDebUpdatesModelProvider.notifier);

      final batch = model.updateAll();
      await settle();
      await model.cancelTransaction(defaultDebWithUpdate.id);

      // PackageKit rejects a second cancel of the same transaction.
      when(
        mockPackageKit.cancelTransaction(any),
      ).thenAnswer((_) async => throw Exception('CannotCancel'));
      await model.cancelTransaction('krita');

      // The rows stay busy until the batch actually ends.
      expect(
        container
            .read(localDebUpdatesModelProvider)
            .value!
            .map((d) => d.activeTransactionId),
        everyElement(isNotNull),
      );
      verifyNever(errorStream.add(any));

      transaction.completeError(
        PackageKitTransactionCancelled('Transaction 0 was cancelled'),
      );
      await batch;
    });

    test('cancelAll keeps the batch marked until it ends', () async {
      registerMockSnapdService(installedSnaps: []);

      final mockPackageKit = createMockPackageKitService();
      final transaction = Completer<void>();
      when(
        mockPackageKit.waitTransaction(any),
      ).thenAnswer((_) => transaction.future);

      final container = createContainer(
        overrides: [
          localDebsProvider.overrideWith((ref) async => [defaultDebWithUpdate]),
          showLocalSystemAppsProvider.overrideWith((ref) => true),
        ],
      );
      await container.read(localDebUpdatesModelProvider.future);
      final model = container.read(localDebUpdatesModelProvider.notifier);

      final batch = model.updateAll();
      await settle();
      await model.cancelAll();

      expect(container.read(currentlyUpdatingAllDebsProvider), isNotEmpty);

      transaction.completeError(
        PackageKitTransactionCancelled('Transaction 0 was cancelled'),
      );
      await batch;

      expect(container.read(currentlyUpdatingAllDebsProvider), isEmpty);
    });

    test(
      'cancelAll cancels the batch while updateAllPackages is pending',
      () async {
        registerMockSnapdService(installedSnaps: []);
        final mockPackageKit = createMockPackageKitService();
        final started = Completer<int>();
        when(
          mockPackageKit.updateAllPackages(
            any,
            onlyTrusted: anyNamed('onlyTrusted'),
          ),
        ).thenAnswer((_) => started.future);
        when(mockPackageKit.waitTransaction(any)).thenAnswer(
          (_) async => throw PackageKitTransactionCancelled(
            'Transaction 7 was cancelled',
          ),
        );
        when(mockPackageKit.activeMutations).thenReturn([
          PackageKitMutation(
            transactionId: 7,
            kind: PackageKitMutationKind.update,
            packageIds: [defaultDebWithUpdate.updatePackageId!],
          ),
        ]);

        final container = createContainer(
          overrides: [
            localDebsProvider.overrideWith(
              (ref) async => [defaultDebWithUpdate],
            ),
          ],
        );
        await container.read(installedAppsProvider.future);
        final model = container.read(localDebUpdatesModelProvider.notifier);
        await container.read(localDebUpdatesModelProvider.future);

        final batch = model.updateAll();
        await pumpEventQueue();
        await model.cancelAll();

        // The id is not known yet (e.g. the auth prompt is open), but the
        // transaction is already running and must be cancelled.
        verify(mockPackageKit.cancelTransaction(7)).called(1);
        started.complete(7);
        await batch;
      },
    );

    test('cancelAll before the transaction exists prevents it', () async {
      registerMockSnapdService(installedSnaps: []);
      final mockPackageKit = createMockPackageKitService();
      final trust = Completer<bool>();
      when(mockPackageKit.isTrusted(any)).thenAnswer((_) => trust.future);

      final container = createContainer(
        overrides: [
          localDebsProvider.overrideWith((ref) async => [defaultDebWithUpdate]),
        ],
      );
      await container.read(installedAppsProvider.future);
      final model = container.read(localDebUpdatesModelProvider.notifier);
      await container.read(localDebUpdatesModelProvider.future);

      final batch = model.updateAll();
      await pumpEventQueue();
      await model.cancelAll();
      trust.complete(true);
      await batch;

      verifyNever(
        mockPackageKit.updateAllPackages(
          any,
          onlyTrusted: anyNamed('onlyTrusted'),
        ),
      );
      expect(
        container.read(localDebUpdatesModelProvider).value,
        hasLength(1),
      );
    });

    test('updateAll does not report a cancelled batch', () async {
      registerMockSnapdService(installedSnaps: []);

      final debUpdate2 = createLocalDebInfo(
        id: 'blender',
        name: 'Blender',
        packageName: 'blender',
        version: '3.0',
        updatePackageId: const PackageKitPackageId(
          name: 'blender',
          version: '3.1',
        ),
      );

      final mockPackageKit = createMockPackageKitService();
      when(mockPackageKit.waitTransaction(any)).thenAnswer(
        (_) async => throw PackageKitTransactionCancelled(
          'Transaction 0 was cancelled',
        ),
      );

      // ignore: close_sinks
      final errorStream = registerMockErrorStreamControllerService();

      final container = createContainer(
        overrides: [
          localDebsProvider.overrideWith(
            (ref) async => [defaultDebWithUpdate, debUpdate2],
          ),
        ],
      );

      await container.read(installedAppsProvider.future);
      await container.read(localDebUpdatesModelProvider.future);

      await container.read(localDebUpdatesModelProvider.notifier).updateAll();

      verify(
        mockPackageKit.updateAllPackages(any, onlyTrusted: true),
      ).called(1);
      verifyNever(errorStream.add(any));

      final updates = container.read(localDebUpdatesModelProvider).value!;
      expect(updates, hasLength(2));
      expect(
        updates
            .firstWhere((d) => d.id == defaultDebWithUpdate.id)
            .activeTransactionId,
        isNull,
      );
      expect(
        updates.firstWhere((d) => d.id == 'blender').activeTransactionId,
        isNull,
      );
    });

    test('silentUpdatesCheck updates state when updates change', () async {
      registerMockSnapdService(installedSnaps: []);

      // Start with no updates
      final mockPackageKit = createMockPackageKitService(
        installedPackages: [
          PackageKitPackageEvent(
            info: PackageKitInfo.installed,
            packageId: defaultInstalledDeb.packageInfo.packageId,
            summary: 'Image editor',
          ),
        ],
        availableUpdates: [],
      );
      createMockAppstreamService(
        components: [defaultInstalledDeb.component!],
      );

      final container = createContainer(
        overrides: [
          localDebsProvider.overrideWith((ref) async => []),
        ],
      );

      var updates = await container.read(localDebUpdatesModelProvider.future);
      expect(updates, isEmpty);

      // Now simulate finding an update
      when(mockPackageKit.getUpdates()).thenAnswer(
        (_) async => [
          const PackageKitPackageEvent(
            info: PackageKitInfo.available,
            packageId: PackageKitPackageId(name: 'gimp', version: '2.11'),
            summary: 'GIMP update',
          ),
        ],
      );

      // Trigger silent check
      await container
          .read(localDebUpdatesModelProvider.notifier)
          .silentUpdatesCheck();

      // Verify update was detected
      updates = container.read(localDebUpdatesModelProvider).value!;
      expect(updates, hasLength(1));
      expect(updates.first.id, equals('gimp'));
    });

    test('cancelTransaction stops in-progress update', () async {
      registerMockSnapdService(installedSnaps: []);

      final debWithTransaction = defaultDebWithUpdate.copyWith(
        activeTransactionId: 42,
      );

      final mockPackageKit = createMockPackageKitService();

      final container = createContainer(
        overrides: [
          localDebsProvider.overrideWith((ref) async => [debWithTransaction]),
        ],
      );

      await container.read(localDebUpdatesModelProvider.future);

      // Cancel the transaction
      await container
          .read(localDebUpdatesModelProvider.notifier)
          .cancelTransaction('inkscape');

      // Verify cancel was called
      verify(mockPackageKit.cancelTransaction(42)).called(1);

      // Verify transaction ID was cleared
      final updates = container.read(localDebUpdatesModelProvider).value!;
      expect(updates.first.activeTransactionId, isNull);
    });
  });

  group('installedApps provider', () {
    tearDown(resetAllServices);

    test('includes both snaps and debs', () async {
      registerMockSnapdService(
        installedSnaps: [
          createSnap(
            name: 'firefox',
            title: 'Firefox',
            apps: [const SnapApp(name: 'firefox')],
          ),
        ],
      );

      final container = createContainer(
        overrides: [
          localDebsProvider.overrideWith((ref) async => [defaultInstalledDeb]),
          localDebUpdatesModelProvider.overrideWith(LocalDebUpdatesModel.new),
          showLocalSystemAppsProvider.overrideWith((ref) => true),
        ],
      );

      final installed = await container.read(installedAppsProvider.future);

      expect(installed, hasLength(2));
      expect(installed.map((a) => a.name), containsAll(['Firefox', 'GIMP']));
    });

    test('package type filter - snap only', () async {
      registerMockSnapdService(
        installedSnaps: [
          createSnap(
            name: 'firefox',
            title: 'Firefox',
            apps: [const SnapApp(name: 'firefox')],
          ),
        ],
      );

      final container = createContainer(
        overrides: [
          localDebsProvider.overrideWith((ref) async => [defaultInstalledDeb]),
          localDebUpdatesModelProvider.overrideWith(LocalDebUpdatesModel.new),
          showLocalSystemAppsProvider.overrideWith((ref) => true),
          packageTypeFilterProvider.overrideWith(
            (_) => PackageTypeFilter.snap,
          ),
        ],
      );

      final installed = await container.read(installedAppsProvider.future);

      expect(installed, hasLength(1));
      expect(installed.first, isA<ManageSnapData>());
      expect(installed.first.name, equals('Firefox'));
    });

    test('search filter works across both types', () async {
      registerMockSnapdService(
        installedSnaps: [
          createSnap(
            name: 'firefox',
            title: 'Firefox',
            apps: [const SnapApp(name: 'firefox')],
          ),
          createSnap(
            name: 'thunderbird',
            title: 'Thunderbird',
            apps: [const SnapApp(name: 'thunderbird')],
          ),
        ],
      );

      final container = createContainer(
        overrides: [
          localDebsProvider.overrideWith((ref) async => [defaultInstalledDeb]),
          localDebUpdatesModelProvider.overrideWith(LocalDebUpdatesModel.new),
          showLocalSystemAppsProvider.overrideWith((ref) => true),
          localSnapFilterProvider.overrideWith((_) => 'fire'),
        ],
      );

      final installed = await container.read(installedAppsProvider.future);

      expect(installed, hasLength(1));
      expect(installed.first.name, equals('Firefox'));
    });

    test('removeDeb removes deb from list via PackageKit', () async {
      registerMockSnapdService(installedSnaps: []);

      final mockPackageKit = createMockPackageKitService();

      final container = createContainer(
        overrides: [
          localDebsProvider.overrideWith((ref) async => [defaultInstalledDeb]),
          localDebUpdatesModelProvider.overrideWith(LocalDebUpdatesModel.new),
          showLocalSystemAppsProvider.overrideWith((ref) => true),
        ],
      );

      var installed = await container.read(installedAppsProvider.future);
      expect(installed, hasLength(1));
      expect(installed.first.name, equals('GIMP'));

      // Remove the deb
      await container.read(installedAppsProvider.notifier).removeDeb('gimp');

      // Verify PackageKit remove was called
      verify(mockPackageKit.remove(any, allowDeps: true)).called(1);
      verify(mockPackageKit.waitTransaction(any)).called(1);

      // Verify deb was removed from list
      installed = container.read(installedAppsProvider).value!;
      expect(installed, isEmpty);
    });

    test('a rebuild keeps a running removal and not the removed deb', () async {
      registerMockSnapdService(installedSnaps: []);
      createMockAppstreamService(components: [gimpComponent()]);
      final removal = Completer<void>();
      final packageKit = createMockPackageKitService(
        installedPackages: [gimpPackage],
        transactionId: 7,
        waitTransaction: removal.future,
      );
      final emitMutation = stubMutationEvents(packageKit);
      final container = createContainer(
        overrides: [showLocalSystemAppsProvider.overrideWith((ref) => true)],
      );
      container.listen(installedAppsProvider, (_, _) {});
      await container.read(installedAppsProvider.future);

      when(packageKit.activeMutations).thenReturn([removalOf(gimpPackage)]);
      final removeDeb = container
          .read(installedAppsProvider.notifier)
          .removeDeb('gimp');
      await pumpEventQueue();
      // Another transaction ending rebuilds the list mid-removal.
      emitMutation(
        const PackageKitMutation(
          transactionId: 8,
          kind: PackageKitMutationKind.installLocal,
          packageIds: [],
          outcome: PackageKitMutationOutcome.success,
        ),
      );
      await pumpEventQueue();

      var installed = await container.read(installedAppsProvider.future);
      final gimp = installed.whereType<ManageDebData>().single.debInfo;
      expect(gimp.activeTransactionId, 7);
      expect(gimp.activeTransactionKind, PackageKitMutationKind.remove);

      when(packageKit.activeMutations).thenReturn([]);
      when(packageKit.getInstalledPackages()).thenAnswer((_) async => []);
      removal.complete();
      emitMutation(removalOf(gimpPackage, PackageKitMutationOutcome.success));
      await removeDeb;
      await pumpEventQueue();

      installed = await container.read(installedAppsProvider.future);
      expect(installed, isEmpty);
    });

    test('a change started after Manage loaded refreshes it', () async {
      registerMockSnapdService(installedSnaps: []);
      createMockAppstreamService(components: [gimpComponent()]);
      const gimpUpdate = PackageKitPackageId(name: 'gimp', version: '2.11');
      final packageKit = createMockPackageKitService(
        installedPackages: [gimpPackage],
        availableUpdates: [
          const PackageKitPackageEvent(
            info: PackageKitInfo.available,
            packageId: gimpUpdate,
            summary: 'GIMP update',
          ),
        ],
      );
      final emitMutation = stubMutationEvents(packageKit);
      final container = createContainer(
        overrides: [showLocalSystemAppsProvider.overrideWith((ref) => true)],
      );
      container.listen(installedAppsProvider, (_, _) {});
      final updates = await container.read(localDebUpdatesModelProvider.future);
      expect(updates.map((d) => d.id), ['gimp']);

      when(packageKit.getInstalledPackages()).thenAnswer(
        (_) async => [
          const PackageKitPackageEvent(
            info: PackageKitInfo.installed,
            packageId: gimpUpdate,
            summary: 'GNU Image Manipulation Program',
          ),
        ],
      );
      when(packageKit.getUpdates()).thenAnswer((_) async => []);
      emitMutation(
        const PackageKitMutation(
          transactionId: 9,
          kind: PackageKitMutationKind.update,
          packageIds: [gimpUpdate],
          outcome: PackageKitMutationOutcome.success,
        ),
      );
      await pumpEventQueue();

      expect(
        await container.read(localDebUpdatesModelProvider.future),
        isEmpty,
      );
      final installed = await container.read(installedAppsProvider.future);
      expect(installed.map((a) => a.version), ['2.11']);
    });

    test('a cancelled transaction clears without reloading packages', () async {
      registerMockSnapdService(installedSnaps: []);
      createMockAppstreamService(components: [gimpComponent()]);
      final packageKit = createMockPackageKitService(
        installedPackages: [gimpPackage],
      );
      final emitMutation = stubMutationEvents(packageKit);
      when(packageKit.activeMutations).thenReturn([removalOf(gimpPackage)]);

      final container = createContainer(
        overrides: [showLocalSystemAppsProvider.overrideWith((ref) => true)],
      );
      container.listen(installedAppsProvider, (_, _) {});
      await container.read(installedAppsProvider.future);

      // A cancelled transaction the list doesn't show changes nothing.
      emitMutation(
        const PackageKitMutation(
          transactionId: 9,
          kind: PackageKitMutationKind.remove,
          packageIds: [],
          outcome: PackageKitMutationOutcome.cancelled,
        ),
      );
      await pumpEventQueue();
      verify(packageKit.getDetails(any)).called(1);

      when(packageKit.activeMutations).thenReturn([]);
      emitMutation(removalOf(gimpPackage, PackageKitMutationOutcome.cancelled));
      await pumpEventQueue();

      final installed = await container.read(installedAppsProvider.future);
      final gimp = installed.whereType<ManageDebData>().single.debInfo;
      expect(gimp.activeTransactionId, isNull);
      verify(packageKit.getInstalledPackages()).called(1);
      verify(packageKit.getUpdates()).called(1);
    });

    test('updateAll refreshes the lists once the batch ends', () async {
      registerMockSnapdService(installedSnaps: []);
      createMockAppstreamService(components: [gimpComponent()]);
      const gimpUpdate = PackageKitPackageId(name: 'gimp', version: '2.11');
      final batch = Completer<void>();
      final packageKit = createMockPackageKitService(
        installedPackages: [gimpPackage],
        availableUpdates: [
          const PackageKitPackageEvent(
            info: PackageKitInfo.available,
            packageId: gimpUpdate,
            summary: 'GIMP update',
          ),
        ],
        waitTransaction: batch.future,
      );
      final emitMutation = stubMutationEvents(packageKit);

      final container = createContainer(
        overrides: [showLocalSystemAppsProvider.overrideWith((ref) => true)],
      );
      container.listen(installedAppsProvider, (_, _) {});
      await container.read(installedAppsProvider.future);
      final updates = await container.read(localDebUpdatesModelProvider.future);
      expect(updates.map((d) => d.id), ['gimp']);

      when(packageKit.getInstalledPackages()).thenAnswer(
        (_) async => [
          const PackageKitPackageEvent(
            info: PackageKitInfo.installed,
            packageId: gimpUpdate,
            summary: 'GNU Image Manipulation Program',
          ),
        ],
      );
      when(packageKit.getUpdates()).thenAnswer((_) async => []);
      final updateAll = container
          .read(localDebUpdatesModelProvider.notifier)
          .updateAll();
      await pumpEventQueue();
      emitMutation(
        const PackageKitMutation(
          transactionId: 0,
          kind: PackageKitMutationKind.update,
          packageIds: [gimpUpdate],
          outcome: PackageKitMutationOutcome.success,
        ),
      );
      await pumpEventQueue();
      // Only the initial load: nothing is refetched mid-batch.
      verify(packageKit.getInstalledPackages()).called(1);

      batch.complete();
      await updateAll;
      await pumpEventQueue();

      expect(
        await container.read(localDebUpdatesModelProvider.future),
        isEmpty,
      );
      final installed = await container.read(installedAppsProvider.future);
      expect(installed.map((a) => a.version), ['2.11']);
      verify(packageKit.getInstalledPackages()).called(1);
    });

    test('package type filter - deb only', () async {
      registerMockSnapdService(
        installedSnaps: [
          createSnap(
            name: 'firefox',
            title: 'Firefox',
            apps: [const SnapApp(name: 'firefox')],
          ),
        ],
      );

      final container = createContainer(
        overrides: [
          localDebsProvider.overrideWith((ref) async => [defaultInstalledDeb]),
          localDebUpdatesModelProvider.overrideWith(LocalDebUpdatesModel.new),
          showLocalSystemAppsProvider.overrideWith((ref) => true),
          packageTypeFilterProvider.overrideWith(
            (_) => PackageTypeFilter.deb,
          ),
        ],
      );

      final installed = await container.read(installedAppsProvider.future);

      expect(installed, hasLength(1));
      expect(installed.first, isA<ManageDebData>());
      expect(installed.first.name, equals('GIMP'));
    });

    test('excludes apps with pending updates', () async {
      registerMockSnapdService(
        installedSnaps: [
          createSnap(
            name: 'firefox',
            title: 'Firefox',
            apps: [const SnapApp(name: 'firefox')],
          ),
        ],
        refreshableSnaps: [createSnap(name: 'firefox', title: 'Firefox')],
      );

      final container = createContainer(
        overrides: [
          localDebsProvider.overrideWith(
            (ref) async => [defaultInstalledDeb, defaultDebWithUpdate],
          ),
          localDebUpdatesModelProvider.overrideWith(LocalDebUpdatesModel.new),
          showLocalSystemAppsProvider.overrideWith((ref) => true),
        ],
      );

      final installed = await container.read(installedAppsProvider.future);

      final names = installed.map((a) => a.name).toList();
      expect(names, contains('GIMP'));
      expect(names, isNot(contains('Firefox')));
      expect(names, isNot(contains('Inkscape')));
    });
  });

  group('sorting', () {
    tearDown(resetAllServices);

    test('sort alphabetically ascending', () async {
      registerMockSnapdService(
        installedSnaps: [
          createSnap(
            name: 'zebra',
            title: 'Zebra',
            apps: [const SnapApp(name: 'zebra')],
          ),
        ],
      );

      final installedDeb = createLocalDebInfo(
        id: 'apple',
        name: 'Apple',
      );

      final container = createContainer(
        overrides: [
          localDebsProvider.overrideWith((ref) async => [installedDeb]),
          localDebUpdatesModelProvider.overrideWith(LocalDebUpdatesModel.new),
          showLocalSystemAppsProvider.overrideWith((ref) => true),
          appSortOrderProvider.overrideWith(
            (_) => AppSortOrder.alphabeticalAsc,
          ),
        ],
      );

      final installed = await container.read(installedAppsProvider.future);

      expect(installed.map((a) => a.name).toList(), ['Apple', 'Zebra']);
    });

    test('sort alphabetically descending', () async {
      registerMockSnapdService(
        installedSnaps: [
          createSnap(
            name: 'apple',
            title: 'Apple',
            apps: [const SnapApp(name: 'apple')],
          ),
        ],
      );

      final installedDeb = createLocalDebInfo(
        id: 'zebra',
        name: 'Zebra',
      );

      final container = createContainer(
        overrides: [
          localDebsProvider.overrideWith((ref) async => [installedDeb]),
          localDebUpdatesModelProvider.overrideWith(LocalDebUpdatesModel.new),
          showLocalSystemAppsProvider.overrideWith((ref) => true),
          appSortOrderProvider.overrideWith(
            (_) => AppSortOrder.alphabeticalDesc,
          ),
        ],
      );

      final installed = await container.read(installedAppsProvider.future);

      expect(installed.map((a) => a.name).toList(), ['Zebra', 'Apple']);
    });

    test('sort by installed date ascending', () async {
      registerMockSnapdService(
        installedSnaps: [
          createSnap(
            name: 'newer',
            title: 'Newer',
            apps: [const SnapApp(name: 'newer')],
            installDate: DateTime(2024, 6),
          ),
          createSnap(
            name: 'older',
            title: 'Older',
            apps: [const SnapApp(name: 'older')],
            installDate: DateTime(2024),
          ),
        ],
      );

      final container = createContainer(
        overrides: [
          localDebsProvider.overrideWith((ref) async => []),
          localDebUpdatesModelProvider.overrideWith(LocalDebUpdatesModel.new),
          showLocalSystemAppsProvider.overrideWith((ref) => true),
          appSortOrderProvider.overrideWith(
            (_) => AppSortOrder.installedDateAsc,
          ),
        ],
      );

      final installed = await container.read(installedAppsProvider.future);

      expect(installed.map((a) => a.name).toList(), ['Older', 'Newer']);
    });

    test('sort by installed date descending', () async {
      registerMockSnapdService(
        installedSnaps: [
          createSnap(
            name: 'older',
            title: 'Older',
            apps: [const SnapApp(name: 'older')],
            installDate: DateTime(2024),
          ),
          createSnap(
            name: 'newer',
            title: 'Newer',
            apps: [const SnapApp(name: 'newer')],
            installDate: DateTime(2024, 6),
          ),
        ],
      );

      final container = createContainer(
        overrides: [
          localDebsProvider.overrideWith((ref) async => []),
          localDebUpdatesModelProvider.overrideWith(LocalDebUpdatesModel.new),
          showLocalSystemAppsProvider.overrideWith((ref) => true),
          appSortOrderProvider.overrideWith(
            (_) => AppSortOrder.installedDateDesc,
          ),
        ],
      );

      final installed = await container.read(installedAppsProvider.future);

      expect(installed.map((a) => a.name).toList(), ['Newer', 'Older']);
    });

    test('sort by installed size ascending', () async {
      registerMockSnapdService(
        installedSnaps: [
          createSnap(
            name: 'large',
            title: 'Large',
            apps: [const SnapApp(name: 'large')],
            installedSize: 1000000,
          ),
        ],
      );

      final installedDeb = createLocalDebInfo(
        id: 'small',
        name: 'Small',
        size: 100,
      );

      final container = createContainer(
        overrides: [
          localDebsProvider.overrideWith((ref) async => [installedDeb]),
          localDebUpdatesModelProvider.overrideWith(LocalDebUpdatesModel.new),
          showLocalSystemAppsProvider.overrideWith((ref) => true),
          appSortOrderProvider.overrideWith(
            (_) => AppSortOrder.installedSizeAsc,
          ),
        ],
      );

      final installed = await container.read(installedAppsProvider.future);

      expect(installed.map((a) => a.name).toList(), ['Small', 'Large']);
    });

    test('sort by installed size descending', () async {
      registerMockSnapdService(
        installedSnaps: [
          createSnap(
            name: 'small',
            title: 'Small',
            apps: [const SnapApp(name: 'small')],
            installedSize: 100,
          ),
        ],
      );

      final installedDeb = createLocalDebInfo(
        id: 'large',
        name: 'Large',
        size: 1000000,
      );

      final container = createContainer(
        overrides: [
          localDebsProvider.overrideWith((ref) async => [installedDeb]),
          localDebUpdatesModelProvider.overrideWith(LocalDebUpdatesModel.new),
          showLocalSystemAppsProvider.overrideWith((ref) => true),
          appSortOrderProvider.overrideWith(
            (_) => AppSortOrder.installedSizeDesc,
          ),
        ],
      );

      final installed = await container.read(installedAppsProvider.future);

      expect(installed.map((a) => a.name).toList(), ['Large', 'Small']);
    });

    test('items without date sort to end', () async {
      registerMockSnapdService(
        installedSnaps: [
          createSnap(
            name: 'with-date',
            title: 'With Date',
            apps: [const SnapApp(name: 'with-date')],
            installDate: DateTime(2024),
          ),
        ],
      );

      // Debs don't have install dates
      final installedDeb = createLocalDebInfo(
        id: 'no-date',
        name: 'No Date',
      );

      final container = createContainer(
        overrides: [
          localDebsProvider.overrideWith((ref) async => [installedDeb]),
          localDebUpdatesModelProvider.overrideWith(LocalDebUpdatesModel.new),
          showLocalSystemAppsProvider.overrideWith((ref) => true),
          appSortOrderProvider.overrideWith(
            (_) => AppSortOrder.installedDateAsc,
          ),
        ],
      );

      final installed = await container.read(installedAppsProvider.future);

      expect(installed.map((a) => a.name).toList(), ['With Date', 'No Date']);
    });
  });

  group('addSnapToList', () {
    tearDown(resetAllServices);

    test(
      'adds a freshly updated snap back to the installed apps list',
      () async {
        registerMockSnapdService(
          installedSnaps: [
            createSnap(
              id: 'firefox-store-id',
              name: 'firefox',
              title: 'Firefox',
              version: '1.0',
            ),
            createSnap(
              id: 'thunderbird-store-id',
              name: 'thunderbird',
              title: 'Thunderbird',
              version: '1.0',
            ),
          ],
          refreshableSnaps: [
            createSnap(id: 'firefox-store-id', name: 'firefox', version: '2.0'),
          ],
        );
        createMockAppstreamService();
        createMockPackageKitService();

        final container = createContainer(
          overrides: [showLocalSystemAppsProvider.overrideWith((ref) => true)],
        );

        // Firefox is refreshable, so only thunderbird is in the installed list.
        var apps = await container.read(installedAppsProvider.future);
        expect(apps.map((app) => app.id), ['thunderbird-store-id']);

        // Simulate the patch performed by `SnapModel.refresh` after completing.
        container
            .read(installedAppsProvider.notifier)
            .addSnapToList(
              createSnap(
                id: 'firefox-store-id',
                name: 'firefox',
                title: 'Firefox',
                version: '2.0',
              ),
            );

        apps = container.read(installedAppsProvider).value!;
        expect(apps.map((app) => app.name), ['Firefox', 'Thunderbird']);
        expect(
          apps.map((app) => app is ManageSnapData ? app.snap.version : null),
          ['2.0', '1.0'],
        );
      },
    );

    test(
      'replaces an already installed snap instead of duplicating it',
      () async {
        registerMockSnapdService(
          installedSnaps: [
            createSnap(
              id: 'firefox-store-id',
              name: 'firefox',
              title: 'Firefox',
              version: '1.0',
            ),
          ],
        );
        createMockAppstreamService();
        createMockPackageKitService();

        final container = createContainer(
          overrides: [showLocalSystemAppsProvider.overrideWith((ref) => true)],
        );

        // Firefox is not refreshable, so it is already in the installed list.
        var apps = await container.read(installedAppsProvider.future);
        expect(apps.map((app) => app.id), ['firefox-store-id']);

        // Simulate a channel switch, which appends the refreshed snapshot
        // even though the stale entry is still in the list.
        container
            .read(installedAppsProvider.notifier)
            .addSnapToList(
              createSnap(
                id: 'firefox-store-id',
                name: 'firefox',
                title: 'Firefox',
                version: '2.0',
              ),
            );

        apps = container.read(installedAppsProvider).value!;
        expect(apps.map((app) => app.id), ['firefox-store-id']);
        expect(apps.map((app) => app.name), ['Firefox']);
        expect(
          apps.map((app) => app is ManageSnapData ? app.snap.version : null),
          ['2.0'],
        );
      },
    );

    test('does nothing while the installed apps list is still loading', () {
      registerMockSnapdService(installedSnaps: []);
      createMockAppstreamService();
      createMockPackageKitService();

      final container = createContainer(
        overrides: [showLocalSystemAppsProvider.overrideWith((ref) => true)],
      );

      // Don't await the future, so the provider is still loading.
      final notifier = container.read(installedAppsProvider.notifier);
      notifier.addSnapToList(
        createSnap(id: 'firefox-store-id', name: 'firefox', title: 'Firefox'),
      );

      expect(container.read(installedAppsProvider).value, isNull);
    });
  });
}

/// Reads [thirdPartyDebsProvider], keeping it alive like the Manage page.
Future<List<LocalDebInfo>> readThirdPartyDebs(ProviderContainer container) {
  container.listen(thirdPartyDebsProvider, (_, _) {});
  return container.read(thirdPartyDebsProvider.future);
}

const chromeId = PackageKitPackageId(
  name: 'google-chrome-stable',
  version: '157.0',
  data: 'manual:google_llc-stable-main',
);
const chromePackage = PackageKitPackageEvent(
  info: PackageKitInfo.installed,
  packageId: chromeId,
  summary: 'The web browser from Google',
);
const chromeUpdate = PackageKitPackageEvent(
  info: PackageKitInfo.available,
  packageId: PackageKitPackageId(
    name: 'google-chrome-stable',
    version: '158.0',
  ),
  summary: 'Chrome update',
);
const chromeFiles = {
  'google-chrome-stable': ['/usr/share/applications/google-chrome.desktop'],
};
const gimpPackage = PackageKitPackageEvent(
  info: PackageKitInfo.installed,
  packageId: PackageKitPackageId(name: 'gimp', version: '2.10'),
  summary: 'GNU Image Manipulation Program',
);

AppstreamComponent gimpComponent() =>
    createAppstreamComponent(id: 'gimp', name: 'GIMP', packageName: 'gimp');

/// Transaction 7 removing [package], running unless an [outcome] is given.
PackageKitMutation removalOf(
  PackageKitPackageEvent package, [
  PackageKitMutationOutcome? outcome,
]) => PackageKitMutation(
  transactionId: 7,
  kind: PackageKitMutationKind.remove,
  packageIds: [package.packageId],
  outcome: outcome,
);

/// Stubs [PackageKitService.mutationEvents] and returns a way to emit them.
void Function(PackageKitMutation) stubMutationEvents(
  MockPackageKitService packageKit,
) {
  final mutations = StreamController<PackageKitMutation>.broadcast();
  addTearDown(mutations.close);
  when(packageKit.mutationEvents).thenAnswer((_) => mutations.stream);
  return mutations.add;
}
