import 'package:app_center/appstream/appstream.dart';
import 'package:app_center/system_kind/system_kind.dart';
import 'package:appstream/appstream.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ubuntu_service/ubuntu_service.dart';

/// Searches deb packages. Core Desktop has none, so it finds nothing there.
final appstreamSearchProvider =
    StreamProvider.family<List<AppstreamComponent>, String>((
      ref,
      query,
    ) async* {
      if (ref.watch(systemKindProvider) == SystemKind.core) {
        yield [];
        return;
      }
      final appstream = getService<AppstreamService>();
      if (!appstream.initialized) {
        // Return empty results in order to not slow down the autocompletion, in case
        // the appstream service is still populating the cache.
        yield [];
        await appstream.init();
      }
      yield await appstream.search(query);
    });

/// Like [appstreamSearchProvider], but stays loading until the AppStream cache
/// is ready instead of reporting no results.
final appstreamResultsProvider = FutureProvider.autoDispose
    .family<List<AppstreamComponent>, String>((ref, query) async {
      if (ref.watch(systemKindProvider) == SystemKind.core) return [];
      final appstream = getService<AppstreamService>();
      await appstream.init();
      return appstream.search(query);
    });
