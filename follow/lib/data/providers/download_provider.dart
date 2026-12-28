import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:background_downloader/background_downloader.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter/services.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:follow/core/cache/disk_cache.dart';
import 'package:follow/core/l10n/l10n.dart';
import 'package:follow/core/config/app_config.dart';
import 'package:follow/data/providers/lyrics_provider.dart';
import 'package:follow/data/services/lyrics_service.dart';
import 'package:follow/data/providers/api_provider.dart';
import 'package:follow/core/network/media_url.dart';
import 'package:follow/core/network/audio_quality.dart';
import 'package:follow/data/providers/audio_provider.dart';
import 'package:follow/data/providers/audio_quality_provider.dart';
import 'package:follow/core/platform/download_locations.dart';
import 'package:follow/core/platform/offline_storage_platform.dart';
import 'package:follow/core/platform/platform_capabilities.dart';
import 'package:follow/data/models/track.dart';
import 'package:follow/data/services/api/api_client.dart';
import 'package:follow/data/services/auth/secure_token_store.dart';
import 'package:open_dir/open_dir.dart';
import 'package:path_provider/path_provider.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:shared_preferences/shared_preferences.dart';

part 'download_provider.g.dart';

const _downloadPathKey = 'custom_download_path';
const _downloadBookmarkKey = 'custom_download_path_bookmark';
const _downloadedMetadataKey = 'downloaded_tracks_metadata';
const _pendingTasksKey = 'pending_download_tasks_metadata';
const _legacyDownloadOriginKey = 'follow.downloads.legacyOrigin';
const _pendingAccountPurgeOriginsKey =
    'follow.downloads.pendingAccountPurgeOrigins.v1';

Future<void> bindLegacyDownloads(SharedPreferences prefs) async {
  if (!prefs.containsKey(_legacyDownloadOriginKey)) {
    await prefs.setString(
      _legacyDownloadOriginKey,
      AppConfig.apiBaseUri.origin,
    );
  }
}

String? _downloadOriginNamespaceFor(SharedPreferences prefs, String origin) {
  final legacyOrigin = prefs.getString(_legacyDownloadOriginKey) ?? origin;
  return origin == legacyOrigin ? null : base64Url.encode(utf8.encode(origin));
}

String? _downloadOriginNamespace(SharedPreferences prefs) =>
    _downloadOriginNamespaceFor(prefs, AppConfig.apiBaseUri.origin);

String _originKeyFor(SharedPreferences prefs, String key, String origin) {
  final namespace = _downloadOriginNamespaceFor(prefs, origin);
  return namespace == null ? key : '$key.$namespace';
}

String _originKey(SharedPreferences prefs, String key) =>
    _originKeyFor(prefs, key, AppConfig.apiBaseUri.origin);

/// Runs any offline audio, lyrics, metadata, and image cache cleanup deferred
/// from an account deletion (either immediately or on the next app startup).
///
/// Returns `true` when all pending origins are completely cleaned.
Future<bool> runPendingOfflineDataPurge({
  SharedPreferences? prefsOverride,
  Future<String?> Function()? documentsDirProvider,
  Future<void> Function()? clearImageCaches,
}) async {
  final prefs = prefsOverride ?? await SharedPreferences.getInstance();
  final pendingOrigins = List<String>.from(
    prefs.getStringList(_pendingAccountPurgeOriginsKey) ?? const <String>[],
  );
  if (pendingOrigins.isEmpty) return true;

  String? documentsDirPath;
  if (!kIsWeb) {
    if (documentsDirProvider != null) {
      documentsDirPath = await documentsDirProvider();
    } else {
      try {
        documentsDirPath = (await getApplicationDocumentsDirectory()).path;
      } on MissingPluginException {
        documentsDirPath = null;
      } on PlatformException {
        documentsDirPath = null;
      } catch (_) {
        documentsDirPath = null;
      }
    }
  }

  final customPath = prefs.getString(_downloadPathKey);
  final remainingOrigins = <String>[];

  for (final origin in pendingOrigins) {
    var originComplete = true;
    final metadataKey = _originKeyFor(prefs, _downloadedMetadataKey, origin);
    final pendingKey = _originKeyFor(prefs, _pendingTasksKey, origin);
    final namespace = _downloadOriginNamespaceFor(prefs, origin);

    Map<String, dynamic> metadataMap = {};
    final rawMetadata = prefs.getString(metadataKey);
    if (rawMetadata != null) {
      try {
        final decoded = jsonDecode(rawMetadata);
        if (decoded is Map<String, dynamic>) {
          metadataMap = Map<String, dynamic>.from(decoded);
        }
      } catch (_) {
        metadataMap = {};
      }
    }

    if (!kIsWeb) {
      final survivingMetadata = <String, dynamic>{};
      for (final entry in metadataMap.entries) {
        final trackId = entry.key;
        final value = entry.value;
        var entryDeleted = true;
        if (value is Map<String, dynamic>) {
          final resolvedPath = await resolveStoredDownloadPath(
            value,
            documentsDirPath ?? '',
          );
          if (resolvedPath != null) {
            final file = File(resolvedPath);
            if (await file.exists()) {
              try {
                await file.delete();
              } catch (e) {
                debugPrint('Failed to delete offline track $resolvedPath: $e');
                if (await file.exists()) {
                  entryDeleted = false;
                  originComplete = false;
                }
              }
            }
            // Delete any lyrics stored beside the audio file's directory.
            final siblingLyrics = resolveDownloadedLyricsFilePath(
              file.parent.path,
              trackId,
            );
            if (siblingLyrics != null) {
              final lyricsFile = File(siblingLyrics);
              if (await lyricsFile.exists()) {
                try {
                  await lyricsFile.delete();
                } catch (_) {
                  if (await lyricsFile.exists()) {
                    originComplete = false;
                  }
                }
              }
            }
          }
        }
        if (!entryDeleted) {
          survivingMetadata[trackId] = value;
        }
      }

      // Clean app-managed Documents/music directory for this origin.
      if (documentsDirPath != null && documentsDirPath.isNotEmpty) {
        final musicRoot = Directory('$documentsDirPath/music');
        if (namespace != null) {
          final nsDir = Directory('${musicRoot.path}/$namespace');
          if (await nsDir.exists()) {
            try {
              await nsDir.delete(recursive: true);
            } catch (e) {
              debugPrint('Failed to purge namespace dir ${nsDir.path}: $e');
              if (await nsDir.exists()) originComplete = false;
            }
          }
        } else if (await musicRoot.exists()) {
          // Legacy/default origin lives directly in Documents/music; preserve
          // other server namespace subdirectories while clearing root files & lyrics.
          try {
            await for (final entity in musicRoot.list()) {
              if (entity is File) {
                try {
                  await entity.delete();
                } catch (_) {
                  if (await entity.exists()) originComplete = false;
                }
              }
            }
          } catch (_) {
            originComplete = false;
          }
          final lyricsDir = Directory('${musicRoot.path}/lyrics');
          if (await lyricsDir.exists()) {
            try {
              await lyricsDir.delete(recursive: true);
            } catch (_) {
              if (await lyricsDir.exists()) originComplete = false;
            }
          }
        }
      }

      // Clean tracked lyrics/namespace directory inside custom download path
      // without deleting unrelated user files in a shared custom folder.
      if (customPath != null && customPath.isNotEmpty) {
        final targetDirPath = namespace == null
            ? customPath
            : '$customPath/$namespace';
        for (final trackId in metadataMap.keys) {
          final lyricsPath = resolveDownloadedLyricsFilePath(
            targetDirPath,
            trackId,
          );
          if (lyricsPath != null) {
            final lyricsFile = File(lyricsPath);
            if (await lyricsFile.exists()) {
              try {
                await lyricsFile.delete();
              } catch (_) {
                if (await lyricsFile.exists()) originComplete = false;
              }
            }
          }
        }
        if (namespace != null) {
          final nsLyricsDir = Directory('$targetDirPath/lyrics');
          if (await nsLyricsDir.exists()) {
            try {
              await nsLyricsDir.delete(recursive: true);
            } catch (_) {}
          }
        }
      }

      if (survivingMetadata.isEmpty && originComplete) {
        await prefs.remove(metadataKey);
      } else {
        await prefs.setString(metadataKey, jsonEncode(survivingMetadata));
      }
    } else {
      await prefs.remove(metadataKey);
    }

    await prefs.remove(pendingKey);
    if (!originComplete) {
      remainingOrigins.add(origin);
    }
  }

  try {
    if (clearImageCaches != null) {
      await clearImageCaches();
    } else {
      try {
        PaintingBinding.instance.imageCache.clear();
        PaintingBinding.instance.imageCache.clearLiveImages();
      } catch (_) {}
      try {
        await DiskCache.instance.clear(includePinned: true);
      } catch (_) {}
    }
  } catch (e) {
    debugPrint('Failed to clear image caches during account purge: $e');
  }

  if (remainingOrigins.isEmpty) {
    await prefs.remove(_pendingAccountPurgeOriginsKey);
    return true;
  }
  await prefs.setStringList(_pendingAccountPurgeOriginsKey, remainingOrigins);
  return false;
}

