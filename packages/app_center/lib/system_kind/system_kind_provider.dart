import 'package:app_center/system_kind/system_kind_model.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ubuntu_service/ubuntu_service.dart';

/// The [SystemKind] detected at startup. Available synchronously.
final systemKindProvider = Provider<SystemKind>(
  (_) => getService<SystemKind>(),
);
