import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:follow/core/config/app_config.dart';
import 'package:path_provider/path_provider.dart';

enum DiskCacheFolder {
  /// Managed by the image cache manager, which fixes the folder name.
  artwork(DefaultCacheManager.key),
  songs('followSongs'),
  responses('followResponses');

  const DiskCacheFolder(this.directoryName);

  final String directoryName;
}

/// Everything the app can fetch again: artwork, songs loaded ahead of playback
/// and saved API responses, kept together under one size limit. Downloads live
/// elsewhere and are never counted or touched here.
///
/// The least recently used files go first. A file's modification time records
/// its last use, so there is no index to fall out of step with the folder when
/// the system clears it.
class DiskCache {
  DiskCache({Future<Directory> Function()? root})
    : _root = root ?? getTemporaryDirectory;

  static final DiskCache instance = DiskCache();

  static const int megabyte = 1024 * 1024;
  static const int defaultLimitBytes = 1024 * megabyte;

  /// Suffix of files still being written.
  static const partialSuffix = '.part';
  static const _abandonedPartialAge = Duration(hours: 1);
  static const _touchInterval = Duration(minutes: 1);
  static const _trimDelay = Duration(seconds: 5);

  final Future<Directory> Function() _root;
  final Map<String, DateTime> _touched = {};
  Set<String> _pinned = const {};
  int _limitBytes = defaultLimitBytes;
  Timer? _trimTimer;
  Future<void> _tail = Future<void>.value();

  int get limitBytes => _limitBytes;

  Future<Directory> folder(DiskCacheFolder folder) async =>
      Directory('${(await _root()).path}/${folder.directoryName}');

  /// The part of [cacheFolder] that belongs to the current server.
  Future<Directory> serverFolder(DiskCacheFolder cacheFolder) async {
    final origin = base64Url.encode(utf8.encode(AppConfig.apiBaseUri.origin));
    return Directory('${(await folder(cacheFolder)).path}/$origin');
  }

  /// Files the player is reading. They are never evicted, because a native
  /// player may reopen its file to seek.
  void pin(Set<String> paths) => _pinned = paths.map(_normalized).toSet();

  bool _isPinned(File file) => _pinned.contains(_normalized(file.path));

  /// Windows spells the same path with either separator, depending on how a
  /// folder was listed.
  static String _normalized(String path) => path.replaceAll(r'\', '/');

  /// Marks [file] as just used.
  Future<void> touch(File file) async {
    final now = DateTime.now();
    final previous = _touched[file.path];
    if (previous != null && now.difference(previous) < _touchInterval) return;
    _touched[file.path] = now;
    try {
      await file.setLastModified(now);
    } on FileSystemException {
      // Evicted in the meantime; it will be fetched again when needed.
      _touched.remove(file.path);
    }
  }

  Future<int> sizeInBytes() async {
    if (kIsWeb) return 0;
    var total = 0;
    for (final entry in await _entries()) {
      total += entry.size;
    }
    return total;
  }

  /// Applies the saved limit at startup without delaying it.
  void configure({required int limitBytes}) {
    _limitBytes = limitBytes;
    scheduleTrim();
  }

  Future<void> setLimit(int bytes) {
    assert(bytes > 0);
    _limitBytes = bytes;
    return trim();
  }

  /// Trims soon, so a burst of new files is measured once.
  void scheduleTrim() {
    if (kIsWeb) return;
    _trimTimer ??= Timer(_trimDelay, () {
      _trimTimer = null;
      unawaited(trim());
    });
  }

  /// Evicts least recently used files until the cache fits its limit.
  Future<void> trim() => _serialized(() async {
    final entries = await _entries();
    var total = 0;
    for (final entry in entries) {
      total += entry.size;
    }
    entries.sort((a, b) => a.lastUsed.compareTo(b.lastUsed));
    final abandoned = DateTime.now().subtract(_abandonedPartialAge);
    for (final entry in entries) {
      final partial = entry.file.path.endsWith(partialSuffix);
      final evict = partial
          ? entry.lastUsed.isBefore(abandoned)
          : total > _limitBytes && !_isPinned(entry.file);
      if (evict && await _delete(entry.file)) total -= entry.size;
    }
  });

  Future<void> clear({
    Iterable<DiskCacheFolder> folders = DiskCacheFolder.values,
    bool includePinned = false,
  }) => _serialized(() async {
    for (final entry in await _entries(folders)) {
      if (includePinned || !_isPinned(entry.file)) {
        await _delete(entry.file);
      }
    }
  });

  Future<bool> _delete(File file) async {
    _touched.remove(file.path);
    try {
      await file.delete();
      return true;
    } on FileSystemException {
      // Already gone, or still open on Windows; the next pass gets it.
      return !await file.exists();
    }
  }

  Future<List<({File file, int size, DateTime lastUsed})>> _entries([
    Iterable<DiskCacheFolder> folders = DiskCacheFolder.values,
  ]) async {
    final entries = <({File file, int size, DateTime lastUsed})>[];
    for (final name in folders) {
      final directory = await folder(name);
      if (!await directory.exists()) continue;
      await for (final entity in directory.list(
        recursive: true,
        followLinks: false,
      )) {
        if (entity is! File) continue;
        final stat = await entity.stat();
        // A file can disappear between being listed and being measured.
        if (stat.type == FileSystemEntityType.notFound) continue;
        entries.add((file: entity, size: stat.size, lastUsed: stat.modified));
      }
    }
    return entries;
  }

  Future<void> _serialized(Future<void> Function() action) {
    if (kIsWeb) return Future<void>.value();
    final run = _tail.then((_) => action());
    _tail = run.catchError((Object error) {
      debugPrint('Disk cache maintenance failed: $error');
    });
    return run;
  }
}

String formatByteSize(int bytes) {
  const units = ['B', 'KB', 'MB', 'GB'];
  var value = bytes.toDouble();
  var unit = 0;
  while (value >= 1024 && unit < units.length - 1) {
    value /= 1024;
    unit++;
  }
  return '${value.toStringAsFixed(unit < 2 || value >= 100 ? 0 : 1)} ${units[unit]}';
}