bool isDownloadedAudioOutdated(String? localVersion, String? serverVersion) =>
    serverVersion != null && localVersion != serverVersion;

String? _decodedMetadataSource;
Map<String, dynamic> _decodedMetadata = const {};

/// The download records of the current server, for reading only.
///
/// Every visible track row asks for its record, so the decoded form is kept
/// until the stored text changes.
Map<String, dynamic> _downloadedMetadata(SharedPreferences prefs) {
  final source = prefs.getString(_originKey(prefs, _downloadedMetadataKey));
  if (source == null) return const {};
  if (source != _decodedMetadataSource) {
    final decoded = jsonDecode(source);
    _decodedMetadata = decoded is Map<String, dynamic> ? decoded : const {};
    _decodedMetadataSource = source;
  }
  return _decodedMetadata;
}

typedef _FolderListing = ({
  String path,
  DateTime readAt,
  Future<List<File>> files,
});
_FolderListing? _folderListing;
const _folderListingAge = Duration(seconds: 2);

/// Files in the download folder. A screen of track rows looks for its files at
/// the same moment, so these lookups share one listing. Callers must check that
/// a match still exists.
Future<List<File>> _listDownloadFolder(String path) {
  final now = DateTime.now();
  final listing = _folderListing;
  if (listing != null &&
      listing.path == path &&
      now.difference(listing.readAt) < _folderListingAge) {
    return listing.files;
  }
  Future<List<File>> read() async {
    final directory = Directory(path);
    if (!await directory.exists()) return const [];
    return [
      await for (final entity in directory.list())
        if (entity is File) entity,
    ];
  }

  final files = read();
  _folderListing = (path: path, readAt: now, files: files);
  return files;
}

Future<Map<String, dynamic>?> _readDownloadedEntry(String trackId) async {
  try {
    final prefs = await SharedPreferences.getInstance();
    return _downloadedMetadata(prefs)[trackId] as Map<String, dynamic>?;
  } catch (_) {
    return null;
  }
}

Future<String?> readDownloadedAudioVersion(String id) async =>
    (await _readDownloadedEntry(id))?['audioVersion'] as String?;

bool _isSafeLyricsTrackId(String trackId) =>
    trackId.isNotEmpty &&
    !trackId.contains('/') &&
    !trackId.contains(r'\') &&
    trackId != '.' &&
    trackId != '..';

@visibleForTesting
String? resolveDownloadedLyricsFilePath(String downloadDirPath, String trackId) {
  if (!_isSafeLyricsTrackId(trackId)) return null;
  final normalizedDir = _normalizeSeparators(
    downloadDirPath,
  ).replaceFirst(RegExp(r'/+$'), '');
  if (normalizedDir.isEmpty) return null;
  return '$normalizedDir/lyrics/$trackId.json';
}

@visibleForTesting
Future<void> writeDownloadedLyricsToDirectory(
  String downloadDirPath,
  String trackId,
  LyricsPayload? lyrics,
) async {
  final filePath = resolveDownloadedLyricsFilePath(downloadDirPath, trackId);
  if (filePath == null) return;
  final file = File(filePath);
  if (lyrics == null) {
    if (await file.exists()) {
      await file.delete();
    }
    return;
  }
  final parent = file.parent;
  if (!await parent.exists()) {
    await parent.create(recursive: true);
  }
  await file.writeAsString(jsonEncode(lyrics.toJson()));
}

@visibleForTesting
Future<LyricsPayload?> readDownloadedLyricsFromDirectory(
  String downloadDirPath,
  String trackId,
) async {
  final filePath = resolveDownloadedLyricsFilePath(downloadDirPath, trackId);
  if (filePath == null) return null;
  try {
    final file = File(filePath);
    if (!await file.exists()) return null;
    final decoded = jsonDecode(await file.readAsString());
    if (decoded is Map<String, dynamic>) {
      return LyricsPayload.fromJson(decoded);
    }
  } catch (_) {
    // Fall back to legacy SharedPreferences entry if file read/parse fails.
  }
  return null;
}

/// Restores security-scoped folder access on macOS for a previously chosen
/// custom download directory.
Future<void> restoreCustomDownloadBookmark({
  SharedPreferences? prefsOverride,
}) async {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.macOS) return;
  try {
    final prefs = prefsOverride ?? await SharedPreferences.getInstance();
    final bookmark = prefs.getString(_downloadBookmarkKey);
    if (bookmark == null || bookmark.isEmpty) return;
    final resolved = await const OfflineStoragePlatform()
        .resolveDirectoryBookmark(bookmark);
    if (resolved == null) return;
    await prefs.setString(_downloadPathKey, resolved.path);
    if (resolved.refreshedBookmark != null &&
        resolved.refreshedBookmark!.isNotEmpty) {
      await prefs.setString(_downloadBookmarkKey, resolved.refreshedBookmark!);
    }
  } catch (e) {
    debugPrint('Failed to restore macOS custom download folder bookmark: $e');
  }
}

Future<LyricsPayload?> readDownloadedLyrics(String id) async {
  final entry = await _readDownloadedEntry(id);
  if (entry == null) return null;

  if (!kIsWeb && _isSafeLyricsTrackId(id)) {
    try {
      final prefs = await SharedPreferences.getInstance();
      // Prefer the lyrics file stored alongside the track's actual audio file
      // directory so switching the custom download folder never orphans lyrics.
      String documentsDirPath = '';
      try {
        documentsDirPath = (await getApplicationDocumentsDirectory()).path;
      } catch (_) {}
      final storedAudioPath = await resolveStoredDownloadPath(
        entry,
        documentsDirPath,
      );
      if (storedAudioPath != null) {
        final fromAudioDir = await readDownloadedLyricsFromDirectory(
          File(storedAudioPath).parent.path,
          id,
        );
        if (fromAudioDir != null) return fromAudioDir;
      }

      final downloadDirPath = await _resolveDownloadDirectoryPath(prefs);
      final fromFile = await readDownloadedLyricsFromDirectory(
        downloadDirPath,
        id,
      );
      if (fromFile != null) return fromFile;
    } on MissingPluginException {
      // Fall back to legacy SharedPreferences in headless unit tests.
    } on PlatformException {
      // Fall back to legacy SharedPreferences on platform storage errors.
    } catch (_) {
      // Fall back to legacy SharedPreferences.
    }
  }
  final json = entry['lyrics'] as Map<String, dynamic>?;
  return json == null ? null : LyricsPayload.fromJson(json);
}

Future<void> _saveDownloadedLyricsFile(
  String trackId,
  LyricsPayload? lyrics,
) async {
  if (kIsWeb || !_isSafeLyricsTrackId(trackId)) return;
  try {
    final prefs = await SharedPreferences.getInstance();
    final downloadDirPath = await _resolveDownloadDirectoryPath(prefs);
    await writeDownloadedLyricsToDirectory(downloadDirPath, trackId, lyrics);
  } on MissingPluginException {
    // Ignore in headless unit tests without path_provider.
  } on PlatformException {
    // Ignore platform storage errors.
  } catch (e) {
    debugPrint('Failed to persist downloaded lyrics file for $trackId: $e');
  }
}

@riverpod
Future<Map<String, Track>> downloadedTracksServerMap(Ref ref) async {
  final downloaded = await ref.watch(downloadedTracksProvider.future);
  if (downloaded.isEmpty) return const {};
  try {
    final tracks = await ref
        .read(apiServiceProvider)
        .batchLookupTracks(
          downloaded.map((track) => track.id).toList(growable: false),
        );
    return {for (final track in tracks) track.id: track};
  } catch (_) {
    return const {};
  }
}

