import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:follow/data/models/track.dart';
import 'package:follow/data/providers/connectivity_provider.dart';
import 'package:follow/data/providers/download_provider.dart';
import 'package:follow/data/services/api/api_client.dart';
import 'package:follow/data/services/api/offline_response_cache.dart';

final offlineResponseStoreProvider = Provider<OfflineResponseStore>(
  (ref) => ApiClient.offlineResponses,
);

/// Every song this device knows without asking the server, newest first: from
/// all the lists that were opened before, and the downloads.
final savedLibraryProvider = FutureProvider.autoDispose<List<Track>>((
  ref,
) async {
  final byId = <String, Track>{};
  final answers = await ref.watch(offlineResponseStoreProvider).readAll(const {
    'tracks',
    'playlists',
    'user_favorites',
    'user_history',
  });
  for (final answer in answers) {
    for (final json in _tracksIn(answer.path, answer.data)) {
      try {
        final track = Track.fromJson(json);
        byId.putIfAbsent(track.id, () => track);
      } catch (error) {
        debugPrint('Skipping a saved song that is unreadable: $error');
      }
    }
  }
  try {
    for (final track in await ref.read(downloadedTracksProvider.future)) {
      byId.putIfAbsent(track.id, () => track);
    }
  } catch (error) {
    debugPrint('Downloads are left out of the saved library: $error');
  }
  return byId.values.toList()..sort((a, b) {
    final (newer, older) = (b.createdAt, a.createdAt);
    final order = newer == null || older == null
        ? (newer == null ? 0 : 1) - (older == null ? 0 : 1)
        : newer.compareTo(older);
    return order != 0
        ? order
        : a.title.toLowerCase().compareTo(b.title.toLowerCase());
  });
});

Iterable<Map<String, dynamic>> _tracksIn(String path, Object? data) {
  final Object? list = switch (data) {
    // One page of the library, or a playlist with its songs.
    {'tracks': final List<dynamic> tracks} => tracks,
    final List<dynamic> entries when path.endsWith('/user/favorites') =>
      entries,
    final List<dynamic> entries when path.endsWith('/user/history') => [
      for (final entry in entries)
        if (entry is Map) entry['track'],
    ],
    _ => null,
  };
  return list is List ? list.whereType<Map<String, dynamic>>() : const [];
}

/// The songs of [tracks] that the server would find for [query].
List<Track> searchSavedTracks(List<Track> tracks, String query) {
  final wanted = query.trim().toLowerCase();
  return [
    for (final track in tracks)
      if ([
        track.title,
        track.artist?.name,
        track.album?.title,
      ].any((text) => text?.toLowerCase().contains(wanted) ?? false))
        track,
  ];
}

/// Asks the server with [fetch], or [fromSaved] while it is away. With nothing
/// saved the failure stays one.
///
/// Whatever did not come from the server loads again once it is back.
Future<T> fetchOrUseSaved<T>(
  Ref ref, {
  required Future<T> Function() fetch,
  required T Function(List<Track> saved) fromSaved,
}) async {
  void reloadOnceBack() {
    if (!ref.mounted) return;
    ref.listen(serverOfflineProvider, (previous, offline) {
      if (previous == true && !offline) ref.invalidateSelf();
    });
  }

  // Held on to for as long as [ref] lives, so typing on does not read the disk
  // again.
  Future<List<Track>> saved() =>
      ref.listen(savedLibraryProvider.future, (_, _) {}).read();

  // No need to wait for a request that is known to fail.
  if (ref.read(serverOfflineProvider)) {
    final tracks = await saved();
    if (!ref.mounted) return fromSaved(tracks);
    // It may have come back in the meantime.
    if (tracks.isNotEmpty && ref.read(serverOfflineProvider)) {
      reloadOnceBack();
      return fromSaved(tracks);
    }
  }
  try {
    return await fetch();
  } on DioException catch (error) {
    if (!ref.mounted || !isServerAway(error)) rethrow;
    final tracks = await saved();
    reloadOnceBack();
    if (tracks.isEmpty) rethrow;
    return fromSaved(tracks);
  }
}
