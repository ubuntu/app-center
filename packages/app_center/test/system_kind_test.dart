import 'dart:io';

import 'package:app_center/system_kind/system_kind.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:snapd/snapd.dart';
import 'package:ubuntu_service/ubuntu_service.dart';

import 'test_utils.dart';
import 'test_utils.mocks.dart';

SnapdSystemInfoResponse _systemInfo({required bool onClassic}) =>
    SnapdSystemInfoResponse(
      refresh: SnapdSystemRefreshInfo(next: DateTime(2026)),
      onClassic: onClassic,
    );

void main() {
  tearDown(resetAllServices);

  group('detect system kind', () {
    test('on-classic false gives core', () async {
      final snapd = MockSnapdService();
      when(
        snapd.systemInfo(),
      ).thenAnswer((_) async => _systemInfo(onClassic: false));

      expect(await detectSystemKind(snapd: snapd), SystemKind.core);
    });

    test('on-classic true gives classic', () async {
      final snapd = MockSnapdService();
      when(
        snapd.systemInfo(),
      ).thenAnswer((_) async => _systemInfo(onClassic: true));

      expect(await detectSystemKind(snapd: snapd), SystemKind.classic);
    });

    test('a failed system-info call gives classic', () async {
      final snapd = MockSnapdService();
      when(snapd.systemInfo()).thenThrow(const SocketException('no snapd'));

      expect(await detectSystemKind(snapd: snapd), SystemKind.classic);
    });

    test('a core override wins over on-classic true', () async {
      final snapd = MockSnapdService();
      when(
        snapd.systemInfo(),
      ).thenAnswer((_) async => _systemInfo(onClassic: true));

      expect(
        await detectSystemKind(snapd: snapd, override: SystemKind.core),
        SystemKind.core,
      );
      verifyNever(snapd.systemInfo());
    });

    test('a classic override wins over on-classic false', () async {
      final snapd = MockSnapdService();
      when(
        snapd.systemInfo(),
      ).thenAnswer((_) async => _systemInfo(onClassic: false));

      expect(
        await detectSystemKind(snapd: snapd, override: SystemKind.classic),
        SystemKind.classic,
      );
      verifyNever(snapd.systemInfo());
    });
  });

  group('system kind provider', () {
    test('reads the registered system kind', () {
      registerMockSystemKind(SystemKind.core);

      final container = createContainer();

      expect(container.read(systemKindProvider), SystemKind.core);
    });

    test('reads the classic system kind', () {
      registerMockSystemKind(SystemKind.classic);

      final container = createContainer();

      expect(container.read(systemKindProvider), SystemKind.classic);
    });

    test('can be overridden', () {
      final container = createContainer(
        overrides: [systemKindProvider.overrideWithValue(SystemKind.core)],
      );

      expect(container.read(systemKindProvider), SystemKind.core);
    });
  });
}