Future<AudioQuality> readDownloadedAudioQuality(String id) async {
  final entry = await _readDownloadedEntry(id);
  return AudioQuality.parse(entry?['downloadedQuality'] as String?);
}

const List<String> supportedAudioExtensions = [
  '.mp3',
  '.flac',
  '.m4a',
  '.aac',
  '.ogg',
  '.opus',
  '.wav',
  '.aiff',
  '.aif',
  '.wma',
  '.alac',
];

String resolveAudioExtension(Track track, {String? fallbackPath}) {
  final format = track.format?.trim().toLowerCase();
  if (format != null && format.isNotEmpty) {
    final normalized = format.contains('/') ? format.split('/').last : format;
    switch (normalized) {
      case 'flac':
      case 'x-flac':
        return '.flac';
      case 'm4a':
      case 'mp4':
      case 'x-m4a':
        return '.m4a';
      case 'aac':
      case 'x-aac':
        return '.aac';
      case 'ogg':
      case 'vorbis':
        return '.ogg';
      case 'opus':
        return '.opus';
      case 'wav':
      case 'x-wav':
      case 'wave':
        return '.wav';
      case 'aiff':
      case 'x-aiff':
        return '.aiff';
      case 'aif':
        return '.aif';
      case 'wma':
        return '.wma';
      case 'alac':
        return '.alac';
      case 'mp3':
      case 'mpeg':
        return '.mp3';
      default:
        final dotted = normalized.startsWith('.') ? normalized : '.$normalized';
        if (supportedAudioExtensions.contains(dotted)) {
          return dotted;
        }
    }
  }

  if (fallbackPath != null) {
    final lower = fallbackPath.toLowerCase();
    for (final ext in supportedAudioExtensions) {
      if (lower.endsWith(ext)) return ext;
    }
  }

  return '.mp3';
}

String? _extractAudioExtension(String path) {
  final lower = path.toLowerCase();
  for (final ext in supportedAudioExtensions) {
    if (lower.endsWith(ext)) return ext;
  }
  return null;
}

String _normalizeSeparators(String path) => path.replaceAll('\\', '/');

@visibleForTesting
String? toRelativeDocumentsPath(String localPath, String documentsDirPath) {
  final normalizedPath = _normalizeSeparators(localPath);
  final normalizedDocs = _normalizeSeparators(
    documentsDirPath,
  ).replaceFirst(RegExp(r'/+$'), '');
  if (normalizedDocs.isEmpty) return null;
  final prefix = '$normalizedDocs/';
  if (normalizedPath.startsWith(prefix)) {
    final relative = normalizedPath.substring(prefix.length);
    return relative.isNotEmpty ? relative : null;
  }
  return null;
}

@visibleForTesting
Future<String?> resolveStoredDownloadPath(
  Map<String, dynamic> entry,
  String documentsDirPath,
) async {
  final normalizedDocs = _normalizeSeparators(
    documentsDirPath,
  ).replaceFirst(RegExp(r'/+$'), '');

  final relativePath = entry['relativePath'] as String?;
  if (relativePath != null &&
      relativePath.isNotEmpty &&
      normalizedDocs.isNotEmpty) {
    final cleanRel = _normalizeSeparators(
      relativePath,
    ).replaceFirst(RegExp(r'^/+'), '');
    if (!cleanRel.split('/').contains('..')) {
      final candidate = '$normalizedDocs/$cleanRel';
      if (await File(candidate).exists()) {
        return candidate;
      }
    }
  }

  final savedPath = entry['localPath'] as String?;
  if (savedPath != null && savedPath.isNotEmpty) {
    if (await File(savedPath).exists()) {
      return savedPath;
    }
    // Migrate legacy iOS absolute sandbox paths after app container UUID rotation.
    final normalizedSaved = _normalizeSeparators(savedPath);
    const marker = '/Documents/music/';
    final markerIndex = normalizedSaved.lastIndexOf(marker);
    if (markerIndex >= 0 && normalizedDocs.isNotEmpty) {
      final tail = normalizedSaved.substring(
        markerIndex + '/Documents/'.length,
      );
      if (tail.isNotEmpty && !tail.split('/').contains('..')) {
        final migrated = '$normalizedDocs/$tail';
        if (await File(migrated).exists()) {
          return migrated;
        }
      }
    }
  }

  return null;
}

Future<String> _resolveDownloadDirectoryPath(SharedPreferences prefs) async {
  final customPath = prefs.getString(_downloadPathKey);
  final base = customPath != null && await Directory(customPath).exists()
      ? customPath
      : '${(await getApplicationDocumentsDirectory()).path}/music';
  final namespace = _downloadOriginNamespace(prefs);
  return namespace == null ? base : '$base/$namespace';
}

/// Resolves the local downloaded audio file path for [trackId], if present on disk.
///
/// Checks persisted download metadata first and falls back to scanning the
/// configured download directory asynchronously.
Future<String?> resolveDownloadedTrackPath(String trackId) async {
  if (kIsWeb) return null;

  try {
    final prefs = await SharedPreferences.getInstance();
    final documentsDirPath = (await getApplicationDocumentsDirectory()).path;
    final metadataEntry = _downloadedMetadata(prefs)[trackId];
    if (metadataEntry is Map<String, dynamic>) {
      final resolved = await resolveStoredDownloadPath(
        metadataEntry,
        documentsDirPath,
      );
      if (resolved != null) return resolved;
    }

    final downloadPath = await _resolveDownloadDirectoryPath(prefs);
    final expectedVersion = metadataEntry is Map<String, dynamic>
        ? metadataEntry['audioVersion'] as String?
        : null;
    for (final entity in await _listDownloadFolder(downloadPath)) {
      final fileName = entity.path.split(Platform.pathSeparator).last;
      final ext = _extractAudioExtension(fileName);
      if (ext == null) continue;
      final stem = fileName.substring(0, fileName.length - ext.length);
      final matches =
          stem == trackId ||
          (expectedVersion != null &&
              expectedVersion.isNotEmpty &&
              stem == '$trackId.$expectedVersion');
      if (matches && await entity.exists()) return entity.path;
    }
  } on MissingPluginException {
    return null;
  } on PlatformException {
    return null;
  } catch (e) {
    debugPrint('Failed to resolve downloaded path for $trackId: $e');
  }
  return null;
}

/// Batch-resolves which track IDs from [trackIds] currently have a local
/// downloaded audio file on disk, reading preferences and listing the download
/// directory at most once instead of once per track.
Future<Set<String>> resolveDownloadedTrackIds(Iterable<String> trackIds) async {
  final targetIds = trackIds.toSet();
  if (kIsWeb || targetIds.isEmpty) return const <String>{};

  final found = <String>{};
  try {
    final prefs = await SharedPreferences.getInstance();
    final documentsDirPath = (await getApplicationDocumentsDirectory()).path;
    final metadataMap = _downloadedMetadata(prefs);

    final unresolved = <String>{};
    for (final trackId in targetIds) {
      final entry = metadataMap[trackId];
      if (entry is Map<String, dynamic>) {
        final resolved = await resolveStoredDownloadPath(
          entry,
          documentsDirPath,
        );
        if (resolved != null) {
          found.add(trackId);
          continue;
        }
      }
      unresolved.add(trackId);
    }

    if (unresolved.isEmpty) return found;

    final downloadPath = await _resolveDownloadDirectoryPath(prefs);
    final downloadDir = Directory(downloadPath);
    if (!await downloadDir.exists()) return found;

    final expectedStems = <String, String>{};
    for (final trackId in unresolved) {
      expectedStems[trackId] = trackId;
      final entry = metadataMap[trackId];
      if (entry is Map<String, dynamic>) {
        final version = entry['audioVersion'] as String?;
        if (version != null && version.isNotEmpty) {
          expectedStems['$trackId.$version'] = trackId;
        }
      }
    }

    await for (final entity in downloadDir.list()) {
      if (entity is! File) continue;
      final fileName = entity.path.split(Platform.pathSeparator).last;
      final ext = _extractAudioExtension(fileName);
      if (ext == null) continue;
      final stem = fileName.substring(0, fileName.length - ext.length);
      final matchedId = expectedStems[stem];
      if (matchedId != null) {
        found.add(matchedId);
      }
    }
  } on MissingPluginException {
    return found;
  } on PlatformException {
    return found;
  } catch (e) {
    debugPrint('Failed to batch-resolve downloaded track IDs: $e');
  }
  return found;
}

