import 'dart:async';
import 'dart:io';

import 'package:app_center/appstream/appstream.dart';
import 'package:app_center/config.dart';
import 'package:app_center/drivers/drivers.dart';
import 'package:app_center/error/error.dart';
import 'package:app_center/l10n.dart';
import 'package:app_center/mapping/mapping.dart';
import 'package:app_center/packagekit/packagekit.dart';
import 'package:app_center/providers/error_stream_provider.dart';
import 'package:app_center/ratings/ratings.dart';
import 'package:app_center/snapd/snapd.dart';
import 'package:app_center/store/store.dart';
import 'package:app_center/system_kind/system_kind.dart';
import 'package:app_center_ratings_client/app_center_ratings_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:github/github.dart';
import 'package:gtk/gtk.dart';
import 'package:material_ui/material_ui.dart';
import 'package:packagekit/packagekit.dart';
import 'package:path/path.dart' as p;
import 'package:snapcraft_launcher/snapcraft_launcher.dart';
import 'package:ubuntu_logger/ubuntu_logger.dart';
import 'package:ubuntu_service/ubuntu_service.dart';
import 'package:xdg_directories/xdg_directories.dart' as xdg;
import 'package:yaru/yaru.dart';

final log = Logger('main');

Future<void> main(List<String> args) async {
  final binaryName = p.basename(Platform.resolvedExecutable);
  Logger.setup(
    path: p.join(
      xdg.dataHome.path,
      binaryName,
      '$binaryName.log',
    ),
  );

  final config = ConfigService();
  config.load();

  final snapd = SnapdService();
  await snapd.loadAuthorization();
  final systemKind = await detectSystemKind(
    snapd: snapd,
    override: config.systemKindOverride,
  );
  log.info('Running on a ${systemKind.name} system');
  registerServiceInstance(systemKind);
  registerServiceInstance(snapd);

  final launcher = PrivilegedDesktopLauncher();
  await launcher.connect();
  registerServiceInstance(launcher);

  final ratings = RatingsService(
    RatingsClient(
      config.ratingServiceUrl,
      config.ratingsServicePort,
      config.ratingsServiceUseTls,
    ),
  );
  registerServiceInstance(config);
  registerServiceInstance(ratings);

  registerService(GitHub.new);
  registerService(() => GtkApplicationNotifier(args));

  final appstream = AppstreamService(systemKind: systemKind);
  // Explicitly ignore the future to continue while appstream is reading the
  // metadata from the disk.
  unawaited(appstream.init());
  registerServiceInstance(appstream);

  registerService(PackageKitClient.new);
  registerService(
    () => PackageKitService(systemKind: systemKind),
    dispose: (service) => service.dispose(),
  );
  registerService(
    () => DebPackageAdapter(
      appstream: getService<AppstreamService>(),
      packageKit: getService<PackageKitService>(),
    ),
  );
  registerService(() => SnapPackageAdapter(snapd: getService<SnapdService>()));
  registerService(
    () => PackageMappingService(
      adapters: [
        getService<DebPackageAdapter>(),
        getService<SnapPackageAdapter>(),
      ],
    ),
  );
  registerService(
    () => PackageRuntimeStateService(
      adapters: [
        getService<DebPackageAdapter>(),
        getService<SnapPackageAdapter>(),
      ],
    ),
  );
  registerService(
    DriversService.new,
    dispose: (service) => service.dispose(),
  );
  registerService(
    ErrorStreamController.new,
    dispose: (controller) => controller.close(),
  );

  await initDefaultLocale();

  await runZonedGuarded(
    () async {
      await YaruWindowTitleBar.ensureInitialized();
      runApp(
        ProviderScope(
          // Don't retry failed providers.
          retry: (_, _) => null,
          observers: [ErrorObserver()],
          child: const StoreApp(),
        ),
      );
    },
    (error, stackTrace) {
      log.error('Error propagated to top-level', error, stackTrace);
      if (error is Exception) {
        getService<ErrorStreamController>().add(error);
      }
    },
  );
}
