import 'dart:async';

import 'package:app_center/l10n.dart';
import 'package:app_center/manage/app_providers.dart';
import 'package:app_center/manage/local_deb_providers.dart';
import 'package:app_center/manage/local_snap_providers.dart';
import 'package:app_center/manage/manage_app_data.dart';
import 'package:app_center/manage/snap_updates_model.dart';
import 'package:app_center/snapd/snapd.dart';
import 'package:app_center/system_kind/system_kind.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mockito/mockito.dart';
import 'package:snapd/snapd.dart';
import 'package:yaru/yaru.dart';

import 'test_utils.dart';
import 'test_utils.mocks.dart';

void main() {
  setUp(() => registerMockSystemKind(SystemKind.classic));

  group('SnapAction', () {
    testWidgets('revert action has correct label', (tester) async {
      await tester.pumpApp((context) {
        final l10n = AppLocalizations.of(context);
        expect(
          SnapAction.revert.label(l10n),
          equals(l10n.snapActionRevertLabel),
        );
        return const SizedBox.shrink();
      });
    });

    test('revert action has correct icon', () {
      expect(SnapAction.revert.icon, equals(YaruIcons.undo));
    });

    test(
      'revert callback is available when a previous local revision exists',
      () async {
        final container = createContainer();
        registerMockSnapdService(localSnap: createSnap(name: 'test'));
        final model = container.read(snapModelProvider('test').notifier);
        final snapData = SnapData(
          name: 'test',
          localSnap: createSnap(name: 'test'),
          storeSnap: null,
          hasPreviousLocalRevision: true, // defaults are fine
        );

        final callback = SnapAction.revert.callback(snapData, model);
        expect(callback, isNotNull);
      },
    );

    test('revert callback is null for uninstalled snaps', () async {
      final container = createContainer();
      registerMockSnapdService(storeSnap: createSnap(name: 'test'));
      final model = container.read(snapModelProvider('test').notifier);
      final snapData = SnapData(
        name: 'test',
        localSnap: null,
        storeSnap: createSnap(name: 'test'),
      );

      final callback = SnapAction.revert.callback(snapData, model);
      expect(callback, isNull);
    });

    test('revert callback is null when no previous revision', () async {
      final container = createContainer();
      registerMockSnapdService(storeSnap: createSnap(name: 'test'));
      final model = container.read(snapModelProvider('test').notifier);
      final snapData = SnapData(
        name: 'test',
        localSnap: null,
        storeSnap: createSnap(name: 'test'),
      );

      final callback = SnapAction.revert.callback(snapData, model);
      expect(callback, isNull);
    });

    test('update callback is null without a store snap', () async {
      final container = createContainer();
      registerMockSnapdService(localSnap: createSnap(name: 'test'));
      final model = container.read(snapModelProvider('test').notifier);
      final snapData = SnapData(
        name: 'test',
        localSnap: createSnap(name: 'test'),
        storeSnap: null,
      );

      expect(SnapAction.update.callback(snapData, model), isNull);
    });

    test('update callback is available with a store snap', () async {
      final container = createContainer();
      registerMockSnapdService(storeSnap: createSnap(name: 'test'));
      final model = container.read(snapModelProvider('test').notifier);
      final snapData = SnapData(
        name: 'test',
        localSnap: null,
        storeSnap: createSnap(name: 'test'),
      );

      expect(SnapAction.update.callback(snapData, model), isNotNull);
    });

    test(
      'update callback refreshes the snap and moves it from the updates list '
      'to the installed list',
      () async {
        final localSnap = createSnap(
          name: 'test',
          version: '1.0',
          revision: 1,
          trackingChannel: 'latest/stable',
          apps: [const SnapApp(name: 'test')],
        );
        final storeSnap = createSnap(
          name: 'test',
          version: '2.0',
          revision: 2,
          channels: {
            'latest/stable': SnapChannel(
              confinement: SnapConfinement.strict,
              size: 1337,
              releasedAt: DateTime(1970),
              version: '2.0',
            ),
          },
        );
        final service = registerMockSnapdService(
          localSnap: localSnap,
          storeSnap: storeSnap,
          installedSnaps: [localSnap],
          refreshableSnaps: [storeSnap],
        );

        final container = createContainer(
          overrides: [
            localDebsProvider.overrideWith((ref) async => []),
            showLocalSystemAppsProvider.overrideWith((ref) => true),
          ],
        );

        container.listen(installedAppsProvider, (_, _) {});

        final updates = await container.read(snapUpdatesModelProvider.future);
        expect(updates.snaps.snapNames, contains('test'));
        final installedBefore = await container.read(
          installedAppsProvider.future,
        );
        expect(installedBefore.map((a) => a.name), isNot(contains('test')));

        final model = container.read(snapModelProvider('test').notifier);
        final snapData = await container.read(snapModelProvider('test').future);
        expect(snapData.hasUpdate, isTrue);

        final callback = SnapAction.update.callback(snapData, model);
        expect(callback, isNotNull);
        callback!();

        await settle();

        verify(
          service.refresh(
            'test',
            channel: anyNamed('channel'),
            classic: anyNamed('classic'),
          ),
        ).called(1);

        expect(
          container.read(snapUpdatesModelProvider).value!.snaps.snapNames,
          isNot(contains('test')),
        );
        expect(
          container.read(installedAppsProvider).value!.map((a) => a.name),
          contains('test'),
        );
      },
    );

    group('after an update', () {
      final localSnap = createSnap(
        name: 'test',
        version: '1.0',
        revision: 1,
        trackingChannel: 'latest/stable',
        apps: [const SnapApp(name: 'test')],
      );
      final updatedSnap = createSnap(
        name: 'test',
        version: '2.0',
        revision: 2,
        trackingChannel: 'latest/stable',
        apps: [const SnapApp(name: 'test')],
      );

      // Holds back the next load of the local debs, to keep a rebuild running.
      var debsGate = Future<void>.value();

      Future<(ProviderContainer, MockSnapdService)> setUpUpdate() async {
        debsGate = Future<void>.value();
        final storeSnap = createSnap(
          name: 'test',
          version: '2.0',
          revision: 2,
          channels: {
            'latest/stable': SnapChannel(
              confinement: SnapConfinement.strict,
              size: 1337,
              releasedAt: DateTime(1970),
              version: '2.0',
            ),
          },
        );
        final service = registerMockSnapdService(
          localSnap: localSnap,
          storeSnap: storeSnap,
          installedSnaps: [localSnap],
          refreshableSnaps: [storeSnap],
        );
        final container = createContainer(
          overrides: [
            localDebsProvider.overrideWith((ref) async {
              await debsGate;
              return <LocalDebInfo>[];
            }),
            showLocalSystemAppsProvider.overrideWith((ref) => true),
          ],
        );
        container.listen(installedAppsProvider, (_, _) {});
        await container.read(snapUpdatesModelProvider.future);
        await container.read(installedAppsProvider.future);
        await container.read(snapModelProvider('test').future);
        return (container, service);
      }

      String? installedVersion(ProviderContainer container) => container
          .read(installedAppsProvider)
          .value!
          .where((a) => a.name == 'test')
          .map((a) => a is ManageSnapData ? a.snap.version : null)
          .singleOrNull;

      test('the installed row shows the new version', () async {
        final (container, service) = await setUpUpdate();
        // snapd reports the new version once the refresh is done.
        when(service.getSnap(any)).thenAnswer((_) async => updatedSnap);

        final model = container.read(snapModelProvider('test').notifier);
        expect(await model.refresh(removeFromList: true), isTrue);

        expect(installedVersion(container), '2.0');
      });

      test('an unrelated rebuild keeps the new version', () async {
        final (container, service) = await setUpUpdate();
        when(service.getSnap(any)).thenAnswer((_) async => updatedSnap);

        final model = container.read(snapModelProvider('test').notifier);
        await model.refresh(removeFromList: true);
        expect(installedVersion(container), '2.0');

        // Anything that rebuilds the installed list, like another snap
        // getting an update, reads the cached local snaps, still at the old
        // revision.
        container.invalidate(localDebsProvider);
        await container.read(installedAppsProvider.future);

        expect(installedVersion(container), '2.0');
      });

      test('a reloaded local list wins over the remembered update', () async {
        final (container, service) = await setUpUpdate();
        when(service.getSnap(any)).thenAnswer((_) async => updatedSnap);

        final model = container.read(snapModelProvider('test').notifier);
        await model.refresh(removeFromList: true);
        expect(installedVersion(container), '2.0');

        // The snap is reverted to the revision the old cache held, and the
        // local list is reloaded.
        container.invalidate(localSnapsProvider);
        await container.read(installedAppsProvider.future);

        expect(installedVersion(container), '1.0');
      });

      test('an update patched during a rebuild survives it', () async {
        final (container, _) = await setUpUpdate();

        // A rebuild starts and is still waiting for the local debs.
        final gate = Completer<void>();
        debsGate = gate.future;
        container.invalidate(localDebsProvider);
        await settle();

        // What `SnapModel.refresh` does once the update is done.
        container
            .read(snapUpdatesModelProvider.notifier)
            .removeFromList('test');
        container
            .read(installedAppsProvider.notifier)
            .addSnapToList(updatedSnap);
        expect(installedVersion(container), '2.0');

        gate.complete();
        await settle();
        // Applying the filters again shows what the rebuild produced.
        container.read(appSortOrderProvider.notifier).state =
            AppSortOrder.alphabeticalDesc;

        expect(installedVersion(container), '2.0');
      });

      test(
        'reverting shows the reverted version in the installed row',
        () async {
          final (container, service) = await setUpUpdate();
          when(service.getSnap(any)).thenAnswer((_) async => updatedSnap);

          final model = container.read(snapModelProvider('test').notifier);
          await model.refresh(removeFromList: true);
          expect(installedVersion(container), '2.0');

          // snapd goes back to the old revision.
          when(service.getSnap(any)).thenAnswer((_) async => localSnap);
          await container.read(snapModelProvider('test').future);
          await model.revert();
          await settle();

          expect(installedVersion(container), '1.0');
        },
      );

      test('a failed revert keeps the updated version', () async {
        final (container, service) = await setUpUpdate();
        when(service.getSnap(any)).thenAnswer((_) async => updatedSnap);

        final model = container.read(snapModelProvider('test').notifier);
        await model.refresh(removeFromList: true);
        when(service.revert(any)).thenThrow(
          SnapdException(message: 'cannot revert', kind: 'internal-error'),
        );
        await container.read(snapModelProvider('test').future);

        await expectLater(model.revert(), throwsA(isA<SnapdException>()));
        container.invalidate(localDebsProvider);
        await settle();

        expect(installedVersion(container), '2.0');
      });

      test('a failing getSnap does not report the update as failed', () async {
        final (container, service) = await setUpUpdate();
        when(service.getSnap(any)).thenThrow(
          SnapdException(message: 'snapd is busy', kind: 'internal-error'),
        );

        final model = container.read(snapModelProvider('test').notifier);
        expect(await model.refresh(removeFromList: true), isTrue);

        expect(
          container.read(snapUpdatesModelProvider).value!.snaps.snapNames,
          isNot(contains('test')),
        );
        // The pre-update snapshot is shown rather than nothing.
        expect(installedVersion(container), '1.0');
      });
    });
  });
}
