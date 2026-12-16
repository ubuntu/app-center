import 'package:app_center/gstreamer/gstreamer_resource.dart';
import 'package:app_center/system_kind/system_kind.dart';
import 'package:flutter/widgets.dart';
import 'package:ubuntu_logger/ubuntu_logger.dart';

final _log = Logger('store_routes');

abstract class StoreRoutes {
  static const explore = '/explore';
  static const deb = '/deb';
  static const localDeb = '/local-deb';
  static const snap = '/snap';
  static const manage = '/manage';
  static const search = '/search';
  static const externalTools = '/externalTools';
  static const addons = '/addons';
  static const additionalDrivers = '/additionalDrivers';
  static const mediaSupport = '/mediaSupport';
  static const gstreamer = '/gstreamer';

  static bool isSnap(RouteSettings route) => routeOf(route) == snap;
  static bool isSearch(RouteSettings route) => routeOf(route) == search;
  static bool isDeb(RouteSettings route) => routeOf(route) == deb;

  /// Returns [route], or `null` for the start page when [route] can't be
  /// shown on [kind]. Core Desktop has no debs and no codec installer.
  static String? redirect(String? route, SystemKind kind) {
    if (route == null || kind != SystemKind.core) return route;
    final path = Uri.tryParse(route)?.path;
    if (const {deb, localDeb, gstreamer, mediaSupport}.contains(path)) {
      _log.info('Showing the start page instead of $route on Core Desktop');
      return null;
    }
    return route;
  }

  static String routeOf(RouteSettings route) =>
      Uri.parse(route.name ?? '').path;

  static String? categoryOf(RouteSettings route) =>
      Uri.parse(route.name ?? '').queryParameters['category'];

  static String? debOf(RouteSettings route) =>
      Uri.parse(route.name ?? '').queryParameters['deb'];

  static String? localDebOf(RouteSettings route) =>
      Uri.parse(route.name ?? '').queryParameters['local-deb'];

  static String? snapOf(RouteSettings route) =>
      Uri.parse(route.name ?? '').queryParameters['snap'];

  static String? queryOf(RouteSettings route) =>
      Uri.parse(route.name ?? '').queryParameters['query'];

  static List<GstResource> gstResourcesOf(RouteSettings route) =>
      (Uri.parse(route.name ?? '').queryParametersAll['resources'] ?? [])
          .map((item) => item.split('|'))
          .where((parts) => parts.length >= 2)
          .map((parts) => (name: parts[0], id: parts[1]))
          .toList();

  static String namedRoute(String path, [Map<String, dynamic>? params]) {
    return Uri(path: path, queryParameters: params).toString();
  }

  static String namedDeb({required String id}) {
    return namedRoute(StoreRoutes.deb, {'deb': id});
  }

  static String namedLocalDeb({required String path}) {
    return namedRoute(StoreRoutes.localDeb, {'local-deb': path});
  }

  static String namedSnap({required String name}) {
    return namedRoute(StoreRoutes.snap, {'snap': name});
  }

  static String namedSearch({String? query, String? category}) {
    return namedRoute(StoreRoutes.search, {
      'query': ?query,
      'category': ?category,
    });
  }

  static String namedSearchSnap({
    required String name,
    String? query,
    String? category,
  }) {
    return namedRoute(StoreRoutes.snap, {
      'snap': name,
      'query': ?query,
      'category': ?category,
    });
  }

  static String namedGStreamer({required List<String> resources}) {
    return namedRoute(StoreRoutes.gstreamer, {'resources': resources});
  }
}
