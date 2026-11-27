import 'package:app_center/system_kind/system_kind.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ubuntu_service/ubuntu_service.dart';

import 'test_utils.dart';

void main() {
  tearDown(resetAllServices);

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
