import 'package:app_center/store/store_routes.dart';
import 'package:app_center/system_kind/system_kind.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('route of', () {
    const root = RouteSettings(name: '/');
    expect(StoreRoutes.routeOf(root), equals('/'));
    expect(StoreRoutes.isSnap(root), isFalse);
    expect(StoreRoutes.snapOf(root), isNull);
    expect(StoreRoutes.isSearch(root), isFalse);
    expect(StoreRoutes.queryOf(root), isNull);
    expect(StoreRoutes.categoryOf(root), isNull);
    expect(StoreRoutes.isDeb(root), isFalse);
    expect(StoreRoutes.debOf(root), isNull);

    const snap = RouteSettings(name: '/snap?snap=foo');
    expect(StoreRoutes.routeOf(snap), equals('/snap'));
    expect(StoreRoutes.isSnap(snap), isTrue);
    expect(StoreRoutes.snapOf(snap), equals('foo'));
    expect(StoreRoutes.isSearch(snap), isFalse);
    expect(StoreRoutes.queryOf(snap), isNull);
    expect(StoreRoutes.categoryOf(snap), isNull);
    expect(StoreRoutes.isDeb(snap), isFalse);
    expect(StoreRoutes.debOf(snap), isNull);

    const search = RouteSettings(name: '/search?query=bar&category=qux');
    expect(StoreRoutes.routeOf(search), equals('/search'));
    expect(StoreRoutes.isSnap(search), isFalse);
    expect(StoreRoutes.snapOf(search), isNull);
    expect(StoreRoutes.isSearch(search), isTrue);
    expect(StoreRoutes.queryOf(search), equals('bar'));
    expect(StoreRoutes.categoryOf(search), equals('qux'));
    expect(StoreRoutes.isDeb(search), isFalse);
    expect(StoreRoutes.debOf(search), isNull);

    const searchSnap = RouteSettings(name: '/snap?query=bar&snap=foo');
    expect(StoreRoutes.routeOf(searchSnap), equals('/snap'));
    expect(StoreRoutes.isSnap(searchSnap), isTrue);
    expect(StoreRoutes.snapOf(searchSnap), equals('foo'));
    expect(StoreRoutes.isSearch(searchSnap), isFalse);
    expect(StoreRoutes.queryOf(searchSnap), equals('bar'));
    expect(StoreRoutes.categoryOf(searchSnap), isNull);
    expect(StoreRoutes.isDeb(searchSnap), isFalse);
    expect(StoreRoutes.debOf(searchSnap), isNull);

    const deb = RouteSettings(name: '/deb?deb=baz');
    expect(StoreRoutes.routeOf(deb), equals('/deb'));
    expect(StoreRoutes.isSnap(deb), isFalse);
    expect(StoreRoutes.snapOf(deb), isNull);
    expect(StoreRoutes.isSearch(deb), isFalse);
    expect(StoreRoutes.queryOf(deb), isNull);
    expect(StoreRoutes.categoryOf(deb), isNull);
    expect(StoreRoutes.isDeb(deb), isTrue);
    expect(StoreRoutes.debOf(deb), equals('baz'));
  });

  test('named route', () {
    expect(StoreRoutes.namedRoute('/'), equals('/'));
    expect(StoreRoutes.namedRoute('/foo'), equals('/foo'));
    expect(
      StoreRoutes.namedRoute('/foo', {'bar': 'baz'}),
      equals('/foo?bar=baz'),
    );

    expect(StoreRoutes.namedSnap(name: 'foo'), equals('/snap?snap=foo'));
    expect(
      StoreRoutes.namedSearch(query: 'bar', category: 'qux'),
      equals('/search?query=bar&category=qux'),
    );
    expect(
      StoreRoutes.namedSearchSnap(query: 'bar', name: 'foo'),
      equals('/snap?snap=foo&query=bar'),
    );
    expect(StoreRoutes.namedDeb(id: 'baz'), equals('/deb?deb=baz'));
  });

  group('redirect', () {
    const debAndCodecRoutes = [
      '/deb?deb=foo',
      '/local-deb?local-deb=%2Fpath%2Fto%2Flocal.deb',
      '/gstreamer?resources=foo%7Cbar',
      '/mediaSupport',
    ];
    const otherRoutes = [
      '/snap?snap=foo',
      '/search?query=foo',
      '/manage',
      '/addons',
      '/additionalDrivers',
      '/externalTools',
      '/explore',
    ];

    for (final route in debAndCodecRoutes) {
      test('$route goes to the start page on core', () {
        expect(StoreRoutes.redirect(route, SystemKind.core), isNull);
      });

      test('$route is kept on classic', () {
        expect(StoreRoutes.redirect(route, SystemKind.classic), route);
      });
    }

    for (final route in otherRoutes) {
      test('$route is kept on core', () {
        expect(StoreRoutes.redirect(route, SystemKind.core), route);
      });
    }

    test('no route stays no route', () {
      expect(StoreRoutes.redirect(null, SystemKind.core), isNull);
      expect(StoreRoutes.redirect(null, SystemKind.classic), isNull);
    });
  });
}
