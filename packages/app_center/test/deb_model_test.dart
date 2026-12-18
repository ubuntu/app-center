import 'dart:async';

import 'package:app_center/deb/deb_model.dart';
import 'package:app_center/packagekit/packagekit_service.dart';
import 'package:appstream/appstream.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:packagekit/packagekit.dart';

import 'test_utils.dart';
import 'test_utils.mocks.dart';

const packageInfo = PackageKitPackageInfo(
  info: PackageKitInfo.available,
  packageId: PackageKitPackageId(name: 'testdeb', version: '1.0'),
  summary: 'summary',
);

const component = AppstreamComponent(
  id: 'testdeb',
  type: AppstreamComponentType.desktopApplication,
  package: 'testdeb-package',
  name: {'C': 'Test Deb Package'},
  summary: {'C': 'Appstream summary'},
);

void main() {
  test('init', () async {
    final packageKit = createMockPackageKitService(packageInfo: packageInfo);
    createMockAppstreamService(component: component);
    final container = ProviderContainer();
    final provider = container.listen(debModelProvider('testdeb'), (_, _) {});

    await expectLater(
      container.read(debModelProvider('testdeb').future),
      completes,
    );

    verify(packageKit.activateService()).called(1);

    expect(provider.read().hasValue, isTrue);
    expect(provider.read().value!.packageInfo, equals(packageInfo));
  });

  test('waits for AppStream to finish loading', () async {
    createMockPackageKitService(packageInfo: packageInfo);
    final appstream = createMockAppstreamService(component: component);
    final container = ProviderContainer();
    container.listen(debModelProvider('testdeb'), (_, _) {});

    await container.read(debModelProvider('testdeb').future);

    verifyInOrder([appstream.init(), appstream.getFromId('testdeb')]);
  });

  test('skips the update check for a package that is not installed', () async {
    final packageKit = createMockPackageKitService(packageInfo: packageInfo);
    createMockAppstreamService(component: component);
    final container = ProviderContainer();
    container.listen(debModelProvider('testdeb'), (_, _) {});

    final data = await container.read(debModelProvider('testdeb').future);

    expect(data.hasUpdate, isFalse);
    verifyNever(packageKit.getUpdateDetails(any));
  });

  test('install', () async {
    final packageKit = createMockPackageKitService(
      packageInfo: packageInfo,
      transactionId: 42,
    );
    createMockAppstreamService(component: component);
    final container = ProviderContainer();
    container.listen(debModelProvider('testdeb'), (_, _) {});

    await expectLater(
      container.read(debModelProvider('testdeb').future),
      completes,
    );

    await container.read(debModelProvider('testdeb').notifier).installDeb();

    verify(
      packageKit.install(
        const PackageKitPackageId(
          name: 'testdeb',
          version: '1.0',
        ),
        onlyTrusted: true,
      ),
    ).called(1);
  });

  test('install drops the trusted-only flag for untrusted packages', () async {
    final packageKit = createMockPackageKitService(
      packageInfo: packageInfo,
      transactionId: 42,
    );
    when(packageKit.isTrusted(any)).thenAnswer((_) async => false);
    createMockAppstreamService(component: component);
    final container = ProviderContainer();
    container.listen(debModelProvider('testdeb'), (_, _) {});
    await container.read(debModelProvider('testdeb').future);

    await container.read(debModelProvider('testdeb').notifier).installDeb();

    verify(
      packageKit.install(any, onlyTrusted: false),
    ).called(1);
  });

  test('update', () async {
    final packageKit = createMockPackageKitService(
      packageInfo: packageInfo,
      transactionId: 42,
      packageUpdates: PackageKitUpdateDetailEvent(
        packageId: packageInfo.packageId,
      ),
    );
    createMockAppstreamService(component: component);
    final container = ProviderContainer();
    container.listen(debModelProvider('testdeb'), (_, _) {});

    await expectLater(
      container.read(debModelProvider('testdeb').future),
      completes,
    );

    await container.read(debModelProvider('testdeb').notifier).updateDeb();

    verify(
      packageKit.update(
        const PackageKitPackageId(
          name: 'testdeb',
          version: '1.0',
        ),
        onlyTrusted: true,
      ),
    ).called(1);
  });

  test('update drops the trusted-only flag for untrusted packages', () async {
    final packageKit = createMockPackageKitService(
      packageInfo: packageInfo,
      transactionId: 42,
      packageUpdates: PackageKitUpdateDetailEvent(
        packageId: packageInfo.packageId,
      ),
    );
    when(packageKit.isTrusted(any)).thenAnswer((_) async => false);
    createMockAppstreamService(component: component);
    final container = ProviderContainer();
    container.listen(debModelProvider('testdeb'), (_, _) {});
    await container.read(debModelProvider('testdeb').future);

    await container.read(debModelProvider('testdeb').notifier).updateDeb();

    verify(packageKit.update(any, onlyTrusted: false)).called(1);
  });

  test('update uses the update candidate, not the installed version', () async {
    const candidate = PackageKitPackageId(name: 'testdeb', version: '2.0');
    const installed = PackageKitPackageInfo(
      info: PackageKitInfo.installed,
      packageId: PackageKitPackageId(name: 'testdeb', version: '1.0'),
      summary: 'summary',
    );
    final packageKit = createMockPackageKitService(
      packageInfo: installed,
      transactionId: 42,
      packageUpdates: PackageKitUpdateDetailEvent(
        packageId: installed.packageId,
        updates: [candidate],
      ),
      availableUpdates: [
        const PackageKitPackageInfo(
          info: PackageKitInfo.normal,
          packageId: candidate,
          summary: 'update',
        ),
      ],
      resolveMap: {'testdeb-package': installed, 'testdeb': installed},
    );
    // Only the candidate is reported as untrusted.
    when(packageKit.isTrusted(any)).thenAnswer((_) async => false);
    when(
      packageKit.isTrusted(installed.packageId),
    ).thenAnswer((_) async => true);
    createMockAppstreamService(component: component);
    final container = ProviderContainer();
    container.listen(debModelProvider('testdeb'), (_, _) {});
    await container.read(debModelProvider('testdeb').future);

    await container.read(debModelProvider('testdeb').notifier).updateDeb();

    verify(packageKit.isTrusted(candidate)).called(1);
    verify(packageKit.update(candidate, onlyTrusted: false)).called(1);
    verifyNever(
      packageKit.update(
        installed.packageId,
        onlyTrusted: anyNamed('onlyTrusted'),
      ),
    );
  });

  group('while the trust check is running', () {
    late MockPackageKitService packageKit;
    late Completer<bool> check;
    late ProviderContainer container;

    setUp(() async {
      packageKit = createMockPackageKitService(
        packageInfo: packageInfo,
        transactionId: 42,
        packageUpdates: PackageKitUpdateDetailEvent(
          packageId: packageInfo.packageId,
        ),
      );
      check = Completer<bool>();
      when(packageKit.isTrusted(any)).thenAnswer((_) => check.future);
      createMockAppstreamService(component: component);
      container = ProviderContainer();
      container.listen(debModelProvider('testdeb'), (_, _) {});
      await container.read(debModelProvider('testdeb').future);
    });

    test('the page is preparing and a second action does nothing', () async {
      final notifier = container.read(debModelProvider('testdeb').notifier);

      final first = notifier.updateDeb();
      await settle();
      expect(
        container.read(debModelProvider('testdeb')).value!.isPreparing,
        isTrue,
      );

      expect(
        await notifier.updateDeb(),
        PackageKitMutationOutcome.cancelled,
      );
      expect(
        await notifier.installDeb(),
        PackageKitMutationOutcome.cancelled,
      );

      check.complete(true);
      expect(await first, PackageKitMutationOutcome.success);
      verify(packageKit.isTrusted(any)).called(1);
      verify(packageKit.update(any, onlyTrusted: true)).called(1);
      verifyNever(
        packageKit.install(any, onlyTrusted: anyNamed('onlyTrusted')),
      );
    });

    test('cancelling does not start the update', () async {
      final notifier = container.read(debModelProvider('testdeb').notifier);

      final update = notifier.updateDeb();
      await settle();
      await notifier.cancelTransaction();
      expect(
        container.read(debModelProvider('testdeb')).value!.isPreparing,
        isFalse,
      );
      check.complete(true);

      expect(await update, PackageKitMutationOutcome.cancelled);
      verifyNever(packageKit.update(any, onlyTrusted: anyNamed('onlyTrusted')));
    });

    test('cancelling does not start the install', () async {
      final notifier = container.read(debModelProvider('testdeb').notifier);

      final install = notifier.installDeb();
      await settle();
      await notifier.cancelTransaction();
      check.complete(true);

      expect(await install, PackageKitMutationOutcome.cancelled);
      verifyNever(
        packageKit.install(any, onlyTrusted: anyNamed('onlyTrusted')),
      );
    });
  });

  test('hasUpdate when an installable update exists', () async {
    const updateId = PackageKitPackageId(name: 'testdeb', version: '2.0');
    const installed = PackageKitPackageInfo(
      info: PackageKitInfo.installed,
      packageId: PackageKitPackageId(name: 'testdeb', version: '1.0'),
      summary: 'summary',
    );
    final packageKit = createMockPackageKitService(
      packageInfo: installed,
      packageUpdates: PackageKitUpdateDetailEvent(
        packageId: installed.packageId,
        updates: [updateId],
      ),
      availableUpdates: [
        const PackageKitPackageInfo(
          info: PackageKitInfo.normal,
          packageId: updateId,
          summary: 'update',
        ),
      ],
      resolveMap: {'testdeb-package': installed, 'testdeb': installed},
    );
    createMockAppstreamService(component: component);
    final container = ProviderContainer();
    container.listen(debModelProvider('testdeb'), (_, _) {});

    await expectLater(
      container.read(debModelProvider('testdeb').future),
      completes,
    );

    expect(
      container.read(debModelProvider('testdeb')).value!.hasUpdate,
      isTrue,
    );
    expect(
      container.read(debModelProvider('testdeb')).value!.updatePackageId,
      updateId,
    );

    final outcome = await container
        .read(debModelProvider('testdeb').notifier)
        .updateDeb(updateId: updateId);
    expect(outcome, PackageKitMutationOutcome.success);
    verify(packageKit.update(updateId, onlyTrusted: true)).called(1);
  });

  test('no hasUpdate when the update is blocked (phased)', () async {
    /* Blocked updates are filtered out of PackageKitService.getUpdates, so
       an update listed only in getUpdateDetails must not mark the deb as
       updatable. */
    const updateId = PackageKitPackageId(name: 'testdeb', version: '2.0');
    const installed = PackageKitPackageInfo(
      info: PackageKitInfo.installed,
      packageId: PackageKitPackageId(name: 'testdeb', version: '1.0'),
      summary: 'summary',
    );
    final packageKit = createMockPackageKitService(
      packageInfo: installed,
      packageUpdates: PackageKitUpdateDetailEvent(
        packageId: installed.packageId,
        updates: [updateId],
      ),
      availableUpdates: [],
    );
    createMockAppstreamService(component: component);
    final container = ProviderContainer();
    container.listen(debModelProvider('testdeb'), (_, _) {});

    await expectLater(
      container.read(debModelProvider('testdeb').future),
      completes,
    );

    expect(
      container.read(debModelProvider('testdeb')).value!.hasUpdate,
      isFalse,
    );
    verify(packageKit.getUpdateDetails(installed.packageId)).called(1);
  });

  test('remove', () async {
    final packageKit = createMockPackageKitService(
      packageInfo: packageInfo,
      transactionId: 42,
    );
    createMockAppstreamService(component: component);
    final container = ProviderContainer();
    container.listen(debModelProvider('testdeb'), (_, _) {});

    await expectLater(
      container.read(debModelProvider('testdeb').future),
      completes,
    );

    await container.read(debModelProvider('testdeb').notifier).removeDeb();

    verify(
      packageKit.remove(
        const PackageKitPackageId(
          name: 'testdeb',
          version: '1.0',
        ),
        allowDeps: true,
      ),
    ).called(1);
  });

  test('error stream', () async {
    createMockPackageKitService(
      packageInfo: packageInfo,
      errorStream: Stream.value(
        const PackageKitServiceError(
          code: PackageKitError.noNetwork,
          details: 'error details',
        ),
      ),
    );
    createMockAppstreamService(component: component);
    final container = ProviderContainer();
    final provider = container.listen(debModelProvider('testdeb'), (_, _) {});

    await expectLater(
      container.read(debModelProvider('testdeb').future),
      completes,
    );

    expect(provider.read().value?.error, isNotNull);
    expect(
      provider.read().value!.error!.code,
      equals(PackageKitError.noNetwork),
    );
    expect(
      provider.read().value!.error!.details,
      equals('error details'),
    );
  });

  test('cancelled transaction is not reported as an error', () async {
    final packageKit = createMockPackageKitService(
      packageInfo: packageInfo,
      transactionId: 42,
    );
    when(packageKit.waitTransaction(any)).thenAnswer(
      (_) async =>
          throw PackageKitTransactionCancelled('Transaction 42 was cancelled'),
    );
    createMockAppstreamService(component: component);
    final container = ProviderContainer();
    final states = <DebData>[];
    container.listen(debModelProvider('testdeb'), (_, next) {
      if (next.hasValue) states.add(next.value!);
    });

    await expectLater(
      container.read(debModelProvider('testdeb').future),
      completes,
    );

    await container.read(debModelProvider('testdeb').notifier).installDeb();

    expect(
      states.any((s) => s.activeTransactionId == 42),
      isTrue,
    );
    expect(states.any((s) => s.error != null), isFalse);
  });

  test(
    'cancelTransaction during in-flight install clears state without error',
    () async {
      final packageKit = createMockPackageKitService(
        packageInfo: packageInfo,
        transactionId: 42,
      );
      /* PackageKit answers Cancel by finishing the transaction with
         PackageKitExit.cancelled, which waitTransaction surfaces as
         PackageKitTransactionCancelled. */
      final waitCompleter = Completer<void>();
      when(
        packageKit.waitTransaction(any),
      ).thenAnswer((_) => waitCompleter.future);
      when(packageKit.cancelTransaction(any)).thenAnswer((_) async {
        waitCompleter.completeError(
          PackageKitTransactionCancelled('Transaction 42 was cancelled'),
        );
        return true;
      });
      createMockAppstreamService(component: component);
      final container = ProviderContainer();
      final states = <DebData>[];
      container.listen(debModelProvider('testdeb'), (_, next) {
        if (next.hasValue) states.add(next.value!);
      });

      await expectLater(
        container.read(debModelProvider('testdeb').future),
        completes,
      );

      final installFuture = container
          .read(debModelProvider('testdeb').notifier)
          .installDeb();
      // Let installDeb() reach the waitTransaction() await.
      await Future<void>.delayed(Duration.zero);
      expect(
        container.read(debModelProvider('testdeb')).value!.activeTransactionId,
        equals(42),
      );

      await container
          .read(debModelProvider('testdeb').notifier)
          .cancelTransaction();
      await installFuture;

      verify(packageKit.cancelTransaction(42)).called(1);
      expect(states.any((s) => s.error != null), isFalse);
      expect(states.last.activeTransactionId, isNull);
    },
  );

  test('a refused cancel keeps the transaction', () async {
    final packageKit = createMockPackageKitService(
      packageInfo: packageInfo,
      transactionId: 42,
    );
    final waitCompleter = Completer<void>();
    when(
      packageKit.waitTransaction(any),
    ).thenAnswer((_) => waitCompleter.future);
    when(packageKit.cancelTransaction(any)).thenAnswer((_) async => false);
    createMockAppstreamService(component: component);
    final container = ProviderContainer();
    container.listen(debModelProvider('testdeb'), (_, _) {});
    await container.read(debModelProvider('testdeb').future);
    final notifier = container.read(debModelProvider('testdeb').notifier);

    final install = notifier.installDeb();
    await settle();
    await notifier.cancelTransaction();

    expect(
      container.read(debModelProvider('testdeb')).value!.activeTransactionId,
      equals(42),
    );
    waitCompleter.complete();
    await install;
  });

  test('failed transaction reports error and clears transaction', () async {
    final packageKit = createMockPackageKitService(
      packageInfo: packageInfo,
      transactionId: 42,
    );
    when(packageKit.waitTransaction(any)).thenAnswer(
      (_) async => throw PackageKitTransactionError(
        'Transaction 42 exited with exit failed',
      ),
    );
    createMockAppstreamService(component: component);
    final container = ProviderContainer();
    final states = <DebData>[];
    container.listen(debModelProvider('testdeb'), (_, next) {
      if (next.hasValue) states.add(next.value!);
    });

    await expectLater(
      container.read(debModelProvider('testdeb').future),
      completes,
    );

    await container.read(debModelProvider('testdeb').notifier).installDeb();

    expect(
      states.any(
        (s) => s.error != null && s.activeTransactionId == null,
      ),
      isTrue,
    );
    final errorState = states.firstWhere((s) => s.error != null);
    expect(errorState.error!.code, equals(PackageKitError.internalError));
  });

  test('successful transaction clears transaction without error', () async {
    createMockPackageKitService(
      packageInfo: packageInfo,
      transactionId: 42,
    );
    createMockAppstreamService(component: component);
    final container = ProviderContainer();
    final states = <DebData>[];
    container.listen(debModelProvider('testdeb'), (_, next) {
      if (next.hasValue) states.add(next.value!);
    });

    await expectLater(
      container.read(debModelProvider('testdeb').future),
      completes,
    );

    await container.read(debModelProvider('testdeb').notifier).installDeb();

    expect(states.any((s) => s.activeTransactionId == 42), isTrue);
    expect(states.any((s) => s.error != null), isFalse);
  });

  test(
    'keeps the transaction active until the refreshed state is ready',
    () async {
      final packageKit = createMockPackageKitService(
        packageInfo: packageInfo,
        transactionId: 42,
      );
      const installedInfo = PackageKitPackageInfo(
        info: PackageKitInfo.installed,
        packageId: PackageKitPackageId(name: 'testdeb', version: '1.0'),
        summary: 'summary',
      );
      final refreshResolve = Completer<void>();
      var resolveCalls = 0;
      when(packageKit.resolve(any)).thenAnswer((invocation) async {
        final names = invocation.positionalArguments.first as List<String>;
        if (++resolveCalls > 1) await refreshResolve.future;
        return {
          for (final name in names)
            name: resolveCalls > 1 ? installedInfo : packageInfo,
        };
      });
      createMockAppstreamService(component: component);
      final container = ProviderContainer();
      final states = <AsyncValue<DebData>>[];
      container.listen(
        debModelProvider('testdeb'),
        (_, next) => states.add(next),
      );

      await container.read(debModelProvider('testdeb').future);
      await container.read(debModelProvider('testdeb').notifier).installDeb();
      // Let the rebuild reach the pending resolve().
      await Future<void>.delayed(Duration.zero);

      // Stale data must not be shown without an active transaction.
      expect(resolveCalls, equals(2));
      final current = container.read(debModelProvider('testdeb'));
      expect(current.value!.packageInfo, equals(packageInfo));
      expect(current.value!.activeTransactionId, equals(42));

      refreshResolve.complete();
      final refreshed = await container.read(
        debModelProvider('testdeb').future,
      );

      expect(refreshed.isInstalled, isTrue);
      expect(refreshed.activeTransactionId, isNull);
      final staleWithoutTransaction = states.where(
        (s) =>
            s.hasValue &&
            s.value!.packageInfo == packageInfo &&
            s.value!.activeTransactionId == null &&
            !s.value!.isPreparing,
      );
      // Only the initial state may carry the stale package info without a transaction.
      expect(staleWithoutTransaction.length, equals(1));
    },
  );
}
