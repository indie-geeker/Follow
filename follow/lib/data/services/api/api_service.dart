import 'dart:async';
import 'package:dio/dio.dart';
import 'package:follow/core/network/audio_quality.dart';
import 'package:follow/data/models/user.dart';
import 'package:follow/data/models/track.dart';
import 'package:follow/data/models/track_filter.dart';
import 'package:follow/core/network/media_url.dart';
import 'package:follow/data/services/api/api_client.dart';

/// API Service - Plain Dio implementation
abstract interface class AuthApi {
  Future<AuthResponse> login(LoginRequest request);

  Future<User> getCurrentUser();

  Future<void> logout();

  Future<void> deleteAccount(String password);
}

class ApiService implements AuthApi {
  final Dio? _overrideDio;
  Dio get _dio => _overrideDio ?? ApiClient.instance;

  ApiService({Dio? dio}) : _overrideDio = dio;

  // ============ Auth ============

  dynamic _getData(dynamic responseData) {
    if (responseData is Map<String, dynamic> &&
        responseData.containsKey('code') &&
        responseData.containsKey('data')) {
      final code = responseData['code'];
      if (code == 0) {
        return responseData['data'];
      }
      throw Exception(responseData['message'] ?? 'API Error: $code');
    }
    return responseData;
  }

  @override
  Future<AuthResponse> login(LoginRequest request) async {
    final response = await _dio.post('/api/auth/login', data: request.toJson());
    return AuthResponse.fromJson(_getData(response.data));
  }

  @override
  Future<void> deleteAccount(String password) async {
    await _dio.delete('/api/auth/account', data: {'password': password});
  }

  @override
  Future<User> getCurrentUser() async {
    final response = await _dio.get('/api/auth/me');
    return User.fromJson(_getData(response.data));
  }

  Future<List<SessionInfo>> getSessions() async {
    final response = await _dio.get('/api/auth/sessions');
    final data = _getData(response.data) as List<dynamic>;
    return data
        .map((item) => SessionInfo.fromJson(item as Map<String, dynamic>))
        .toList();
  }

  @override
  Future<void> logout() async {
    await _dio.post('/api/auth/logout');
  }

  Future<void> revokeSession(String sessionId) async {
    await _dio.delete('/api/auth/sessions/$sessionId');
  }

  Future<void> logoutAll() async {
    await _dio.post('/api/auth/logout-all');
  }

  Future<bool> isRegistrationEnabled() async {
    final response = await _dio.get('/api/auth/config');
    final data = _getData(response.data);
    return data is Map && data['registrationEnabled'] == true;
  }

  Future<void> changePassword(
    String currentPassword,
    String newPassword,
  ) async {
    await _dio.post(
      '/api/auth/change-password',
      data: {'currentPassword': currentPassword, 'newPassword': newPassword},
    );
  }

  // ============ Tracks ============

  Future<TrackListResponse> getTracks({
    int page = 1,
    int pageSize = 20,
    String? search,
    String? artistId,
    String? albumId,
    TrackFilter filter = const TrackFilter(),
  }) async {
    if (page < 1) {
      throw ArgumentError.value(page, 'page', 'must be at least 1');
    }
    if (pageSize < 1 || pageSize > 100) {
      throw ArgumentError.value(
        pageSize,
        'pageSize',
        'must be between 1 and 100',
      );
    }
    final response = await _dio.get(
      '/api/tracks',
      queryParameters: {
        'page': page,
        'pageSize': pageSize,
        if (search != null) 'search': search,
        if (artistId != null) 'artistId': artistId,
        if (albumId != null) 'albumId': albumId,
        ...filter.toQueryParameters(),
      },
    );
    return TrackListResponse.fromJson(response.data);
  }

  Future<bool> supportsTrackFilters() async {
    final response = await _dio.get<Map<String, dynamic>>(
      '/api/system/capabilities',
    );
    return response.data?['trackFilters'] == true;
  }