/// Download task state
class DownloadTaskInfo {
  final String trackId;
  final String trackTitle;
  final int durationSeconds;
  final String? artistId;
  final String? artistName;
  final String? albumId;
  final String? albumTitle;
  final String? coverUrl;
  final String? lyricsUrl;
  final bool externalLyrics;
  final bool lyricsInstrumental;
  final String? lyricsFormat;
  final String? codec;
  final bool? isLossless;
  final int? sampleRateHz;
  final int? bitDepth;
  final int? bitRateKbps;
  final String? format;
  final String? downloadedQuality;
  final String? audioVersion;
  final double progress;
  final TaskStatus status;
  final String? localPath;

  DownloadTaskInfo({
    required this.trackId,
    required this.trackTitle,
    this.durationSeconds = 0,
    this.artistId,
    this.artistName,
    this.albumId,
    this.albumTitle,
    this.coverUrl,
    this.lyricsUrl,
    this.externalLyrics = false,
    this.lyricsInstrumental = false,
    this.lyricsFormat,
    this.codec,
    this.isLossless,
    this.sampleRateHz,
    this.bitDepth,
    this.bitRateKbps,
    this.format,
    this.downloadedQuality,
    this.audioVersion,
    this.progress = 0,
    this.status = TaskStatus.enqueued,
    this.localPath,
  });

  factory DownloadTaskInfo.fromTrack(
    Track track, {
    double progress = 0,
    TaskStatus status = TaskStatus.enqueued,
    String? localPath,
  }) {
    return DownloadTaskInfo(
      trackId: track.id,
      trackTitle: track.title,
      durationSeconds: track.durationSeconds,
      artistId: track.artist?.id,
      artistName: track.artist?.name,
      albumId: track.album?.id,
      albumTitle: track.album?.title,
      coverUrl: track.coverUrl,
      lyricsUrl: track.lyricsUrl,
      externalLyrics: track.externalLyrics,
      lyricsInstrumental: track.lyricsInstrumental,
      lyricsFormat: track.lyricsFormat,
      codec: track.codec,
      isLossless: track.isLossless,
      sampleRateHz: track.sampleRateHz,
      bitDepth: track.bitDepth,
      bitRateKbps: track.bitRateKbps,
      format: track.format,
      downloadedQuality: track.downloadedQuality,
      audioVersion: track.audioVersion,
      progress: progress,
      status: status,
      localPath: localPath,
    );
  }

  Track toTrack({String? overrideLocalPath, bool isDownloaded = false}) {
    return Track(
      id: trackId,
      title: trackTitle,
      durationSeconds: durationSeconds,
      coverUrl: coverUrl,
      lyricsUrl: lyricsUrl,
      externalLyrics: externalLyrics,
      lyricsInstrumental: lyricsInstrumental,
      lyricsFormat: lyricsFormat,
      codec: codec,
      isLossless: isLossless,
      sampleRateHz: sampleRateHz,
      bitDepth: bitDepth,
      bitRateKbps: bitRateKbps,
      format: format,
      downloadedQuality: downloadedQuality,
      audioVersion: audioVersion,
      artist: artistName != null && artistName!.isNotEmpty
          ? Artist(id: artistId ?? 'unknown', name: artistName!)
          : null,
      album: albumTitle != null || albumId != null
          ? Album(id: albumId ?? 'unknown', title: albumTitle ?? '')
          : null,
      isDownloaded: isDownloaded,
      localPath: overrideLocalPath ?? localPath,
    );
  }

  Map<String, dynamic> toJson() => {
    'trackId': trackId,
    'title': trackTitle,
    'durationSeconds': durationSeconds,
    'artistId': artistId,
    'artistName': artistName,
    'albumId': albumId,
    'albumTitle': albumTitle,
    'coverUrl': coverUrl,
    'lyricsUrl': lyricsUrl,
    'externalLyrics': externalLyrics,
    'lyricsInstrumental': lyricsInstrumental,
    'lyricsFormat': lyricsFormat,
    'codec': codec,
    'isLossless': isLossless,
    'sampleRateHz': sampleRateHz,
    'bitDepth': bitDepth,
    'bitRateKbps': bitRateKbps,
    'format': format,
    'downloadedQuality': downloadedQuality,
    'audioVersion': audioVersion,
    'localPath': localPath,
  };

  factory DownloadTaskInfo.fromJson(
    String trackId,
    Map<String, dynamic> json, {
    double progress = 0,
    TaskStatus status = TaskStatus.enqueued,
    String fallbackTitle = '',
  }) {
    return DownloadTaskInfo(
      trackId: trackId,
      trackTitle: json['title'] as String? ?? fallbackTitle,
      durationSeconds: (json['durationSeconds'] as num?)?.toInt() ?? 0,
      artistId: json['artistId'] as String?,
      artistName: json['artistName'] as String?,
      albumId: json['albumId'] as String?,
      albumTitle: json['albumTitle'] as String?,
      coverUrl: json['coverUrl'] as String?,
      lyricsUrl: json['lyricsUrl'] as String?,
      externalLyrics: json['externalLyrics'] as bool? ?? false,
      lyricsInstrumental: json['lyricsInstrumental'] as bool? ?? false,
      lyricsFormat: json['lyricsFormat'] as String?,
      codec: json['codec'] as String?,
      isLossless: json['isLossless'] as bool?,
      sampleRateHz: (json['sampleRateHz'] as num?)?.toInt(),
      bitDepth: (json['bitDepth'] as num?)?.toInt(),
      bitRateKbps: (json['bitRateKbps'] as num?)?.toInt(),
      format: json['format'] as String?,
      downloadedQuality: json['downloadedQuality'] as String?,
      audioVersion: json['audioVersion'] as String?,
      progress: progress,
      status: status,
      localPath: json['localPath'] as String?,
    );
  }

  DownloadTaskInfo copyWith({
    double? progress,
    TaskStatus? status,
    String? localPath,
  }) {
    return DownloadTaskInfo(
      trackId: trackId,
      trackTitle: trackTitle,
      durationSeconds: durationSeconds,
      artistId: artistId,
      artistName: artistName,
      albumId: albumId,
      albumTitle: albumTitle,
      coverUrl: coverUrl,
      lyricsUrl: lyricsUrl,
      externalLyrics: externalLyrics,
      lyricsInstrumental: lyricsInstrumental,
      lyricsFormat: lyricsFormat,
      codec: codec,
      isLossless: isLossless,
      sampleRateHz: sampleRateHz,
      bitDepth: bitDepth,
      bitRateKbps: bitRateKbps,
      format: format,
      downloadedQuality: downloadedQuality,
      audioVersion: audioVersion,
      progress: progress ?? this.progress,
      status: status ?? this.status,
      localPath: localPath ?? this.localPath,
    );
  }
}

/// Download manager
@Riverpod(keepAlive: true)
class DownloadManager extends _$DownloadManager {
  static const int maxConcurrentDownloads = 2;

  final Map<String, DownloadTask> _tasks = {};
  final Set<String> _authRetriedTrackIds = {};
  final Set<String> _conflictRetriedTrackIds = {};
  final Set<String> _preparingTrackIds = {};
  bool _clearingForLogout = false;
  int _sessionGeneration = 0;

  @override
  Map<String, DownloadTaskInfo> build() {
    _initDownloader();
    return {};
  }

  void _initDownloader() {
    try {
      FileDownloader().registerCallbacks(
        taskProgressCallback: _onProgress,
        taskStatusCallback: _onStatus,
      );
      unawaited(_configureAndRestoreTasks());
    } catch (e) {
      debugPrint('Downloader callback registration skipped: $e');
    }
  }

  Future<void> _configureAndRestoreTasks() async {
    try {
      await FileDownloader().configure(
        globalConfig: (
          Config.holdingQueue,
          (
            maxConcurrentDownloads,
            maxConcurrentDownloads,
            maxConcurrentDownloads,
          ),
        ),
      );
    } on MissingPluginException {
      // Ignore when running in unit tests without native downloader plugin.
    } on PlatformException {
      // Ignore when platform does not support holdingQueue config.
    } catch (e) {
      debugPrint('Unable to configure download concurrency cap: $e');
    }
    await _restoreActiveTasks();
  }

  @visibleForTesting
  Future<List<Task>> fetchAllDownloaderTasks() => FileDownloader().allTasks();

  @visibleForTesting
  Future<void> cancelDownloaderTask(String taskId) =>
      FileDownloader().cancelTaskWithId(taskId);

