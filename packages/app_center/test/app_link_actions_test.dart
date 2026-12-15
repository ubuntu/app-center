import 'package:app_center/apps/app_details_state.dart';
import 'package:app_center/apps/app_link_actions.dart';
import 'package:app_center/mapping/package_source_descriptor.dart';
import 'package:flutter_test/flutter_test.dart';

AppDetailsViewState _state({
  required PackageFormat active,
  required String sourceId,
  List<FormatOption> formats = const [],
}) => AppDetailsViewState(
  app: const AppSection(
    appId: 'app',
    name: FieldState.unavailable(),
    icon: FieldState.unavailable(),
    summary: FieldState.unavailable(),
    description: FieldState.unavailable(),
    screenshots: FieldState.unavailable(),
    ratings: FieldState.unavailable(),
  ),
  activePackage: ActivePackageSection(
    sourceId: sourceId,
    format: active,
    installState: InstallState.notInstalled,
    reason: ActiveReason.installIntent,
    publisher: const FieldState.unavailable(),
    categories: const FieldState.unavailable(),
    confinement: const FieldState.unavailable(),
  ),
  release: const ReleaseSection(
    version: FieldState.unavailable(),
    size: FieldState.unavailable(),
    releaseDate: FieldState.unavailable(),
  ),
  footer: const FooterSection(
    publisher: FieldState.unavailable(),
    lastUpdated: FieldState.unavailable(),
    license: FieldState.unavailable(),
    ageRating: FieldState.unavailable(),
    languages: FieldState.unavailable(),
    links: FieldState.unavailable(),
    terms: FieldState.unavailable(),
    installDate: FieldState.unavailable(),
  ),
  actions: const ActionsSection(),
  formats: formats,
);

FormatOption _format(
  PackageFormat format,
  String sourceId, {
  String? packageName,
}) => FormatOption(
  sourceId: sourceId,
  format: format,
  installState: InstallState.notInstalled,
  publisher: const FieldState.unavailable(),
  version: const FieldState.unavailable(),
  confinement: const FieldState.unavailable(),
  size: const FieldState.unavailable(),
  releaseDate: const FieldState.unavailable(),
  packageName: packageName,
);

void main() {
  group('shareableSnapName', () {
    test('is the package name of the active snap', () {
      final state = _state(
        active: PackageFormat.snap,
        sourceId: 'snap:testsnap',
        formats: [
          _format(PackageFormat.deb, 'deb:org.test.app', packageName: 'deb'),
          _format(PackageFormat.snap, 'snap:testsnap', packageName: 'named'),
        ],
      );

      expect(state.shareableSnapName, 'named');
    });

    test('falls back to the source id of the active snap', () {
      final state = _state(active: PackageFormat.snap, sourceId: 'snap:foo');

      expect(state.shareableSnapName, 'foo');
    });

    test('is null when the active package is a deb', () {
      final state = _state(
        active: PackageFormat.deb,
        sourceId: 'deb:org.test.app',
        formats: [
          _format(PackageFormat.snap, 'snap:testsnap', packageName: 'testsnap'),
          _format(PackageFormat.deb, 'deb:org.test.app'),
        ],
      );

      expect(state.shareableSnapName, isNull);
    });

    test('is null for an unusable snap source id', () {
      final state = _state(active: PackageFormat.snap, sourceId: 'snap:');

      expect(state.shareableSnapName, isNull);
    });
  });
}
