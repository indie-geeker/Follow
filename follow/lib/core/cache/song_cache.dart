import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:follow/core/cache/disk_cache.dart';
import 'package:follow/core/network/audio_quality.dart';
import 'package:follow/data/models/track.dart';

typedef AudioRepresentation = ({AudioQuality quality, String? contentType});

class CachedSong {
  const CachedSong({required this.path, required this.quality});

  final String path;
  final AudioQuality quality;
}

/// Songs stored ahead of playback inside the size-limited [DiskCache].
///
/// The file name carries what is needed to find a song again:
/// `track~requested quality~actual quality~audio version.extension`.
class SongCache {
  SongCache(this._disk);

  static final _safePart = RegExp(r'^[A-Za-z0-9-]{1,80}$');
  static const _unknownVersion = 'unknown';

  final DiskCache _disk;

  /// Finds the stored song for [track] in [quality], or in any quality when
  /// that is null. A replaced recording only matches with [allowOutdated].
  Future<CachedSong?> find(
    Track track, {
    AudioQuality? quality,
    bool allowOutdated = false,
  }) async {
    if (kIsWeb || !_safePart.hasMatch(track.id)) return null;
    try {
      final directory = await _disk.serverFolder(DiskCacheFolder.songs);
      if (!await directory.exists()) return null;
      File? match;
      AudioQuality? matchQuality;
      await for (final entity in directory.list()) {
        if (entity is! File) continue;
        final name = _baseName(entity.path);
        if (name.endsWith(DiskCache.partialSuffix)) continue;
        final parts = name.split('.').first.split('~');
        if (parts.length != 4 || parts[0] != track.id) continue;
        if (quality != null && parts[1] != quality.name) continue;
        final current =
            track.audioVersion == null || parts[3] == track.audioVersion;
        if (!current && !allowOutdated) continue;
        final actual = AudioQuality.parse(parts[2]);
        // Declared best first.
        if (matchQuality == null || actual.index < matchQuality.index) {
          match = entity;
          matchQuality = actual;
        }
      }
      if (match == null) return null;
      await _disk.touch(match);
      return CachedSong(path: match.path, quality: matchQuality!);
    } catch (error) {
      debugPrint('Song cache lookup failed: $error');
      return null;
    }
  }

  /// Stores the audio that [download] writes to the path it is given.
  Future<void> store(
    Track track,
    AudioQuality requested, {
    required String Function(AudioRepresentation representation) extensionFor,
    required Future<AudioRepresentation> Function(String path) download,
  }) async {
    if (kIsWeb || !_safePart.hasMatch(track.id)) return;
    final version = track.audioVersion ?? _unknownVersion;
    if (!_safePart.hasMatch(version)) return;
    final directory = await _disk.serverFolder(DiskCacheFolder.songs);
    await directory.create(recursive: true);
    final stem = '${track.id}~${requested.name}';
    final partial = File(
      '${directory.path}/$stem~$version${DiskCache.partialSuffix}',
    );
    try {
      final representation = await download(partial.path);
      await _removeMatching(directory, '$stem~');
      await partial.rename(
        '${directory.path}/$stem~${representation.quality.name}~$version'
        '${extensionFor(representation)}',
      );
      _disk.scheduleTrim();
    } finally {
      try {
        if (await partial.exists()) await partial.delete();
      } on FileSystemException {
        // Trimming removes abandoned partial files.
      }
    }
  }

  /// Ids of all tracks stored for the current server.
  Future<Set<String>> storedTrackIds() async {
    if (kIsWeb) return const {};
    try {
      final directory = await _disk.serverFolder(DiskCacheFolder.songs);
      if (!await directory.exists()) return const {};
      return {
        await for (final entity in directory.list())
          if (entity is File && !entity.path.endsWith(DiskCache.partialSuffix))
            _baseName(entity.path).split('~').first,
      };
    } catch (_) {
      return const {};
    }
  }

  Future<void> remove(CachedSong song) async {
    try {
      await File(song.path).delete();
    } on FileSystemException {
      // Already evicted.
    }
  }

  Future<void> _removeMatching(Directory directory, String prefix) async {
    await for (final entity in directory.list()) {
      final name = _baseName(entity.path);
      if (entity is File &&
          name.startsWith(prefix) &&
          !name.endsWith(DiskCache.partialSuffix)) {
        await entity.delete();
      }
    }
  }

  static String _baseName(String path) =>
      path.substring(path.lastIndexOf(RegExp(r'[/\\]')) + 1);
}