  Future<void> _restoreActiveTasks() async {
    try {
      await FileDownloader().resumeFromBackground();
      final tasks = await fetchAllDownloaderTasks();
      if (!ref.mounted) return;
      final restored = <String, DownloadTaskInfo>{};
      for (final task in tasks) {
        if (task is! DownloadTask || !_isCurrentServerTask(task)) continue;
        final info = await _resolveTaskInfo(task.taskId, task);
        if (info == null || !ref.mounted) continue;
        _tasks[task.taskId] = task;
        if (!state.containsKey(task.taskId)) {
          restored[task.taskId] = info;
        }
      }
      if (restored.isNotEmpty && ref.mounted) {
        state = {...restored, ...state};
      }
    } on MissingPluginException {
      // Ignore when running in unit tests without native downloader plugin.
    } on PlatformException {
      // Ignore transient platform channel errors on startup.
    } catch (e) {
      debugPrint('Unable to restore background download tasks: $e');
    }
  }

  @visibleForTesting
  void handleProgressUpdateForTest(TaskProgressUpdate update) =>
      _onProgress(update);

  @visibleForTesting
  Future<void> handleStatusUpdateForTest(TaskStatusUpdate update) =>
      _handleStatusUpdate(update);

  void _onProgress(TaskUpdate update) {
    if (_clearingForLogout) return;
    if (update is TaskProgressUpdate) {
      if (!_isCurrentServerTask(update.task)) return;
      // background_downloader emits negative sentinels (-1, -2, -3, -5, -6)
      // for indeterminate/terminal/paused states; never surface negative % in UI.
      if (update.progress < 0) return;
      final clamped = update.progress.clamp(0.0, 1.0).toDouble();
      final taskId = update.task.taskId;
      if (state.containsKey(taskId)) {
        state = {...state, taskId: state[taskId]!.copyWith(progress: clamped)};
      }
    }
  }

  bool _isAuthFailure(TaskStatusUpdate update) {
    if (update.responseStatusCode == 401) return true;
    final exception = update.exception;
    if (exception is TaskHttpException && exception.httpResponseCode == 401) {
      return true;
    }
    final description = exception?.description.toLowerCase() ?? '';
    return description.contains('401') || description.contains('unauthorized');
  }

  bool _isConflictFailure(TaskStatusUpdate update) {
    if (update.responseStatusCode == 409) return true;
    final exception = update.exception;
    return exception is TaskHttpException && exception.httpResponseCode == 409;
  }

  Future<DownloadTaskInfo?> _resolveTaskInfo(String taskId, Task task) async {
    final existing = state[taskId];
    final existingProgress = existing?.progress ?? 0;
    if (task.metaData.isNotEmpty) {
      try {
        final decoded = jsonDecode(task.metaData);
        if (decoded is Map<String, dynamic>) {
          return DownloadTaskInfo.fromJson(
            taskId,
            decoded,
            progress: existingProgress,
          );
        }
      } on FormatException {
        return DownloadTaskInfo(
          trackId: taskId,
          trackTitle: task.metaData,
          progress: existingProgress,
        );
      }
    }
    return existing ?? await _readPendingTaskMetadata(taskId);
  }

  bool _isCurrentServerTask(Task task) {
    final uri = Uri.tryParse(task.url);
    return uri != null &&
        (uri.scheme == 'https' || uri.scheme == 'http') &&
        uri.host.isNotEmpty &&
        uri.origin == AppConfig.apiBaseUri.origin;
  }

  void _onStatus(TaskUpdate update) {
    if (update is TaskStatusUpdate) {
      unawaited(_handleStatusUpdate(update));
    }
  }

  Future<void> _handleStatusUpdate(TaskStatusUpdate update) async {
    if (_clearingForLogout) return;
    if (!_isCurrentServerTask(update.task)) return;
    final sessionGeneration = _sessionGeneration;
    debugPrint('Download Status: ${update.task.taskId} - ${update.status}');
    final taskId = update.task.taskId;
    if (update.exception != null) {
      debugPrint('Download Exception for $taskId: ${update.exception}');
    }

    if (update.status == TaskStatus.canceled) {
      _authRetriedTrackIds.remove(taskId);
      _conflictRetriedTrackIds.remove(taskId);
      _tasks.remove(taskId);
      await _removePendingTaskMetadata(taskId);
      if (!ref.mounted || sessionGeneration != _sessionGeneration) return;
      if (state.containsKey(taskId)) {
        state = Map.from(state)..remove(taskId);
      }
      return;
    }

    final taskInfo = await _resolveTaskInfo(taskId, update.task);
    if (taskInfo == null ||
        !ref.mounted ||
        sessionGeneration != _sessionGeneration ||
        !_isCurrentServerTask(update.task)) {
      return;
    }

    if (update.status == TaskStatus.failed &&
        _isAuthFailure(update) &&
        !_authRetriedTrackIds.contains(taskId)) {
      _authRetriedTrackIds.add(taskId);
      final refreshedTokens = await ApiClient.refreshAccessToken();
      if (!ref.mounted || sessionGeneration != _sessionGeneration) return;
      if (refreshedTokens != null) {
        try {
          await _enqueueTrackDownload(
            taskInfo.toTrack(),
            tokensOverride: refreshedTokens,
            qualityOverride: AudioQuality.parse(taskInfo.downloadedQuality),
            resetRetryFlags: false,
          );
          return;
        } catch (error) {
          debugPrint('Unable to retry download $taskId: $error');
        }
      }
    }

    if (_isConflictFailure(update)) {
      ref.invalidate(downloadedTracksServerMapProvider);
      if (!_conflictRetriedTrackIds.contains(taskId)) {
        _conflictRetriedTrackIds.add(taskId);
        try {
          final latest = await ref.read(apiServiceProvider).getTrackById(taskId);
          if (!ref.mounted || sessionGeneration != _sessionGeneration) return;
          await _enqueueTrackDownload(
            latest,
            qualityOverride: AudioQuality.parse(taskInfo.downloadedQuality),
            resetRetryFlags: false,
          );
          return;
        } catch (error) {
          debugPrint('Unable to auto-refresh track $taskId after 409: $error');
        }
      }
    }

    String? localPath;
    if (update.status == TaskStatus.complete) {
      _authRetriedTrackIds.remove(taskId);
      _conflictRetriedTrackIds.remove(taskId);
      localPath = await update.task.filePath();
      debugPrint('Download Complete: $localPath');
      final origin = AppConfig.apiBaseUri.origin;
      final previousPath = await resolveDownloadedTrackPath(taskId);
      LyricsPayload? lyrics;
      var lyricsFetched = false;
      try {
        lyrics = await ref
            .read(lyricsServiceProvider)
            .fetchPayload(taskId, forceRefresh: true);
        lyricsFetched = true;
      } catch (_) {
        // Audio remains available and any previously cached offline lyrics are
        // preserved when the lyrics request transiently fails.
      }
      if (origin != AppConfig.apiBaseUri.origin ||
          !ref.mounted ||
          sessionGeneration != _sessionGeneration) {
        return;
      }
      final saved = await _saveTrackMetadata(
        taskId,
        taskInfo,
        localPath,
        lyrics,
        lyricsFetched: lyricsFetched,
      );
      if (saved && previousPath != null && previousPath != localPath) {
        try {
          await File(previousPath).delete();
        } on FileSystemException {
          // Metadata points to the new download even if cleanup fails.
        }
      }
      if (!_isCurrentServerTask(update.task) ||
          !ref.mounted ||
          sessionGeneration != _sessionGeneration) {
        return;
      }
      await _removePendingTaskMetadata(taskId);
      ref.invalidate(downloadedTracksProvider);
      ref.invalidate(isTrackDownloadedProvider(taskId));
      _storeCover(taskInfo.coverUrl);
    }

    if (!ref.mounted || sessionGeneration != _sessionGeneration) return;
    state = {
      ...state,
      taskId: taskInfo.copyWith(
        status: update.status,
        localPath: localPath,
        progress: update.status == TaskStatus.complete
            ? 1.0
            : (state[taskId]?.progress ?? taskInfo.progress),
      ),
    };
  }

  /// Fetches the artwork along with the song, which may never have been shown.
  void _storeCover(String? coverUrl) {
    final uri = resolveCoverUri(coverUrl);
    if (kIsWeb || uri == null) return;
    unawaited(
      CachedNetworkImageProvider.defaultCacheManager
          .getSingleFile(uri.toString())
          .then<void>((_) {}, onError: (Object _) {}),
    );
  }

