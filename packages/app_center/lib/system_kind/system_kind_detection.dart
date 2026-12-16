import 'package:app_center/system_kind/system_kind_model.dart';
import 'package:snapd/snapd.dart';
import 'package:ubuntu_logger/ubuntu_logger.dart';

final _log = Logger('system_kind');

/// Detects the [SystemKind] from snapd system-info, unless [override] is set.
///
/// Only an explicit `on-classic: false` gives [SystemKind.core]. Any failure,
/// including a reply that can't be parsed, gives [SystemKind.classic].
Future<SystemKind> detectSystemKind({
  required SnapdClient snapd,
  SystemKind? override,
}) async {
  if (override != null) {
    _log.info('System kind forced to ${override.name}');
    return override;
  }
  try {
    final info = await snapd.systemInfo();
    // snapd.dart defaults a missing `on-classic` to false. snapd always sends
    // the field, and a garbled reply already fails on the required `refresh`.
    // TODO: remove this workaround once canonical/snapd.dart#157 (nullable
    // `onClassic`) is merged and released: bump `snapd` to ^0.8.0, use
    // `info.onClassic == false ? SystemKind.core : SystemKind.classic` and add
    // a test for a missing `on-classic`.
    return info.onClassic ? SystemKind.classic : SystemKind.core;
  } on Object catch (e, s) {
    _log.error('Could not detect the system kind, assuming classic', e, s);
    return SystemKind.classic;
  }
}
