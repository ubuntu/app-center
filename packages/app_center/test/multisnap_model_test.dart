import 'package:app_center/snapd/multisnap_model.dart';
import 'package:app_center/snapd/snapd.dart';
import 'package:app_center/system_kind/system_kind.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:snapd/snapd.dart';
import 'package:ubuntu_service/ubuntu_service.dart';

import 'test_utils.dart';

final storeSnap = createSnap(
  name: 'testsnap',
  title: 'Testsnap',
  publisher: const SnapPublisher(id: '', displayName: 'testPublisher'),
  version: '1.0.0',
  website: 'https://example.com',
  confinement: SnapConfinement.strict,
  license: 'MIT',
  description: 'this is the **description**',
  downloadSize: 1337,
  channels: {
    'latest/stable': SnapChannel(
      confinement: SnapConfinement.strict,
      size: 1337,
      releasedAt: DateTime(1970),
      version: '1.0.0',
    ),
    'latest/edge': SnapChannel(
      confinement: SnapConfinement.classic,
      size: 31337,
      releasedAt: DateTime(1970, 1, 2),
      version: '2.0.0',
    ),
  },
);

void main() {
  tearDown(resetAllServices);

  test('install-many', () async {
    registerMockSystemKind(SystemKind.classic);
    final service = registerMockSnapdService(
      storeSnap: storeSnap,
      storeSnapsCount: SnapCategoryEnum.gameDev.featuredSnapNames!.length,
    );
    final model = MultiSnapModel(
      snapd: service,
      category: SnapCategoryEnum.gameDev,
    );
    await model.init();

    await model.installAll();

    verify(
      service.installMany(
        List<String>.from(
          List<String>.generate(
            SnapCategoryEnum.gameDev.featuredSnapNames!.length,
            (index) => 'testsnap',
          ),
        ),
      ),
    ).called(1);
  });

  test('core installs only the featured snaps that loaded', () async {
    registerMockSystemKind(SystemKind.core);
    final names = SnapCategoryEnum.gameDev.featuredSnapNames!;
    final loaded = [
      for (final name in names.skip(1)) storeSnap.copyWith(name: name),
    ];
    final service = registerMockSnapdService();
    when(service.getStoreSnaps(any)).thenAnswer(
      (_) => Stream.fromIterable([loaded.take(1).toList(), loaded]),
    );
    final model = MultiSnapModel(
      snapd: service,
      category: SnapCategoryEnum.gameDev,
    );
    await model.init();
    await pumpEventQueue();

    await model.installAll();

    verify(service.installMany(names.skip(1).toList())).called(1);
  });
}