  Map<String, dynamic> _readMetadata(SharedPreferences prefs, String key) {
    try {
      final raw = prefs.getString(key);
      if (raw != null) {
        final decoded = jsonDecode(raw);
        if (decoded is Map<String, dynamic>) return decoded;
      }
    } on FormatException {
      debugPrint('Invalid JSON in download metadata');
    }
    return {};
  }

  Future<bool> _updateMetadata(
    String key,
    String trackId,
    Map<String, dynamic>? entry,
  ) async {
    final origin = AppConfig.apiBaseUri.origin;
    final prefs = await SharedPreferences.getInstance();
    if (origin != AppConfig.apiBaseUri.origin) return false;
    final scopedKey = _originKey(prefs, key);
    final map = _readMetadata(prefs, scopedKey);
    if (entry == null) {
      if (map.remove(trackId) == null) return true;
    } else {
      map[trackId] = entry;
    }
    // SharedPreferences updates its in-memory map before yielding to disk IO.
    return prefs.setString(scopedKey, jsonEncode(map));
  }

  Future<DownloadTaskInfo?> _readPendingTaskMetadata(String trackId) async {
    final prefs = await SharedPreferences.getInstance();
    final pending = _readMetadata(prefs, _originKey(prefs, _pendingTasksKey));
    final entry = pending[trackId];
    return entry is Map<String, dynamic>
        ? DownloadTaskInfo.fromJson(trackId, entry)
        : null;
  }

  Future<bool> _removePendingTaskMetadata(String trackId) =>
      _updateMetadata(_pendingTasksKey, trackId, null);

  Future<bool> _saveTrackMetadata(
    String trackId,
    DownloadTaskInfo taskInfo,
    String localPath,
    LyricsPayload? lyrics, {
    bool lyricsFetched = true,
  }) async {
    String? relativePath;
    try {
      final documentsDir = await getApplicationDocumentsDirectory();
      relativePath = toRelativeDocumentsPath(localPath, documentsDir.path);
    } catch (_) {
      relativePath = null;
    }
    var hasLyricsFile = lyrics != null;
    if (lyricsFetched) {
      await _saveDownloadedLyricsFile(trackId, lyrics);
    } else {
      final existingEntry = await _readDownloadedEntry(trackId);
      hasLyricsFile = existingEntry?['hasLyricsFile'] == true;
    }
    return _updateMetadata(_downloadedMetadataKey, trackId, {
      'title': taskInfo.trackTitle,
      'durationSeconds': taskInfo.durationSeconds,
      'artistId': taskInfo.artistId,
      'artistName': taskInfo.artistName,
      'albumId': taskInfo.albumId,
      'albumTitle': taskInfo.albumTitle,
      'coverUrl': taskInfo.coverUrl,
      'lyricsUrl': taskInfo.lyricsUrl,
      'externalLyrics': taskInfo.externalLyrics,
      'lyricsInstrumental': taskInfo.lyricsInstrumental,
      if (taskInfo.lyricsFormat != null) 'lyricsFormat': taskInfo.lyricsFormat,
      if (taskInfo.codec != null) 'codec': taskInfo.codec,
      if (taskInfo.isLossless != null) 'isLossless': taskInfo.isLossless,
      if (taskInfo.sampleRateHz != null) 'sampleRateHz': taskInfo.sampleRateHz,
      if (taskInfo.bitDepth != null) 'bitDepth': taskInfo.bitDepth,
      if (taskInfo.bitRateKbps != null) 'bitRateKbps': taskInfo.bitRateKbps,
      'format': taskInfo.format,
      'downloadedQuality': taskInfo.downloadedQuality,
      'audioVersion': taskInfo.audioVersion,
      if (hasLyricsFile) 'hasLyricsFile': true,
      'localPath': localPath,
      if (relativePath != null) 'relativePath': relativePath,
      'downloadedAt': DateTime.now().toIso8601String(),
    });
  }

  bool _isSessionStale(int sessionGeneration, String origin) =>
      _clearingForLogout ||
      !ref.mounted ||
      sessionGeneration != _sessionGeneration ||
      origin != AppConfig.apiBaseUri.origin;

  Future<void> downloadTrack(Track track) => _downloadTrackInternal(track);

  Future<void> _downloadTrackInternal(
    Track track, {
    AudioQuality? qualityOverride,
  }) async {
    final existing = state[track.id];
    if (_clearingForLogout ||
        _preparingTrackIds.contains(track.id) ||
        (existing != null &&
            (existing.status == TaskStatus.enqueued ||
                existing.status == TaskStatus.running ||
                existing.status == TaskStatus.paused))) {
      debugPrint(
        'Skipping duplicate download for ${track.id} (${existing?.status ?? 'preparing'})',
      );
      return;
    }

    final sessionGeneration = _sessionGeneration;
    final origin = AppConfig.apiBaseUri.origin;
    _preparingTrackIds.add(track.id);
    try {
      await _enqueueTrackDownload(
        track,
        qualityOverride: qualityOverride,
        resetRetryFlags: true,
      );
    } catch (error) {
      debugPrint('Unable to prepare download for ${track.id}: $error');
      if (!_isSessionStale(sessionGeneration, origin)) {
        state = {
          ...state,
          track.id: DownloadTaskInfo.fromTrack(track, status: TaskStatus.failed),
        };
      }
    } finally {
      if (sessionGeneration == _sessionGeneration) {
        _preparingTrackIds.remove(track.id);
      }
    }
  }

  Future<void> _enqueueTrackDownload(
    Track track, {
    AuthTokenPair? tokensOverride,
    AudioQuality? qualityOverride,
    required bool resetRetryFlags,
  }) async {
    final sessionGeneration = _sessionGeneration;
    final origin = AppConfig.apiBaseUri.origin;
    if (_isSessionStale(sessionGeneration, origin)) return;

    debugPrint('Starting download for track: ${track.id} - ${track.title}');
    if (resetRetryFlags) {
      _authRetriedTrackIds.remove(track.id);
      _conflictRetriedTrackIds.remove(track.id);
    }

    var tokens = tokensOverride ?? await ApiClient.tokenStore.readTokens();
    if (_isSessionStale(sessionGeneration, origin)) return;
    tokens ??= await ApiClient.refreshAccessToken();
    if (_isSessionStale(sessionGeneration, origin)) return;

    // Get custom or default download path
    final prefs = await SharedPreferences.getInstance();
    if (_isSessionStale(sessionGeneration, origin)) return;
    final customPath = prefs.getString(_downloadPathKey);
    final hasCustomDir =
        customPath != null && await Directory(customPath).exists();
    final downloadPath = await ref.read(downloadPathProvider.future);
    if (_isSessionStale(sessionGeneration, origin)) return;
    final downloadDir = Directory(downloadPath);
    if (!await downloadDir.exists()) {
      await downloadDir.create(recursive: true);
    }
    if (!hasCustomDir) {
      try {
        await const OfflineStoragePlatform().excludeFromBackup(
          downloadDir.path,
        );
      } on MissingPluginException {
        // Headless unit tests do not register the Apple offline storage channel.
      } catch (e) {
        debugPrint('Failed to exclude download directory from backup: $e');
      }
    }
    if (_isSessionStale(sessionGeneration, origin)) return;
    debugPrint('Download directory: ${downloadDir.path}');

    final AudioQuality requested =
        qualityOverride ??
        (resetRetryFlags
            ? await ref.read<Future<AudioQuality>>(
                downloadAudioQualityProvider.future,
              )
            : AudioQuality.parse(track.downloadedQuality));
    if (_isSessionStale(sessionGeneration, origin)) return;
    var actual = AudioQuality.original;
    String? contentType;
    if (requested != AudioQuality.original) {
      final representation = await ref
          .read(apiServiceProvider)
          .getAudioRepresentation(track.id, requested);
      if (_isSessionStale(sessionGeneration, origin)) return;
      actual = representation.quality;
      contentType = representation.contentType;
    }
    final effectiveTrack = track.copyWith(
      format: actual == AudioQuality.original
          ? (contentType ?? track.format)
          : 'm4a',
      downloadedQuality: actual.name,
    );
    final url = resolveTrackStreamUri(
      track.id,
      quality: actual,
      expectedContentType: contentType,
      expectedAudioVersion: track.audioVersion,
    ).toString();
    final extension = resolveAudioExtension(effectiveTrack);
    final version = track.audioVersion;
    final versionSuffix =
        version != null && RegExp(r'^[a-f0-9]{64}$').hasMatch(version)
        ? '.$version'
        : '';
    final fileName = '${track.id}$versionSuffix$extension';
    debugPrint('Download URL: $url');

    final taskInfo = DownloadTaskInfo.fromTrack(
      effectiveTrack,
      status: TaskStatus.enqueued,
    );

    final namespace = _downloadOriginNamespace(prefs);
    final relativeDefaultDir = namespace == null ? 'music' : 'music/$namespace';
    final task = DownloadTask(
      taskId: track.id,
      url: url,
      filename: fileName,
      directory: hasCustomDir ? downloadPath : relativeDefaultDir,
      baseDirectory: hasCustomDir
          ? BaseDirectory.root
          : BaseDirectory.applicationDocuments,
      headers: tokens != null
          ? {'Authorization': 'Bearer ${tokens.accessToken}'}
          : {},
      updates: Updates.statusAndProgress,
      retries: 3,
      allowPause: true,
      metaData: jsonEncode(taskInfo.toJson()),
    );

    if (_isSessionStale(sessionGeneration, origin)) return;
    _tasks[track.id] = task;
    if (!await _updateMetadata(_pendingTasksKey, track.id, taskInfo.toJson())) {
      _tasks.remove(track.id);
      throw StateError('Unable to save download metadata');
    }
    if (_isSessionStale(sessionGeneration, origin)) {
      _tasks.remove(track.id);
      await _removePendingTaskMetadata(track.id);
      return;
    }

    // Update state immediately
    state = {...state, track.id: taskInfo};
    debugPrint('Task enqueued in state');

    final result = await FileDownloader().enqueue(task);
    if (_isSessionStale(sessionGeneration, origin)) {
      _tasks.remove(track.id);
      if (result) {
        unawaited(cancelDownloaderTask(task.taskId));
      }
      return;
    }
    if (!result) {
      _tasks.remove(track.id);
      await _removePendingTaskMetadata(track.id);
      throw StateError('Unable to enqueue download');
    }
  }

