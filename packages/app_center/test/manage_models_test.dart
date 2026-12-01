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
import 'package:logging/logging.dart' show Level, LogRecord, Logger;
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
      container.listen(installedAppsProvider, (_, __) {});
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

    test('leave the other lists alone while files are listed', () async {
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
      container.listen(installedAppsProvider, (_, __) {});
      container.listen(thirdPartyAppsProvider, (_, __) {});
      Future<List<String>> installedNames() async => [
        for (final app in await container.read(installedAppsProvider.future))
          app.name,
      ];

      expect(await installedNames(), unorderedEquals(['Firefox', 'GIMP']));

      files.complete(chromeFiles);
      final thirdParty = await container.read(thirdPartyAppsProvider.future);
      expect(thirdParty.map((a) => a.name), ['google-chrome-stable']);
      expect(await installedNames(), unorderedEquals(['Firefox', 'GIMP']));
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
      container.listen(installedAppsProvider, (_, __) {});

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

    test('warns when package IDs have no manual:/auto: prefix', () async {
      final previousLevel = Logger.root.level;
      Logger.root.level = Level.ALL;
      final records = <LogRecord>[];
      final subscription = Logger.root.onRecord.listen(records.add);
      addTearDown(() {
        subscription.cancel();
        Logger.root.level = previousLevel;
      });
      createMockAppstreamService();
      createMockPackageKitService(
        installedPackages: [
          const PackageKitPackageEvent(
            info: PackageKitInfo.installed,
            packageId: PackageKitPackageId(
              name: 'google-chrome-stable',
              version: '157.0',
              data: 'google_llc-stable-main',
            ),
            summary: 'The web browser from Google',
          ),
        ],
        packageFiles: chromeFiles,
      );

      final debs = await readThirdPartyDebs(createContainer());

      expect(debs, isEmpty);
      expect(
        records.map((r) => r.message),
        contains(contains('manual:/auto:')),
      );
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
      container.listen(localDebUpdatesModelProvider, (_, __) {});

      final debs = await readThirdPartyDebs(container);
      await container
          .read(localDebUpdatesModelProvider.notifier)
          .silentUpdatesCheck();

      expect(debs.single.hasUpdate, isFalse);
      expect(container.read(localDebUpdatesModelProvider).value, isEmpty);
    });

    test('are filtered and sorted like installed apps', () async {
      createMockAppstreamService();
      createMockPackageKitService(
        installedPackages: [
          chromePackage,
          const PackageKitPackageEvent(
            info: PackageKitInfo.installed,
            packageId: PackageKitPackageId(
              name: 'ac-test-app',
              version: '1.0',
              data: 'manual:local',
            ),
            summary: 'Installed from a local file',
          ),
        ],
        packageFiles: {
          ...chromeFiles,
          'ac-test-app': ['/usr/share/applications/ac-test-app.desktop'],
        },
      );
      final container = createContainer();
      container.listen(thirdPartyAppsProvider, (_, __) {});
      Future<List<String>> names() async => [
        for (final app in await container.read(thirdPartyAppsProvider.future))
          app.name,
      ];

      expect(await names(), ['ac-test-app', 'google-chrome-stable']);
      container.read(appSortOrderProvider.notifier).state =
          AppSortOrder.alphabeticalDesc;
      expect(await names(), ['google-chrome-stable', 'ac-test-app']);
      container.read(localSnapFilterProvider.notifier).state = 'chrome';
      expect(await names(), ['google-chrome-stable']);
      container.read(packageTypeFilterProvider.notifier).state =
          PackageTypeFilter.snap;
      expect(await names(), isEmpty);
    });

    test('removing one shows its progress and drops it', () async {
      createMockAppstreamService();
      final removal = Completer<void>();
      final packageKit = createMockPackageKitService(
        installedPackages: [chromePackage],
        packageFiles: chromeFiles,
        transactionId: 7,
        waitTransaction: removal.future,
      );
      final emitMutation = stubMutationEvents(packageKit);
      final container = createContainer();
      final chrome = (await readThirdPartyDebs(container)).single;

      when(packageKit.activeMutations).thenReturn([removalOf(chromePackage)]);
      final remove = removeThirdPartyDeb(chrome);
      emitMutation(removalOf(chromePackage));
      await pumpEventQueue();

      final removing = (await readThirdPartyDebs(container)).single;
      expect(removing.activeTransactionId, 7);
      expect(removing.activeTransactionKind, PackageKitMutationKind.remove);
      verify(packageKit.remove(chromeId, allowDeps: true)).called(1);

      when(packageKit.activeMutations).thenReturn([]);
      when(packageKit.getInstalledPackages()).thenAnswer((_) async => []);
      removal.complete();
      emitMutation(
        removalOf(chromePackage, PackageKitMutationOutcome.success),
      );
      await remove;
      await pumpEventQueue();

      expect(await readThirdPartyDebs(container), isEmpty);
    });

    test('a cancelled removal clears without reloading packages', () async {
      createMockAppstreamService();
      final packageKit = createMockPackageKitService(
        installedPackages: [chromePackage],
        packageFiles: chromeFiles,
      );
      final emitMutation = stubMutationEvents(packageKit);
      when(packageKit.activeMutations).thenReturn([removalOf(chromePackage)]);
      final container = createContainer();
      expect(
        (await readThirdPartyDebs(container)).single.activeTransactionId,
        7,
      );

      when(packageKit.activeMutations).thenReturn([]);
      emitMutation(
        removalOf(chromePackage, PackageKitMutationOutcome.cancelled),
      );
      await pumpEventQueue();

      final chrome = (await readThirdPartyDebs(container)).single;
      expect(chrome.activeTransactionId, isNull);
      verify(packageKit.getInstalledPackages()).called(1);
    });

    test('a failed removal is reported', () async {
      final packageKit = createMockPackageKitService();
      when(packageKit.waitTransaction(any)).thenAnswer(
        (_) async => throw PackageKitTransactionError('removal failed'),
      );
      // ignore: close_sinks
      final errors = registerMockErrorStreamControllerService();

      await removeThirdPartyDeb(
        LocalDebInfo(id: 'google-chrome-stable', packageInfo: chromePackage),
      );

      verify(errors.add(isA<PackageKitTransactionError>())).called(1);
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

    test('removeFromList removes a deb', () async {
      final container = createContainer(
        overrides: [
          localDebsProvider.overrideWith((ref) async => [defaultDebWithUpdate]),
        ],
      );
      var updates = await container.read(localDebUpdatesModelProvider.future);
      expect(updates, hasLength(1));

      container
          .read(localDebUpdatesModelProvider.notifier)
          .removeFromList('inkscape');
      updates = container.read(localDebUpdatesModelProvider).value!;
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

    test('updateAll updates all debs and removes from list', () async {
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

      // Verify updates were called
      verify(mockPackageKit.update(any)).called(2);

      // Verify list is now empty (both removed after update)
      updates = container.read(localDebUpdatesModelProvider).value!;
      expect(updates, isEmpty);
    });

    test('updateAll reports errors to error stream', () async {
      registerMockSnapdService(installedSnaps: []);

      final mockPackageKit = createMockPackageKitService();
      when(mockPackageKit.update(any)).thenThrow(Exception('Update failed'));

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

    test('updateAll continues after a failing deb', () async {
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
      var waitCalls = 0;
      when(mockPackageKit.waitTransaction(any)).thenAnswer((_) async {
        if (waitCalls++ == 0) {
          throw PackageKitTransactionError('Transaction 0 exited with failed');
        }
      });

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

      // A genuine failure must not stop the batch: both were attempted.
      verify(mockPackageKit.update(any)).called(2);
      verify(errorStream.add(any)).called(1);

      final updates = container.read(localDebUpdatesModelProvider).value!;
      expect(updates, hasLength(1));
      expect(updates.single.id, equals(defaultDebWithUpdate.id));
      expect(updates.single.activeTransactionId, isNull);
    });

    test('updateAll stops the batch after a user cancellation', () async {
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

      /* Only the first update was attempted — cancelling must not start
         the next transaction, which would prompt for auth again. */
      verify(mockPackageKit.update(any)).called(1);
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
      container.listen(installedAppsProvider, (_, __) {});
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
      final gimp = installed.whereType<ManageDebData>().single;
      expect(gimp.debInfo.activeTransactionId, 7);

      when(packageKit.activeMutations).thenReturn([]);
      when(packageKit.getInstalledPackages()).thenAnswer((_) async => []);
      removal.complete();
      emitMutation(removalOf(gimpPackage, PackageKitMutationOutcome.success));
      await removeDeb;
      await pumpEventQueue();

      installed = await container.read(installedAppsProvider.future);
      expect(installed, isEmpty);
    });

    test('removing a deb does not bring back an applied update', () async {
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
      const inkscapeUpdate = PackageKitPackageId(
        name: 'inkscape',
        version: '1.1',
      );
      const updatedInkscape = PackageKitPackageEvent(
        info: PackageKitInfo.installed,
        packageId: inkscapeUpdate,
        summary: 'Vector graphics editor',
      );
      final packageKit = createMockPackageKitService(
        installedPackages: [
          gimpPackage,
          const PackageKitPackageEvent(
            info: PackageKitInfo.installed,
            packageId: PackageKitPackageId(name: 'inkscape', version: '1.0'),
            summary: 'Vector graphics editor',
          ),
        ],
        availableUpdates: [
          const PackageKitPackageEvent(
            info: PackageKitInfo.available,
            packageId: inkscapeUpdate,
            summary: 'Vector graphics editor',
          ),
        ],
      );
      final emitMutation = stubMutationEvents(packageKit);
      when(packageKit.waitTransaction(any)).thenAnswer((_) async {
        emitMutation(removalOf(gimpPackage, PackageKitMutationOutcome.success));
      });

      final container = createContainer(
        overrides: [showLocalSystemAppsProvider.overrideWith((ref) => true)],
      );
      container.listen(installedAppsProvider, (_, __) {});
      await container.read(installedAppsProvider.future);
      final updates = await container.read(localDebUpdatesModelProvider.future);
      expect(updates.map((d) => d.id), ['inkscape']);

      when(
        packageKit.getInstalledPackages(),
      ).thenAnswer((_) async => [gimpPackage, updatedInkscape]);
      when(packageKit.getUpdates()).thenAnswer((_) async => []);
      await container
          .read(localDebUpdatesModelProvider.notifier)
          .updateDeb('inkscape');
      await pumpEventQueue();
      when(
        packageKit.getInstalledPackages(),
      ).thenAnswer((_) async => [updatedInkscape]);
      await container.read(installedAppsProvider.notifier).removeDeb('gimp');
      await pumpEventQueue();

      expect(
        await container.read(localDebUpdatesModelProvider.future),
        isEmpty,
      );
      final installed = await container.read(installedAppsProvider.future);
      expect(installed.map((a) => a.id), ['inkscape']);
    });

    test('a removal started elsewhere leaves Manage when it ends', () async {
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
      container.listen(installedAppsProvider, (_, __) {});
      var installed = await container.read(installedAppsProvider.future);
      final gimp = installed.whereType<ManageDebData>().single.debInfo;
      expect(gimp.activeTransactionId, 7);
      expect(gimp.activeTransactionKind, PackageKitMutationKind.remove);

      when(packageKit.activeMutations).thenReturn([]);
      when(packageKit.getInstalledPackages()).thenAnswer((_) async => []);
      emitMutation(removalOf(gimpPackage, PackageKitMutationOutcome.success));
      await pumpEventQueue();

      installed = await container.read(installedAppsProvider.future);
      expect(installed, isEmpty);
    });

    test('a change started after Manage loaded refreshes it', () async {
      registerMockSnapdService(installedSnaps: []);
      createMockAppstreamService(components: [gimpComponent()]);
      final packageKit = createMockPackageKitService(
        installedPackages: [gimpPackage],
      );
      final emitMutation = stubMutationEvents(packageKit);

      final container = createContainer(
        overrides: [showLocalSystemAppsProvider.overrideWith((ref) => true)],
      );
      container.listen(installedAppsProvider, (_, __) {});
      expect(await container.read(installedAppsProvider.future), hasLength(1));

      when(packageKit.getInstalledPackages()).thenAnswer((_) async => []);
      emitMutation(removalOf(gimpPackage, PackageKitMutationOutcome.success));
      await pumpEventQueue();

      expect(await container.read(installedAppsProvider.future), isEmpty);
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
      container.listen(installedAppsProvider, (_, __) {});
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
      container.listen(installedAppsProvider, (_, __) {});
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
}

/// Reads [thirdPartyDebsProvider], keeping it alive like the Manage page.
Future<List<LocalDebInfo>> readThirdPartyDebs(ProviderContainer container) {
  container.listen(thirdPartyDebsProvider, (_, __) {});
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
