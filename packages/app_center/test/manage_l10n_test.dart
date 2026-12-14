import 'package:app_center/manage/manage_l10n.dart';
import 'package:flutter_test/flutter_test.dart';

import 'test_utils.dart';

void main() {
  testWidgets('formats recent update ages without showing zero days', (
    tester,
  ) async {
    await tester.pumpApp((_) => const SizedBox());
    final l10n = tester.l10n;

    expect(
      const Duration(minutes: 20).managePageUpdateSinceDateTimeAgo(l10n),
      'Updated less than an hour ago',
    );
    expect(
      const Duration(hours: 5).managePageUpdateSinceDateTimeAgo(l10n),
      'Updated 5 hours ago',
    );
    expect(
      const Duration(days: 2).managePageUpdateSinceDateTimeAgo(l10n),
      'Updated 2 days ago',
    );
  });
}