  Future<void> retryDownload(String taskId) async {
    final current = state[taskId];
    final taskInfo = current ?? await _readPendingTaskMetadata(taskId);
    if (taskInfo == null) return;
    final sessionGeneration = _sessionGeneration;
    final origin = AppConfig.apiBaseUri.origin;
    Track trackToDownload = taskInfo.toTrack();
    AudioQuality? fallbackQuality;
    try {
      final latest = await ref.read(apiServiceProvider).getTrackById(taskId);
      if (_isSessionStale(sessionGeneration, origin) ||
          !identical(state[taskId], current)) {
        return;
      }
      trackToDownload = latest;
    } catch (error) {
      debugPrint(
        'Unable to refresh track $taskId before retry; falling back to cached task info: $error',
      );
      if (_isSessionStale(sessionGeneration, origin) ||
          !identical(state[taskId], current)) {
        return;
      }
      // Preserve the cached representation quality when falling back to cached
      // task metadata whose `format` may already reflect a transcoded profile.
      if (taskInfo.downloadedQuality != null) {
        fallbackQuality = AudioQuality.parse(taskInfo.downloadedQuality);
      }
    }
    if (fallbackQuality != null) {
      await _downloadTrackInternal(
        trackToDownload,
        qualityOverride: fallbackQuality,
      );
    } else {
      await downloadTrack(trackToDownload);
    }
  }

  Future<void> deleteDownloadedTrack(String trackId) async {
    try {
      final audioService = ref.read(audioPlayerServiceProvider);
      final activeRep = audioService.audioRepresentation.value;
      if (activeRep != null &&
          activeRep.offline &&
          activeRep.trackId == trackId) {
        await audioService.stop();
      }
    } catch (_) {
      // Best effort: audio service may be uninitialized in headless tests.
    }

    final localPath = await resolveDownloadedTrackPath(trackId);
    if (localPath != null) {
      final file = File(localPath);
      if (await file.exists()) {
        await file.delete();
      }
      // The lyrics lie next to the song, which may not be the current folder.
      try {
        await writeDownloadedLyricsToDirectory(file.parent.path, trackId, null);
      } on FileSystemException catch (e) {
        debugPrint('Failed to delete downloaded lyrics for $trackId: $e');
      }
    }

    await _saveDownloadedLyricsFile(trackId, null);
    await _updateMetadata(_downloadedMetadataKey, trackId, null);
    await _removePendingTaskMetadata(trackId);

    _tasks.remove(trackId);
    _authRetriedTrackIds.remove(trackId);
    _conflictRetriedTrackIds.remove(trackId);
    if (state.containsKey(trackId)) {
      state = Map.from(state)..remove(trackId);
    }

    ref.invalidate(downloadedTracksProvider);
    ref.invalidate(isTrackDownloadedProvider(trackId));
  }

  Future<void> cancelDownload(String trackId) async {
    debugPrint('Cancelling download: $trackId');
    _authRetriedTrackIds.remove(trackId);
    _conflictRetriedTrackIds.remove(trackId);
    if (_tasks.containsKey(trackId)) {
      await FileDownloader().cancelTaskWithId(trackId);
      _tasks.remove(trackId);
    }
    await _removePendingTaskMetadata(trackId);
    if (state.containsKey(trackId)) {
      state = Map.from(state)..remove(trackId);
    }
  }

  Future<void> pauseDownload(String trackId) async {
    debugPrint('Pausing download: $trackId');
    if (_tasks.containsKey(trackId)) {
      await FileDownloader().pause(_tasks[trackId]!);
    }
  }

  Future<void> resumeDownload(String trackId) async {
    debugPrint('Resuming download: $trackId');
    if (_tasks.containsKey(trackId)) {
      await FileDownloader().resume(_tasks[trackId]!);
    }
  }

  Future<void> clearForLogout() async {
    _sessionGeneration++;
    _clearingForLogout = true;
    try {
      final taskIds = <String>{..._tasks.keys};
      try {
        final allTasks = await fetchAllDownloaderTasks();
        for (final task in allTasks) {
          taskIds.add(task.taskId);
        }
      } on MissingPluginException {
        // Headless unit tests do not register background_downloader.
      } on PlatformException {
        // Best-effort cancellation on platform channel error.
      } catch (e) {
        debugPrint('Unable to enumerate background tasks on logout: $e');
      }
      for (final taskId in taskIds) {
        try {
          await cancelDownloaderTask(taskId);
        } on MissingPluginException {
          break;
        } on PlatformException {
          // Best-effort cancellation.
        } catch (e) {
          debugPrint('Unable to cancel download task $taskId: $e');
        }
      }
      _tasks.clear();
      _authRetriedTrackIds.clear();
      _conflictRetriedTrackIds.clear();
      _preparingTrackIds.clear();
      state = {};
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.remove(_originKey(prefs, _pendingTasksKey));
      } on MissingPluginException {
        // Headless unit test environment.
      } on PlatformException {
        // Ignore storage failures.
      }
    } finally {
      _clearingForLogout = false;
    }
  }

  /// Records a durable pending-purge marker for the active server origin,
  /// cancels active downloads, and purges all offline tracks, lyrics,
  /// metadata, and cached artwork for this origin.
  Future<bool> purgeOfflineDataForAccountDeletion() async {
    final origin = AppConfig.apiBaseUri.origin;
    try {
      final prefs = await SharedPreferences.getInstance();
      await bindLegacyDownloads(prefs);
      final pending = List<String>.from(
        prefs.getStringList(_pendingAccountPurgeOriginsKey) ?? const <String>[],
      );
      if (!pending.contains(origin)) {
        pending.add(origin);
        await prefs.setStringList(_pendingAccountPurgeOriginsKey, pending);
      }
    } catch (e) {
      debugPrint('Failed to persist pending offline purge marker: $e');
      await clearForLogout();
      return false;
    }

    await clearForLogout();
    final completed = await runPendingOfflineDataPurge();
    if (ref.mounted) {
      ref.invalidate(downloadedTracksProvider);
      ref.invalidate(isTrackDownloadedProvider);
      ref.invalidate(downloadedTracksServerMapProvider);
    }
    return completed;
  }
}

/// Downloaded tracks list
@riverpod
class DownloadedTracks extends _$DownloadedTracks {
  @override
  Future<List<Track>> build() async {
    return await _loadDownloadedTracks();
  }