  Future<List<TrackTag>> getTags() async {
    final response = await _dio.get('/api/tags');
    return (response.data as List)
        .map((e) => TrackTag.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<Track> getTrackById(String id) async {
    final response = await _dio.get('/api/tracks/$id');
    return Track.fromJson(response.data);
  }

  Future<List<Track>> batchLookupTracks(List<String> ids) async {
    final uniqueIds = ids
        .map((id) => id.trim())
        .where((id) => id.isNotEmpty)
        .toSet()
        .toList(growable: false);
    if (uniqueIds.isEmpty) return const [];

    const chunkSize = 100;
    final tracks = <Track>[];
    for (var offset = 0; offset < uniqueIds.length; offset += chunkSize) {
      final end = offset + chunkSize > uniqueIds.length
          ? uniqueIds.length
          : offset + chunkSize;
      final chunk = uniqueIds.sublist(offset, end);
      final response = await _dio.post(
        '/api/tracks/batch-lookup',
        data: {'ids': chunk},
      );
      final data = _getData(response.data);
      if (data is List) {
        tracks.addAll(
          data
              .whereType<Map<String, dynamic>>()
              .map(Track.fromJson),
        );
      }
    }
    return tracks;
  }

  String getStreamUrl(
    String trackId, {
    AudioQuality quality = AudioQuality.original,
    String? expectedContentType,
  }) {
    return resolveTrackStreamUri(
      trackId,
      apiBaseUrl: _dio.options.baseUrl,
      quality: quality,
      expectedContentType: expectedContentType,
    ).toString();
  }

  Future<List<AudioQuality>> getAudioQualities() async {
    final response = await _dio.get<Map<String, dynamic>>(
      '/api/system/capabilities',
    );
    final transcoding = response.data?['transcoding'];
    if (transcoding is! Map || transcoding['available'] != true) {
      return [AudioQuality.original];
    }
    final profiles = transcoding['profiles'];
    return [
      AudioQuality.original,
      if (profiles is List)
        ...AudioQuality.values.where(
          (quality) =>
              quality != AudioQuality.original &&
              profiles.contains(quality.name),
        ),
    ];
  }

  static const Duration transcodeProbeTimeout = Duration(seconds: 90);

  Future<({AudioQuality quality, String? contentType})> getAudioRepresentation(
    String trackId,
    AudioQuality requested, {
    CancelToken? cancelToken,
  }) async {
    final response = await _dio.head<void>(
      getStreamUrl(trackId, quality: requested),
      cancelToken: cancelToken,
      options: Options(receiveTimeout: transcodeProbeTimeout),
    );
    return (
      quality: AudioQuality.parse(
        response.headers.value('x-follow-audio-profile'),
      ),
      contentType: response.headers
          .value('content-type')
          ?.split(';')
          .first
          .trim(),
    );
  }

  /// Waits until the server can stream [quality] at once.
  ///
  /// The server transcodes a whole track before it sends the first byte, so
  /// asking for one byte returns as soon as the converted file is cached.
  Future<void> prepareAudioRepresentation(
    String trackId,
    AudioQuality quality, {
    CancelToken? cancelToken,
  }) async {
    final response = await _dio.get<ResponseBody>(
      getStreamUrl(trackId, quality: quality),
      cancelToken: cancelToken,
      options: Options(
        headers: {'Range': 'bytes=0-0'},
        responseType: ResponseType.stream,
        receiveTimeout: transcodeProbeTimeout,
      ),
    );
    // A server that ignores the range would send the whole file.
    await response.data?.stream.listen(null).cancel();
  }

  /// Asks the server to convert the tracks that play next ahead of time. It
  /// answers at once and converts when nobody is waiting for another track.
  Future<void> prepareTracks(List<String> trackIds, AudioQuality quality) =>
      _dio.post<void>(
        '/api/tracks/prepare',
        data: {'ids': trackIds, 'quality': quality.name},
      );

  /// Saves the audio of [track] to [path]. Audio larger than [maxBytes] is
  /// abandoned as soon as that is known.
  Future<({AudioQuality quality, String? contentType})> downloadAudio(
    Track track,
    AudioQuality quality,
    String path, {
    required int maxBytes,
    required CancelToken cancelToken,
  }) async {
    final uri = resolveTrackStreamUri(
      track.id,
      apiBaseUrl: _dio.options.baseUrl,
      quality: quality,
      expectedAudioVersion: track.audioVersion,
    );
    final response = await _dio.download(
      uri.toString(),
      path,
      cancelToken: cancelToken,
      options: Options(receiveTimeout: transcodeProbeTimeout),
      onReceiveProgress: (received, total) {
        if ((total > maxBytes || received > maxBytes) &&
            !cancelToken.isCancelled) {
          cancelToken.cancel('Larger than the cache allows');
        }
      },
    );
    return (
      quality: AudioQuality.parse(
        response.headers.value('x-follow-audio-profile'),
      ),
      contentType: response.headers
          .value('content-type')
          ?.split(';')
          .first
          .trim(),
    );
  }

  /// Native players hide the response behind a failed load, so ask the server
  /// directly whether its music drive is the reason. False when unsure.
  Future<bool> isLibraryOffline(String trackId) async {
    try {
      await _dio
          .head<void>(getStreamUrl(trackId, quality: AudioQuality.original))
          .timeout(const Duration(seconds: 5));
      return false;
    } on TimeoutException {
      return false;
    } on DioException catch (error) {
      return error.response?.statusCode == 503 &&
          error.response?.headers.value('x-follow-error') == 'LIBRARY_OFFLINE';
    }
  }

  // ============ Artists ============

  Future<List<Artist>> getArtists() async {
    final response = await _dio.get('/api/artists');
    // Entries whose files are all missing would only open an empty page.
    return (response.data as List)
        .map((e) => Artist.fromJson(e))
        .where((item) => item.trackCount != 0)
        .toList();
  }

  Future<Artist> getArtistById(String id) async {
    final response = await _dio.get('/api/artists/$id');
    return Artist.fromJson(response.data);
  }

  // ============ Albums ============

  Future<List<Album>> getAlbums() async {
    final response = await _dio.get('/api/albums');
    // Entries whose files are all missing would only open an empty page.
    return (response.data as List)
        .map((e) => Album.fromJson(e))
        .where((item) => item.trackCount != 0)
        .toList();
  }

  Future<Album> getAlbumById(String id) async {
    final response = await _dio.get('/api/albums/$id');
    return Album.fromJson(response.data);
  }

  // ============ Playlists ============

  Future<List<Playlist>> getPlaylists() async {
    final response = await _dio.get('/api/playlists');
    return (response.data as List).map((e) => Playlist.fromJson(e)).toList();
  }

  Future<PlaylistDetail> getPlaylistById(String id) async {
    final response = await _dio.get('/api/playlists/$id');
    return PlaylistDetail.fromJson(response.data);
  }

  Future<Playlist> createPlaylist(String name, {String? description}) async {
    final response = await _dio.post(
      '/api/playlists',
      data: {'name': name, if (description != null) 'description': description},
    );
    return Playlist.fromJson(response.data);
  }

  Future<void> updatePlaylist(
    String id, {
    required String name,
    required String description,
    required bool isPublic,
  }) async {
    await _dio.put(
      '/api/playlists/$id',
      data: {
        'name': name,
        'description': description.isEmpty ? null : description,
        'isPublic': isPublic,
      },
    );
  }

  Future<void> reorderPlaylist(String id, List<String> trackIds) async {
    await _dio.put(
      '/api/playlists/$id/tracks/reorder',
      data: {'trackIds': trackIds},
    );
  }

  Future<void> deletePlaylist(String id) async {
    await _dio.delete('/api/playlists/$id');
  }

  Future<void> addTrackToPlaylist(String playlistId, String trackId) async {
    await _dio.post(
      '/api/playlists/$playlistId/tracks',
      data: {'trackId': trackId},
    );
  }

  Future<void> removeTrackFromPlaylist(
    String playlistId,
    String trackId,
  ) async {
    await _dio.delete('/api/playlists/$playlistId/tracks/$trackId');
  }

  // ============ Favorites ============

  Future<List<Track>> getFavorites() async {
    final response = await _dio.get('/api/user/favorites');
    return (response.data as List).map((e) => Track.fromJson(e)).toList();
  }

  Future<void> addToFavorites(String trackId) async {
    await _dio.post('/api/user/favorites/$trackId');
  }

  Future<void> removeFromFavorites(String trackId) async {
    await _dio.delete('/api/user/favorites/$trackId');
  }

  Future<bool> checkFavorite(String trackId) async {
    final response = await _dio.get('/api/user/favorites/$trackId/check');
    return response.data['isFavorite'] ?? false;
  }

  // ============ History ============

  Future<List<Track>> getHistory() async {
    final response = await _dio.get('/api/user/history');
    return (response.data as List).map((e) {
      // Server returns {track: TrackDto, playedAt: ..., playDurationSeconds: ...}
      return Track.fromJson(e['track']);
    }).toList();
  }

  Future<void> addToHistory(String trackId) async {
    await _dio.post('/api/user/history', data: {'trackId': trackId});
  }

  Future<void> removeFromHistory(String trackId) async {
    await _dio.delete('/api/user/history/$trackId');
  }
}

class TrackListResponse {
  final List<Track> tracks;
  final int totalCount;
  final int page;
  final int pageSize;
  final int totalPages;

  TrackListResponse({
    required this.tracks,
    required this.totalCount,
    required this.page,
    required this.pageSize,
    required this.totalPages,
  });

  factory TrackListResponse.fromJson(Map<String, dynamic> json) {
    return TrackListResponse(
      tracks:
          (json['tracks'] as List?)?.map((e) => Track.fromJson(e)).toList() ??
          [],
      totalCount: json['totalCount'] ?? 0,
      page: json['page'] ?? 1,
      pageSize: json['pageSize'] ?? 20,
      totalPages: json['totalPages'] ?? 0,
    );
  }
}
