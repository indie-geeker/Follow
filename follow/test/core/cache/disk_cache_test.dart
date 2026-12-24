import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:follow/core/cache/cache_settings_provider.dart';
import 'package:follow/core/cache/disk_cache.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:follow/core/theme/theme_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late Directory root;
  late DiskCache cache;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('follow_disk_cache_');
    cache = DiskCache(root: () async => root);
  });
  tearDown(() => root.delete(recursive: true));

  Future<File> add(
    DiskCacheFolder folder,
    String name,
    int size, {
    required Duration age,
  }) async {
    final directory = await cache.folder(folder);
    final file = File('${directory.path}/server/$name');
    await file.create(recursive: true);
    await file.writeAsBytes(List.filled(size, 0));
    await file.setLastModified(DateTime.now().subtract(age));
    return file;
  }

  test('evicts the least recently used files across all folders', () async {
    final song = await add(
      DiskCacheFolder.songs,
      'old.mp3',
      400,
      age: const Duration(days: 3),
    );
    final cover = await add(
      DiskCacheFolder.artwork,
      'middle.jpg',
      400,
      age: const Duration(days: 2),
    );
    final response = await add(
      DiskCacheFolder.responses,
      'new.json',
      400,
      age: const Duration(days: 1),
    );
    expect(await cache.sizeInBytes(), 1200);

    await cache.setLimit(1200);
    expect(await cache.sizeInBytes(), 1200);

    await cache.setLimit(800);
    expect(song.existsSync(), isFalse);
    expect(cover.existsSync(), isTrue);
    expect(response.existsSync(), isTrue);
  });

  test('using a file protects it from the next eviction', () async {
    final first = await add(
      DiskCacheFolder.songs,
      'first.mp3',
      500,
      age: const Duration(days: 3),
    );
    final second = await add(
      DiskCacheFolder.songs,
      'second.mp3',
      500,
      age: const Duration(days: 2),
    );
    await cache.touch(first);
    await cache.setLimit(500);
    expect(first.existsSync(), isTrue);
    expect(second.existsSync(), isFalse);
  });

  test('the playing file survives eviction and a manual clear', () async {
    final playing = await add(
      DiskCacheFolder.songs,
      'playing.mp3',
      500,
      age: const Duration(days: 9),
    );
    final other = await add(
      DiskCacheFolder.songs,
      'other.mp3',
      500,
      age: const Duration(days: 1),
    );
    cache.pin({playing.path});
    await cache.setLimit(600);
    expect(playing.existsSync(), isTrue);
    expect(other.existsSync(), isFalse);

    await cache.clear();
    expect(playing.existsSync(), isTrue);
    cache.pin({playing.path.replaceAll('/', r'\')});
    await cache.clear();
    expect(playing.existsSync(), isTrue, reason: 'as spelled on Windows');
    await cache.clear(includePinned: true);
    expect(playing.existsSync(), isFalse);
  });

  test('files being written stay, abandoned ones go', () async {
    final writing = await add(
      DiskCacheFolder.songs,
      'writing${DiskCache.partialSuffix}',
      900,
      age: Duration.zero,
    );
    final abandoned = await add(
      DiskCacheFolder.songs,
      'abandoned${DiskCache.partialSuffix}',
      10,
      age: const Duration(hours: 2),
    );
    await cache.setLimit(100);
    expect(writing.existsSync(), isTrue);
    expect(abandoned.existsSync(), isFalse);
  });

  test('never looks outside its own folders', () async {
    final download = File('${root.path}/music/download.flac');
    await download.create(recursive: true);
    await download.writeAsBytes(List.filled(5000, 0));
    expect(await cache.sizeInBytes(), 0);
    await cache.setLimit(1);
    await cache.clear(includePinned: true);
    expect(download.existsSync(), isTrue);
  });

  test('the chosen limit is saved, applied at once and validated', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        diskCacheProvider.overrideWithValue(cache),
      ],
    );
    addTearDown(container.dispose);
    expect(container.read(cacheLimitProvider), DiskCache.defaultLimitBytes);

    await container.read(cacheLimitProvider.notifier).select(256);
    expect(cache.limitBytes, 256 * DiskCache.megabyte);
    expect(readCacheLimitBytes(prefs), 256 * DiskCache.megabyte);

    await prefs.setInt(cacheLimitKey, -5);
    expect(readCacheLimitBytes(prefs), DiskCache.defaultLimitBytes);
  });

  test('byte sizes use a short readable unit', () {
    expect(formatByteSize(0), '0 B');
    expect(formatByteSize(2048), '2 KB');
    expect(formatByteSize(34 * 1024 * 1024), '34.0 MB');
    expect(formatByteSize(3 * 1024 * 1024 * 1024), '3.0 GB');
  });
}