  Future<List<Track>> _loadDownloadedTracks() async {
    final prefs = await SharedPreferences.getInstance();
    final documentsDirPath = (await getApplicationDocumentsDirectory()).path;
    final downloadPath = await _resolveDownloadDirectoryPath(prefs);
    final downloadDir = Directory(downloadPath);

    final existingData = prefs.getString(
      _originKey(prefs, _downloadedMetadataKey),
    );
    Map<String, dynamic> allMetadata = {};
    if (existingData != null) {
      final decoded = jsonDecode(existingData);
      if (decoded is Map<String, dynamic>) {
        allMetadata = Map<String, dynamic>.from(decoded);
      }
    }

    final tracksById = <String, Track>{};

    // Include tracks saved in metadata whose file still exists (resolving
    // relative paths and migrating legacy iOS container UUID paths).
    for (final entry in allMetadata.entries) {
      final metadata = entry.value;
      if (metadata is! Map<String, dynamic>) continue;
      final resolvedPath = await resolveStoredDownloadPath(
        metadata,
        documentsDirPath,
      );
      if (resolvedPath == null) continue;
      final ext = _extractAudioExtension(resolvedPath);
      tracksById[entry.key] = _buildTrackFromMetadata(
        id: entry.key,
        localPath: resolvedPath,
        metadata: metadata,
        fallbackFormat: ext?.substring(1),
      );
    }

    if (await downloadDir.exists()) {
      final entities = await downloadDir.list().toList();
      for (final entity in entities) {
        if (entity is! File) continue;
        final filename = entity.path.split(Platform.pathSeparator).last;
        final ext = _extractAudioExtension(filename);
        if (ext == null) continue;
        final id = filename.substring(0, filename.length - ext.length);
        // Versioned downloads are published only through completed metadata.
        if (RegExp(r'\.[a-f0-9]{64}$').hasMatch(id)) continue;
        if (tracksById.containsKey(id)) continue;
        final metadata = allMetadata[id] as Map<String, dynamic>?;
        tracksById[id] = _buildTrackFromMetadata(
          id: id,
          localPath: entity.path,
          metadata: metadata,
          fallbackFormat: ext.substring(1),
        );
      }
    }

    return tracksById.values.toList();
  }

  Track _buildTrackFromMetadata({
    required String id,
    required String localPath,
    required Map<String, dynamic>? metadata,
    String? fallbackFormat,
  }) {
    final l10n = AppLocalizations(ref.read(appLocaleProvider));
    final title = metadata?['title'] as String? ?? l10n.get('unknownSong');
    final durationSeconds =
        (metadata?['durationSeconds'] as num?)?.toInt() ?? 0;
    final artistId = metadata?['artistId'] as String? ?? 'unknown';
    final artistName = metadata?['artistName'] as String?;
    final albumId = metadata?['albumId'] as String?;
    final albumTitle = metadata?['albumTitle'] as String?;
    final coverUrl = metadata?['coverUrl'] as String?;
    final lyricsUrl = metadata?['lyricsUrl'] as String?;
    final format = metadata?['format'] as String? ?? fallbackFormat;
    final downloadedAtRaw = metadata?['downloadedAt'] as String?;
    final downloadedAt = downloadedAtRaw != null
        ? DateTime.tryParse(downloadedAtRaw)
        : null;

    return Track(
      id: id,
      title: title,
      durationSeconds: durationSeconds,
      artist: artistName != null && artistName.isNotEmpty
          ? Artist(id: artistId, name: artistName)
          : null,
      album: albumId != null || albumTitle != null
          ? Album(id: albumId ?? 'unknown', title: albumTitle ?? '')
          : null,
      coverUrl: coverUrl,
      lyricsUrl: lyricsUrl,
      externalLyrics: metadata?['externalLyrics'] as bool? ?? false,
      lyricsInstrumental: metadata?['lyricsInstrumental'] as bool? ?? false,
      lyricsFormat: metadata?['lyricsFormat'] as String?,
      codec: metadata?['codec'] as String?,
      isLossless: metadata?['isLossless'] as bool?,
      sampleRateHz: (metadata?['sampleRateHz'] as num?)?.toInt(),
      bitDepth: (metadata?['bitDepth'] as num?)?.toInt(),
      bitRateKbps: (metadata?['bitRateKbps'] as num?)?.toInt(),
      format: format,
      downloadedQuality: metadata?['downloadedQuality'] as String?,
      audioVersion: metadata?['audioVersion'] as String?,
      createdAt: downloadedAt ?? DateTime.now(),
      isDownloaded: true,
      localPath: localPath,
    );
  }

  Future<void> refresh() async {
    state = const AsyncValue.loading();
    ref.invalidate(downloadedTracksServerMapProvider);
    state = await AsyncValue.guard(_loadDownloadedTracks);
  }
}

/// Check if track is downloaded
@riverpod
Future<bool> isTrackDownloaded(Ref ref, String trackId) async {
  // Watch download path so changes re-evaluate download status.
  await ref.watch(downloadPathProvider.future);
  final path = await resolveDownloadedTrackPath(trackId);
  return path != null;
}

/// Download path provider - manages custom download location
@Riverpod(keepAlive: true)
class DownloadPath extends _$DownloadPath {
  @override
  Future<String> build() async {
    final prefs = await SharedPreferences.getInstance();
    return _resolveDownloadDirectoryPath(prefs);
  }

  /// Pick a new download folder
  Future<String?> pickDownloadFolder() async {
    if (kIsWeb || !supportsNativeFolderBrowsing(defaultTargetPlatform)) {
      return null;
    }

    try {
      final directory = await FilePicker.pickDirectory(
        dialogTitle: '选择下载文件夹',
      );
      if (directory != null) {
        final path = directory.toFilePath();
        await setDownloadPath(path);
        return path;
      }
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
    return null;
  }

  /// Set custom download path
  Future<void> setDownloadPath(String path) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_downloadPathKey, path);
    final bookmark = await const OfflineStoragePlatform()
        .createDirectoryBookmark(path);
    if (bookmark != null && bookmark.isNotEmpty) {
      await prefs.setString(_downloadBookmarkKey, bookmark);
    } else {
      await prefs.remove(_downloadBookmarkKey);
    }
    state = AsyncValue.data(await _resolveDownloadDirectoryPath(prefs));
    ref.invalidate(downloadedTracksProvider);
  }

  /// Switches to one of the app's own folders after checking that it is
  /// writable. Returns `false` and keeps the current path when it is not.
  Future<bool> selectLocation(DownloadLocation location) async {
    if (location.kind == DownloadLocationKind.appStorage) {
      await resetToDefault();
      return true;
    }
    try {
      final directory = Directory(location.path);
      await directory.create(recursive: true);
      final probe = File('${directory.path}/.follow_write_test');
      await probe.writeAsString('');
      await probe.delete();
    } on FileSystemException catch (e) {
      debugPrint('Download location is not writable: $e');
      return false;
    }
    await setDownloadPath(location.path);
    return true;
  }

  /// Reset to default path
  Future<void> resetToDefault() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_downloadPathKey);
    await prefs.remove(_downloadBookmarkKey);
    await const OfflineStoragePlatform().releaseDirectoryBookmark();
    final defaultPath = await _resolveDownloadDirectoryPath(prefs);
    state = AsyncValue.data(defaultPath);
    ref.invalidate(downloadedTracksProvider);
  }

  /// Open the download folder on supported desktop platforms.
  Future<bool> openDownloadFolder() async {
    if (kIsWeb || !supportsNativeFolderBrowsing(defaultTargetPlatform)) {
      return false;
    }

    final path = state.value;
    if (path == null) {
      return false;
    }

    try {
      return await OpenDir().openNativeDir(path: path) ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// Reveal a specific file on supported desktop platforms.
  Future<bool> revealFileInFinder(String trackId) async {
    if (kIsWeb || !supportsNativeFolderBrowsing(defaultTargetPlatform)) {
      return false;
    }

    final localPath = await resolveDownloadedTrackPath(trackId);
    if (localPath == null) {
      return false;
    }

    final file = File(localPath);
    if (!await file.exists()) {
      return false;
    }

    final dirPath = file.parent.path;
    final fileName = file.path.split(Platform.pathSeparator).last;

    try {
      return await OpenDir().openNativeDir(
            path: dirPath,
            highlightedFileName: fileName,
          ) ??
          false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }
}
