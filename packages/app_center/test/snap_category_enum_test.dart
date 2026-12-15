import 'package:app_center/l10n.dart';
import 'package:app_center/snapd/snapd.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ubuntu_service/ubuntu_service.dart';

void main() {
  tearDown(resetAllServices);

  test(
    'every visible category has a non-empty, distinct English description',
    () {
      final l10n = lookupAppLocalizations(const Locale('en'));
      final descriptions = <String>{};
      for (final category in SnapCategoryEnum.values.where((c) => !c.hidden)) {
        final description = category.description(l10n).trim();
        expect(description, isNotEmpty, reason: category.name);
        expect(descriptions.add(description), isTrue, reason: category.name);
      }
    },
  );
}
