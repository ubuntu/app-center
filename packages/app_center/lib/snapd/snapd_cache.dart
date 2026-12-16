import 'dart:async';
import 'dart:isolate';

import 'package:app_center/providers/file_system_provider.dart';
import 'package:app_center/snapd/cache_file.dart';
import 'package:app_center/snapd/snapd.dart';
import 'package:app_center/system_kind/system_kind.dart';
import 'package:collection/collection.dart';
import 'package:file/file.dart';
import 'package:file/local.dart';
import 'package:meta/meta.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:snapd/snapd.dart';
import 'package:ubuntu_service/ubuntu_service.dart';

part 'snapd_cache.g.dart';

mixin SnapdCache on SnapdClient {
  @visibleForTesting
  final FileSystem defaultFileSystem = const LocalFileSystem();

  Stream<List<Snap>> getCategory(
    String name, {
    Duration expiry = const Duration(days: 1),
    @visibleForTesting FileSystem? fileSystem,
  }) async* {
    final file = CacheFile.fromFileName(
      'category-$name',
      expiry: expiry,
      fileSystem: fileSystem ?? defaultFileSystem,
    );
    if (file.existsSync()) {
      final snaps = await file.readSnapList();
      if (snaps != null) yield snaps;
    }
    if (!file.isValidSync()) {
      final snaps = await find(category: name);
      yield snaps;
      await Isolate.run(() async {
        file.writeSnapListSync(snaps);
        for (final snap in snaps) {
          final snapFile = CacheFile.fromFileName('snap-${snap.name}');
          if (!snapFile.existsSync()) {
            snapFile.writeSnapSync(snap);
          }
        }
      });
    }
  }

  /// Fetches the snaps given by [names] from the store. First yields a list of
  /// cached snaps, where available, and continues to fetch them from the store in
  /// case the cached files are missing/expired or the channel information is
  /// missing.
  ///
  /// On [SystemKind.core], Classic-confinement snaps are left out.
  Stream<List<Snap>> getStoreSnaps(
    List<String> names, {
    Duration expiry = const Duration(minutes: 1),
    @visibleForTesting FileSystem? fileSystem,
  }) async* {
    final hideClassic = getService<SystemKind>() == SystemKind.core;
    List<Snap> visible(Iterable<Snap?> snaps) => snaps.nonNulls
        .where(
          (snap) => !hideClassic || snap.confinement != SnapConfinement.classic,
        )
        .toList();

    // Read and yield cached snaps
    final cacheFiles = {
      for (final name in names)
        name: CacheFile.fromFileName(
          'snap-$name',
          expiry: expiry,
          fileSystem: fileSystem ?? defaultFileSystem,
        ),
    };
    final cachedSnaps = Map.fromEntries(
      await Future.wait(
        cacheFiles.entries.map(
          (e) async => MapEntry(
            e.key,
            e.value.existsSync() ? await e.value.readSnap() : null,
          ),
        ),
      ),
    );
    yield visible(cachedSnaps.values);

    // Fetch and yield snaps from the store if necessary
    final writeToCache = <String, Snap>{};
    final storeSnaps = await Future.wait(
      cachedSnaps.entries.map(
        (e) async {
          if ((e.value?.channels.isEmpty ?? true) ||
              !cacheFiles[e.key]!.isValidSync()) {
            try {
              // snapd may leave out a snap that can't be installed here.
              final snap = await find(
                name: e.key,
              ).then((r) => r.singleOrNull);
              if (snap == null) return null;
              writeToCache[e.key] = snap;
              return snap;
            } on SnapdException catch (e) {
              if (e.kind == 'snap-not-found') {
                return null;
              } else {
                rethrow;
              }
            }
          } else {
            return e.value;
          }
        },
      ),
    );
    yield visible(storeSnaps);

    // Save fetched snaps in the cache
    for (final e in writeToCache.entries) {
      await cacheFiles[e.key]!.write(e.value);
    }
  }
}

/// Snaps snapd returned to any caller in the app.
sealed class SnapdResult {
  const SnapdResult();
}

final class FoundSnaps extends SnapdResult {
  const FoundSnaps(this.snaps, {this.name});

  final List<Snap> snaps;
  // Set for a lookup by exact name.
  final String? name;
}

final class LocalSnap extends SnapdResult {
  const LocalSnap(this.name, this.snap);

  final String name;
  // Null when the snap is not installed.
  final Snap? snap;
}

final class InstalledSnaps extends SnapdResult {
  const InstalledSnaps(this.snaps);

  final List<Snap> snaps;
}

/// Reports what snapd returns, so it can be shown before a page's own
/// requests finish.
mixin SnapdResults on SnapdClient {
  final _results = StreamController<SnapdResult>.broadcast();

  Stream<SnapdResult> get snapResults => _results.stream;

  @override
  Future<List<Snap>> find({
    String? query,
    String? name,
    String? commonId,
    String? category,
    @Deprecated('Replaced with category') String? section,
    SnapFindFilter? filter,
    SnapFindScope? scope,
  }) async {
    final snaps = await super.find(
      query: query,
      name: name,
      commonId: commonId,
      category: category,
      // ignore: deprecated_member_use
      section: section,
      filter: filter,
      scope: scope,
    );
    _results.add(FoundSnaps(snaps, name: name));
    return snaps;
  }

  @override
  Future<Snap> getSnap(String name) async {
    try {
      final snap = await super.getSnap(name);
      _results.add(LocalSnap(name, snap));
      return snap;
    } on SnapdException catch (e) {
      if (e.kind == 'snap-not-found') _results.add(LocalSnap(name, null));
      rethrow;
    }
  }

  @override
  Future<List<Snap>> getSnaps({SnapsFilter? filter}) async {
    final snaps = await super.getSnaps(filter: filter);
    _results.add(InstalledSnaps(snaps));
    return snaps;
  }
}

@Riverpod(keepAlive: true)
class StoreSnap extends _$StoreSnap {
  @override
  Future<Snap?> build(String snapName) async {
    final file = CacheFile.fromFileName(
      'snap-$snapName',
      fileSystem: ref.read(fileSystemProvider),
    );
    Snap? cachedSnap;
    if (file.existsSync()) {
      cachedSnap = await file.readSnap();
    }
    final hasChannels = cachedSnap?.channels.isNotEmpty ?? false;
    if (!hasChannels || !file.isValidSync()) {
      return _refreshSnapCache(snapName, file).then((snap) => snap);
    }
    return cachedSnap;
  }

  Future<Snap?> _refreshSnapCache(String name, CacheFile file) async {
    try {
      final client = getService<SnapdService>();
      final snap = await client.find(name: name).then((r) => r.firstOrNull);
      if (snap != null) {
        await file.writeSnap(snap);
      }
      return snap;
    } on SnapdException catch (e) {
      if (e.kind == 'snap-not-found') {
        return null;
      } else {
        rethrow;
      }
    }
  }
}
