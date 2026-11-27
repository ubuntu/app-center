import 'package:app_center/config.dart';
import 'package:app_center/system_kind/system_kind.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('default values', () {
    final configService = ConfigService();
    configService.load();
    expect(configService.ratingServiceUrl, equals('localhost'));
    expect(configService.ratingsServicePort, equals(8080));
    expect(configService.ratingsServiceUseTls, isFalse);
  });

  test('custom values', () {
    final configService = ConfigService(
      env: {
        'RATINGS_SERVICE_URL': 'test.url',
        'RATINGS_SERVICE_PORT': '443',
        'RATINGS_SERVICE_USE_TLS': 'true',
      },
    );
    configService.load();
    expect(configService.ratingServiceUrl, equals('test.url'));
    expect(configService.ratingsServicePort, equals(443));
    expect(configService.ratingsServiceUseTls, isTrue);
  });

  group('system kind override', () {
    ConfigService load(Map<String, String> env) =>
        ConfigService(env: env)..load();

    test('is unset by default', () {
      expect(load({}).systemKindOverride, isNull);
    });

    test('forces classic', () {
      expect(
        load({'APP_CENTER_SYSTEM_KIND': 'classic'}).systemKindOverride,
        SystemKind.classic,
      );
    });

    test('forces core', () {
      expect(
        load({'APP_CENTER_SYSTEM_KIND': 'core'}).systemKindOverride,
        SystemKind.core,
      );
    });

    test('ignores unknown values', () {
      expect(
        load({'APP_CENTER_SYSTEM_KIND': 'bogus'}).systemKindOverride,
        isNull,
      );
    });
  });
}
