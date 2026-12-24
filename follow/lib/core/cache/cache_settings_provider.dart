import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:follow/core/cache/disk_cache.dart';
import 'package:follow/core/cache/song_cache.dart';
import 'package:follow/core/theme/theme_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const cacheLimitKey = 'follow.cache.limitMegabytes.v1';
const _preloadKey = 'follow.cache.preloadNextSong.v1';

/// Cache limits offered in settings, in megabytes.
const cacheLimitOptions = [256, 512, 1024, 2048, 5120, 10240];

int readCacheLimitBytes(SharedPreferences? prefs) {
  final megabytes = prefs?.getInt(cacheLimitKey);
  return cacheLimitOptions.contains(megabytes)
      ? megabytes! * DiskCache.megabyte
      : DiskCache.defaultLimitBytes;
}

final diskCacheProvider = Provider<DiskCache>((ref) => DiskCache.instance);

final songCacheProvider = Provider<SongCache>(
  (ref) => SongCache(ref.watch(diskCacheProvider)),
);

/// The cache size limit in bytes. Lowering it evicts at once.
class CacheLimit extends Notifier<int> {
  @override
  int build() => readCacheLimitBytes(ref.watch(sharedPreferencesProvider));

  Future<void> select(int megabytes) async {
    assert(cacheLimitOptions.contains(megabytes));
    state = megabytes * DiskCache.megabyte;
    final disk = ref.read(diskCacheProvider);
    final prefs =
        ref.read(sharedPreferencesProvider) ??
        await SharedPreferences.getInstance();
    await prefs.setInt(cacheLimitKey, megabytes);
    await disk.setLimit(megabytes * DiskCache.megabyte);
  }
}

final cacheLimitProvider = NotifierProvider<CacheLimit, int>(CacheLimit.new);

/// Whether the next song is stored ahead of time so that it plays without
/// waiting for the network.
class PreloadNextSong extends Notifier<bool> {
  @override
  bool build() =>
      !kIsWeb &&
      (ref.watch(sharedPreferencesProvider)?.getBool(_preloadKey) ?? true);

  Future<void> set(bool enabled) async {
    state = enabled;
    final prefs =
        ref.read(sharedPreferencesProvider) ??
        await SharedPreferences.getInstance();
    await prefs.setBool(_preloadKey, enabled);
  }
}

final preloadNextSongProvider = NotifierProvider<PreloadNextSong, bool>(
  PreloadNextSong.new,
);
