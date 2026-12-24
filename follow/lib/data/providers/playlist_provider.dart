import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:follow/data/models/track.dart';
import 'package:follow/data/providers/api_provider.dart';
import 'package:follow/data/providers/audio_provider.dart';
import 'package:follow/data/services/api/api_service.dart';

part 'playlist_provider.g.dart';

@riverpod
class Playlists extends _$Playlists {
  @override
  Future<List<Playlist>> build() async {
    return ref.read(apiServiceProvider).getPlaylists();
  }

  Future<void> create(String name) async {
    final link = ref.keepAlive();
    try {
      await ref.read(apiServiceProvider).createPlaylist(name);
      if (ref.mounted) ref.invalidateSelf();
    } finally {
      link.close();
    }
  }

  Future<void> addTrack(String playlistId, String trackId) =>
      _mutate(playlistId, (api) => api.addTrackToPlaylist(playlistId, trackId));

  Future<void> removeTrack(String playlistId, String trackId) => _mutate(
    playlistId,
    (api) => api.removeTrackFromPlaylist(playlistId, trackId),
  );

  Future<void> edit(
    String playlistId, {
    required String name,
    required String description,
    required bool isPublic,
  }) => _mutate(
    playlistId,
    (api) => api.updatePlaylist(
      playlistId,
      name: name,
      description: description,
      isPublic: isPublic,
    ),
  );

  Future<void> reorder(String playlistId, List<String> trackIds) =>
      _mutate(playlistId, (api) => api.reorderPlaylist(playlistId, trackIds));

  Future<void> delete(String playlistId) => _mutate(playlistId, (api) async {
    await api.deletePlaylist(playlistId);
    if (ref.mounted && ref.read(currentPlaylistIdProvider) == playlistId) {
      ref.read(currentPlaylistIdProvider.notifier).setPlaylistId(null);
    }
  });

  Future<void> _mutate(
    String playlistId,
    Future<void> Function(ApiService) action,
  ) async {
    final link = ref.keepAlive();
    try {
      await action(ref.read(apiServiceProvider));
      if (!ref.mounted) return;
      ref.invalidate(playlistDetailProvider(playlistId));
      ref.invalidateSelf();
    } finally {
      link.close();
    }
  }
}

@Riverpod(keepAlive: true)
Future<PlaylistDetail> playlistDetail(Ref ref, String id) async {
  return ref.read(apiServiceProvider).getPlaylistById(id);
}
