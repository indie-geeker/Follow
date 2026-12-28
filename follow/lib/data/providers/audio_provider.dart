import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:audio_session/audio_session.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:just_audio/just_audio.dart';
import 'package:just_audio_background/just_audio_background.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:follow/core/cache/cache_settings_provider.dart';
import 'package:follow/core/cache/song_cache.dart';
import 'package:follow/core/network/media_url.dart';
import 'package:follow/core/network/audio_quality.dart';
import 'package:follow/data/providers/audio_quality_provider.dart';
import 'package:follow/core/platform/platform_capabilities.dart';
import 'package:follow/data/models/track.dart';
import 'package:follow/data/providers/api_provider.dart';
import 'package:follow/data/providers/download_provider.dart';
import 'package:follow/data/providers/history_provider.dart';
import 'package:follow/data/providers/lyrics_provider.dart';
import 'package:follow/data/providers/track_provider.dart';
import 'package:follow/data/services/api/api_client.dart';
import 'package:follow/data/services/api/api_service.dart';
import 'package:follow/data/services/auth/secure_token_store.dart';

part 'audio_provider.g.dart';

const _prefQueueKey = 'follow.playback.queue.v1';
const _prefIndexKey = 'follow.playback.current_index.v1';
const _prefModeKey = 'follow.playback.play_mode.v1';
const _prefVolumeKey = 'follow.playback.volume.v1';

/// Current playing track state
@Riverpod(keepAlive: true)
class CurrentTrack extends _$CurrentTrack {
  @override
  Track? build() => null;

  void setTrack(Track? track) {
    state = track;
  }
}

/// Play queue
@Riverpod(keepAlive: true)
class PlayQueue extends _$PlayQueue {
  @override
  List<Track> build() => [];

  void setQueue(List<Track> tracks) {
    state = tracks;
  }

  void addToQueue(Track track) {
    state = [...state, track];
  }

  void insertAt(int index, Track track) {
    final clamped = index.clamp(0, state.length);
    final updated = [...state]..insert(clamped, track);
    state = updated;
  }

  void removeFromQueue(int index) {
    if (index >= 0 && index < state.length) {
      state = [...state]..removeAt(index);
    }
  }

  void clearQueue() {
    state = [];
  }
}

/// Current queue index
@Riverpod(keepAlive: true)
class CurrentIndex extends _$CurrentIndex {
  @override
  int build() => 0;

  void setIndex(int index) {
    state = index;
  }
}

/// Playlist that supplied the current queue, when the queue still matches it.
@Riverpod(keepAlive: true)
class CurrentPlaylistId extends _$CurrentPlaylistId {
  @override
  String? build() => null;

  void setPlaylistId(String? playlistId) {
    state = playlistId;
  }
}

/// Shuffled indices provider — only regenerated explicitly via reshuffle()
@Riverpod(keepAlive: true)
class ShuffledIndices extends _$ShuffledIndices {
  @override
  List<int> build() => [];

  /// Generate a new shuffle order based on current queue length
  void reshuffle(int queueLength) {
    state = List.generate(queueLength, (i) => i)..shuffle();
  }

  /// Remove a queue index and adjust remaining indices to stay valid.
  void removeIndex(int removedIndex) {
    state = state
        .where((i) => i != removedIndex)
        .map((i) => i > removedIndex ? i - 1 : i)
        .toList();
  }

  /// Insert a queue index and shift indices at or after [insertedIndex].
  void insertIndex(int insertedIndex, {int? afterIndex}) {
    final shifted = state
        .map((i) => i >= insertedIndex ? i + 1 : i)
        .toList(growable: true);
    if (afterIndex != null) {
      final adjustedAfter = afterIndex >= insertedIndex
          ? afterIndex + 1
          : afterIndex;
      final pos = shifted.indexOf(adjustedAfter);
      if (pos != -1) {
        shifted.insert(pos + 1, insertedIndex);
        state = shifted;
        return;
      }
    }
    shifted.add(insertedIndex);
    state = shifted;
  }
}

class MissingTrackSourceException implements Exception {
  const MissingTrackSourceException();

  @override
  String toString() => 'Source file is missing.';
}

/// The server is reachable but its music drive is not, so no track can play.
class LibraryOfflineException implements Exception {
  const LibraryOfflineException();

  @override
  String toString() => 'Music library is offline.';
}

bool isLibraryOfflineError(Object error) =>
    error is LibraryOfflineException ||
    (error is DioException &&
        error.response?.statusCode == 503 &&
        error.response?.headers.value('x-follow-error') == 'LIBRARY_OFFLINE');

/// Whether [text] names HTTP status [code]. Ports, byte counts and track ids can
/// contain the same digits, so only the standalone number counts.
bool _mentionsStatus(String text, int code) =>
    RegExp('(?<![\\w-])$code(?![\\w-])').hasMatch(text);

int? _extractPlaybackHttpStatus(Object error) {
  if (error is DioException) {
    return error.response?.statusCode;
  }
  if (error is PlayerException) {
    final code = error.code;
    if (code == 404 || code == 429 || code == 503) return code;
    final msg = error.message?.toLowerCase() ?? '';
    if (_mentionsStatus(msg, 429) || msg.contains('too many requests')) {
      return 429;
    }
    if (_mentionsStatus(msg, 503) || msg.contains('service unavailable')) {
      return 503;
    }
    if (_mentionsStatus(msg, 404) || msg.contains('not found')) {
      return 404;
    }
    return null;
  }
  if (error is PlatformException) {
    final parsed = int.tryParse(error.code);
    if (parsed == 404 || parsed == 429 || parsed == 503) return parsed;
    final msg = error.message?.toLowerCase() ?? '';
    if (_mentionsStatus(msg, 429) || msg.contains('too many requests')) {
      return 429;
    }
    if (_mentionsStatus(msg, 503) || msg.contains('service unavailable')) {
      return 503;
    }
    if (_mentionsStatus(msg, 404) || msg.contains('not found')) {
      return 404;
    }
    return null;
  }
  if (error is HttpException) {
    final msg = error.message.toLowerCase();
    if (_mentionsStatus(msg, 429) || msg.contains('too many requests')) {
      return 429;
    }
    if (_mentionsStatus(msg, 503) || msg.contains('service unavailable')) {
      return 503;
    }
    if (_mentionsStatus(msg, 404) || msg.contains('not found')) {
      return 404;
    }
  }
  return null;
}

/// Shown while playback waits for the server to come back.
class _WaitingForServerException implements Exception {
  const _WaitingForServerException();
}

String playbackFailureMessage(Object error) {
  if (error is _WaitingForServerException) {
    return '无法连接服务器，恢复连接后会自动继续播放';
  }
  if (error is MissingTrackSourceException ||
      (error is StateError && error.message == 'Source file is missing.')) {
    return '此歌曲源文件已缺失，无法播放';
  }
  if (isLibraryOfflineError(error)) {
    return '服务器的音乐硬盘未连接，暂时无法播放；已下载的歌曲不受影响';
  }
  switch (_extractPlaybackHttpStatus(error)) {
    case 404:
      return '此歌曲源文件已缺失，无法播放';
    case 429:
      return '请求过于频繁，请稍后再试';
    case 503:
      return '服务器正在转码或繁忙，请稍后重试';
    default:
      return '无法播放此歌曲，请检查网络后重试';
  }
}

bool isAudioAuthError(Object error) {
  if (error is DioException) {
    return error.response?.statusCode == 401;
  }
  if (error is PlayerException) {
    if (error.code == 401 || error.code == -12938 || error.code == -1013) {
      return true;
    }
    final message = error.message?.toLowerCase() ?? '';
    if (_mentionsStatus(message, 401) ||
        message.contains('-12938') ||
        message.contains('-1013') ||
        message.contains('unauthorized') ||
        message.contains('token expired')) {
      return true;
    }
  }
  if (error is PlatformException) {
    if (error.code == '401' ||
        error.code == '-12938' ||
        error.code == '-1013') {
      return true;
    }
    final message = error.message?.toLowerCase() ?? '';
    if (_mentionsStatus(message, 401) ||
        message.contains('-12938') ||
        message.contains('-1013') ||
        message.contains('unauthorized') ||
        message.contains('token expired')) {
      return true;
    }
  }
  if (error is HttpException) {
    final message = error.message.toLowerCase();
    if (_mentionsStatus(message, 401) ||
        message.contains('unauthorized') ||
        message.contains('token expired')) {
      return true;
    }
  }
  final text = error.toString().toLowerCase();
  return _mentionsStatus(text, 401) ||
      text.contains('unauthorized') ||
      text.contains('token expired');
}

bool isTransientTranscodeError(Object error) {
  if (isAudioAuthError(error) || isLibraryOfflineError(error)) return false;
  if (error is TimeoutException) return true;
  if (error is DioException) {
    if (error.type == DioExceptionType.cancel) return false;
    if (error.response?.statusCode == 503) return true;
    return error.type == DioExceptionType.receiveTimeout ||
        error.type == DioExceptionType.connectionTimeout;
  }
  if (error is PlayerException) {
    if (error.code == 503) return true;
    final msg = error.message?.toLowerCase() ?? '';
    return _mentionsStatus(msg, 503) ||
        msg.contains('service unavailable') ||
        msg.contains('timed out') ||
        msg.contains('timeout');
  }
  if (error is PlatformException) {
    if (error.code == '503') return true;
    final msg = error.message?.toLowerCase() ?? '';
    return _mentionsStatus(msg, 503) ||
        msg.contains('service unavailable') ||
        msg.contains('timed out') ||
        msg.contains('timeout');
  }
  if (error is HttpException) {
    final msg = error.message.toLowerCase();
    return _mentionsStatus(msg, 503) ||
        msg.contains('service unavailable') ||
        msg.contains('timed out') ||
        msg.contains('timeout');
  }
  final text = error.toString().toLowerCase();
  return _mentionsStatus(text, 503) ||
      text.contains('service unavailable') ||
      text.contains('timed out') ||
      text.contains('timeout');
}

Duration _parseRetryAfter(
  DioException error, {
  Duration fallback = const Duration(seconds: 5),
}) {
  final raw = error.response?.headers.value('retry-after')?.trim();
  if (raw != null) {
    final seconds = int.tryParse(raw);
    if (seconds != null && seconds >= 0) {
      return Duration(seconds: seconds.clamp(1, 15));
    }
  }
  return fallback;
}

@visibleForTesting
Map<String, dynamic> serializeLightweightTrack(Track track) =>
    _serializeLightweightTrack(track);

@visibleForTesting
Track? deserializeLightweightTrack(Object? raw) =>
    _deserializeLightweightTrack(raw);

Map<String, dynamic> _serializeLightweightTrack(Track track) {
  return {
    'id': track.id,
    'title': track.title,
    'durationSeconds': track.durationSeconds,
    if (track.coverUrl != null) 'coverUrl': track.coverUrl,
    if (track.lyricsUrl != null) 'lyricsUrl': track.lyricsUrl,
    if (track.externalLyrics) 'externalLyrics': true,
    if (track.lyricsInstrumental) 'lyricsInstrumental': true,
    if (track.lyricsFormat != null) 'lyricsFormat': track.lyricsFormat,
    if (track.codec != null) 'codec': track.codec,
    if (track.isLossless != null) 'isLossless': track.isLossless,
    if (track.sampleRateHz != null) 'sampleRateHz': track.sampleRateHz,
    if (track.bitDepth != null) 'bitDepth': track.bitDepth,
    if (track.bitRateKbps != null) 'bitRateKbps': track.bitRateKbps,
    if (track.downloadedQuality != null)
      'downloadedQuality': track.downloadedQuality,
    if (track.bitRate > 0) 'bitRate': track.bitRate,
    if (track.format != null) 'format': track.format,
    if (track.artist != null)
      'artist': {'id': track.artist!.id, 'name': track.artist!.name},
    if (track.album != null)
      'album': {'id': track.album!.id, 'title': track.album!.title},
    if (track.missingSince != null)
      'missingSince': track.missingSince!.toIso8601String(),
    if (track.audioVersion != null) 'audioVersion': track.audioVersion,
    if (track.metadataLocked) 'metadataLocked': true,
    if (track.isDownloaded) 'isDownloaded': true,
    if (track.localPath != null) 'localPath': track.localPath,
  };
}

Track? _deserializeLightweightTrack(Object? raw) {
  if (raw is! Map<String, dynamic>) return null;
  final id = raw['id'];
  final title = raw['title'];
  if (id is! String || id.isEmpty || title is! String) return null;
  final artistMap = raw['artist'];
  final albumMap = raw['album'];
  return Track(
    id: id,
    title: title,
    durationSeconds: (raw['durationSeconds'] as num?)?.toInt() ?? 0,
    coverUrl: raw['coverUrl'] as String?,
    lyricsUrl: raw['lyricsUrl'] as String?,
    externalLyrics: raw['externalLyrics'] as bool? ?? false,
    lyricsInstrumental: raw['lyricsInstrumental'] as bool? ?? false,
    lyricsFormat: raw['lyricsFormat'] as String?,
    codec: raw['codec'] as String?,
    isLossless: raw['isLossless'] as bool?,
    sampleRateHz: (raw['sampleRateHz'] as num?)?.toInt(),
    bitDepth: (raw['bitDepth'] as num?)?.toInt(),
    bitRateKbps: (raw['bitRateKbps'] as num?)?.toInt(),
    downloadedQuality: raw['downloadedQuality'] as String?,
    bitRate: (raw['bitRate'] as num?)?.toInt() ?? 0,
    format: raw['format'] as String?,
    artist:
        artistMap is Map<String, dynamic> &&
            artistMap['id'] is String &&
            artistMap['name'] is String
        ? Artist(
            id: artistMap['id'] as String,
            name: artistMap['name'] as String,
          )
        : null,
    album:
        albumMap is Map<String, dynamic> &&
            albumMap['id'] is String &&
            albumMap['title'] is String
        ? Album(
            id: albumMap['id'] as String,
            title: albumMap['title'] as String,
          )
        : null,
    missingSince: DateTime.tryParse(raw['missingSince'] as String? ?? ''),
    audioVersion: raw['audioVersion'] as String?,
    metadataLocked: raw['metadataLocked'] as bool? ?? false,
    isDownloaded: raw['isDownloaded'] as bool? ?? false,
    localPath: raw['localPath'] as String?,
  );
}

Future<T> publishTrackBeforePreparation<T>({
  required Track track,
  required void Function(Track track) publish,
  required Future<T> Function() prepare,
}) {
  publish(track);
  return prepare();
}

/// Starts playback and observes its lifetime Future without waiting for the
/// track to pause, stop, or complete.
Future<void> startPlaybackWithoutWaitingForCompletion({
  required Future<void> Function() play,
  required void Function(Object error, StackTrace stackTrace) onError,
}) async {
  final playback = play();
  unawaited(
    playback.then<void>(
      (_) {},
      onError: (Object error, StackTrace stackTrace) {
        onError(error, stackTrace);
      },
    ),
  );
}

(double, double) nextMuteVolume({
  required double current,
  required double lastAudible,
}) {
  if (current > 0) return (0.0, current);

  final restored = lastAudible > 0 ? lastAudible : 1.0;
  return (restored, restored);
}

/// Resolves the queue index shown by an adjacent-track gesture or manual skip.
///
/// Keeping this calculation pure lets the player's preview page use exactly
/// the same sequence and shuffle order as committed playback.
/// In [PlayMode.single], manual skips still move to adjacent tracks while
/// natural completion repeats the current track.
int? resolveAdjacentQueueIndex({
  required int queueLength,
  required int currentIndex,
  required PlayMode mode,
  required List<int> shuffledIndices,
  required int delta,
}) {
  assert(delta == -1 || delta == 1);
  if (queueLength <= 0) return null;

  if (mode == PlayMode.shuffle) {
    if (shuffledIndices.isEmpty) return null;
    final currentShuffledPosition = shuffledIndices.indexOf(currentIndex);
    if (currentShuffledPosition == -1) return shuffledIndices.first;
    final adjacentPosition =
        (currentShuffledPosition + delta + shuffledIndices.length) %
        shuffledIndices.length;
    return shuffledIndices[adjacentPosition];
  }

  return (currentIndex + delta + queueLength) % queueLength;
}

@Riverpod(keepAlive: true)
class PlaybackFailure extends _$PlaybackFailure {
  @override
  String? build() => null;

  void report(Object error) {
    state = playbackFailureMessage(error);
  }

  void clear() {
    state = null;
  }
}

/// Audio Player Service
typedef PlaybackTokenReader = Future<AuthTokenPair?> Function();
typedef PlaybackTokenRefresher = Future<AuthTokenPair?> Function();
typedef LocalTrackPathResolver = Future<String?> Function(String trackId);
typedef PlaybackSourceLoader =
    Future<void> Function(Track track, AuthTokenPair? tokens);
typedef PlaybackStarter = Future<void> Function();
typedef PlaybackSeeker = Future<void> Function(Duration position);
typedef PlaybackStopper = Future<void> Function();
typedef PlaybackPlayerDisposer = Future<void> Function();
typedef PlaybackHistoryWriter = Future<void> Function(String trackId);
typedef PlaybackErrorObserver =
    void Function(Object error, StackTrace stackTrace);
typedef RemoteAudioSourceSetter =
    Future<void> Function(String url, AuthTokenPair? tokens, MediaItem item);
typedef LocalAudioSourceSetter =
    Future<void> Function(String localPath, MediaItem item);
typedef PlaybackLoadInterrupter = Future<void> Function();
typedef PlaybackPlayingReader = bool Function();
typedef PlaybackPositionReader = Duration Function();
typedef RetryDelayMapper = Duration Function(Duration delay);

class AudioPlayerService {
  final AudioPlayer _player = AudioPlayer(
    useProxyForRequestHeaders: shouldUseAudioProxyForRequestHeaders(
      defaultTargetPlatform,
    ),
  );
  ApiService get _apiService => _ref.read(apiServiceProvider);
  final Ref _ref;
  late final PlaybackTokenReader _tokenReader;
  late final PlaybackTokenRefresher _tokenRefresher;
  late final LocalTrackPathResolver _localTrackPathResolver;
  late final bool _usesDefaultLocalPathResolver;
  late final PlaybackSourceLoader _sourceLoader;
  late final PlaybackStarter _playbackStarter;
  late final PlaybackSeeker _seeker;
  late final PlaybackStopper _stopper;
  late final PlaybackPlayerDisposer _playerDisposer;
  late final PlaybackHistoryWriter _historyWriter;
  late final RemoteAudioSourceSetter _remoteSourceSetter;
  late final LocalAudioSourceSetter _localSourceSetter;
  late final PlaybackLoadInterrupter _playerLoadInterrupter;
  late final PlaybackPlayingReader _playingReader;
  late final PlaybackPositionReader _positionReader;
  late final RetryDelayMapper _retryDelayMapper;
  final PlaybackErrorObserver? _errorObserver;
  final Stream<PlayerState> _playerStateStream;
  late final StreamSubscription<PlayerState> _playerStateSubscription;
  late final StreamSubscription<PlayerException> _playerErrorSubscription;
  StreamSubscription<void>? _becomingNoisySubscription;
  StreamSubscription<AudioInterruptionEvent>? _interruptionSubscription;
  final audioRepresentation =
      ValueNotifier<({String trackId, AudioQuality quality, bool offline})?>(
        null,
      );
  static const Duration _authRecoveryCooldown = Duration(seconds: 30);

  /// Waits between attempts to pick a dropped stream up again.
  static const _streamRetryDelays = [
    Duration(seconds: 1),
    Duration(seconds: 3),
    Duration(seconds: 8),
    Duration(seconds: 15),
  ];
  static const _streamRetryReset = Duration(minutes: 1);

  /// Playing on for this long means that picking the stream up again worked.
  static const _streamProgress = Duration(seconds: 10);

  /// How long a playing song may wait without receiving any audio. iOS stops
  /// trying after a longer outage but reports it as buffering, forever.
  static const _defaultStallTimeout = Duration(seconds: 15);

  /// How far the current song must be buffered before the next one may compete
  /// with it for the connection.
  static const _preloadBufferAhead = Duration(seconds: 30);

  /// How many of the next songs the server converts ahead of time.
  static const _preparedSongs = 2;

  /// How long the upcoming songs must stay the same before the server is asked
  /// to convert them, so that skipping through a queue converts nothing.
  static const _prepareDelay = Duration(seconds: 2);

  /// How much later than the player itself the app may notice an outage. A
  /// failure from before that had another cause, and music must not start out
  /// of nowhere when some later outage ends.
  static const _lateOutageNotice = Duration(minutes: 1);

  int _playbackGeneration = 0;
  int _queueSelectionVersion = 0;
  int? _activePlaybackGeneration;
  int? _inFlightPlayerLoadGeneration;
  int? _lastAuthRecoveredGeneration;
  DateTime? _lastAuthRecoveryAt;
  late final DateTime Function() _clock;
  String? _activeAccessToken;
  String? _loadedTrackId;
  CancelToken? _activeProbeCancelToken;
  CancelToken? _qualitySwitchToken;
  Future<void> _commitTail = Future<void>.value();
  bool _disposed = false;
  bool _needsInitialLoadForRestoredTrack = false;
  ({String trackId, Duration position})? _pendingSeek;
  Duration? _recoveryPosition;
  int _streamRetries = 0;
  String? _lastDroppedTrackId;
  DateTime? _lastStreamDropAt;
  Duration _lastDropPosition = Duration.zero;
  final ValueNotifier<bool> _reconnecting = ValueNotifier(false);
  List<Track>? _persistedQueue;
  bool _playsStoredFile = false;
  CachedSong? _playingCachedSong;
  CancelToken? _preloadToken;
  String? _preloadKey;
  bool _preloadStarvedPlayback = false;
  Timer? _prepareTimer;
  String? _preparedKey;
  Duration _bufferedPosition = Duration.zero;
  StreamSubscription<Duration>? _bufferedPositionSubscription;

  /// How far the progress bars show the current song as buffered.
  final ValueNotifier<Duration> _shownBuffer = ValueNotifier(Duration.zero);
  bool _showsStoredFile = false;
  late final bool Function() _serverOffline;
  late final Duration _stallTimeout;
  late final Future<void> Function() _playbackPauser;
  Timer? _stallTimer;
  bool _buffering = false;

  /// The playback that a lost connection ended, and that continues once the
  /// server answers again. Any newer playback makes it stale.
  int? _interruptedGeneration;
  DateTime? _interruptedAt;
  int? _pausedGeneration;
  bool _resumeAfterInterruption = false;
  double? _preDuckVolume;

  AudioPlayerService(
    this._ref, {
    PlaybackTokenReader? tokenReader,
    PlaybackTokenRefresher? tokenRefresher,
    LocalTrackPathResolver? localTrackPathResolver,
    PlaybackSourceLoader? sourceLoader,
    PlaybackStarter? playbackStarter,
    PlaybackSeeker? seeker,
    PlaybackStopper? stopper,
    PlaybackPlayerDisposer? playerDisposer,
    PlaybackHistoryWriter? historyWriter,
    PlaybackErrorObserver? errorObserver,
    Stream<PlayerState>? playerStateStream,
    bool restorePersistedState = false,
    @visibleForTesting Stream<PlayerException>? playerErrorStream,
    @visibleForTesting RemoteAudioSourceSetter? remoteSourceSetter,
    @visibleForTesting LocalAudioSourceSetter? localSourceSetter,
    @visibleForTesting PlaybackLoadInterrupter? playerLoadInterrupter,
    @visibleForTesting PlaybackPlayingReader? playingReader,
    @visibleForTesting PlaybackPositionReader? positionReader,
    @visibleForTesting RetryDelayMapper? retryDelayMapper,
    @visibleForTesting DateTime Function()? clock,
    @visibleForTesting Stream<Duration>? bufferedPositionStream,
    @visibleForTesting bool Function()? serverOffline,
    @visibleForTesting Duration? stallTimeout,
    @visibleForTesting Future<void> Function()? playbackPauser,
  }) : _errorObserver = errorObserver,
       _playerStateStream = playerStateStream ?? const Stream.empty() {
    _clock = clock ?? DateTime.now;
    _serverOffline = serverOffline ?? (() => ApiClient.reachability.isOffline);
    _stallTimeout = stallTimeout ?? _defaultStallTimeout;
    _playbackPauser = playbackPauser ?? _player.pause;
    _tokenReader = tokenReader ?? ApiClient.tokenStore.readTokens;
    _tokenRefresher = tokenRefresher ?? ApiClient.refreshAccessToken;
    _localTrackPathResolver =
        localTrackPathResolver ?? resolveDownloadedTrackPath;
    _usesDefaultLocalPathResolver = localTrackPathResolver == null;
    _sourceLoader = sourceLoader ?? _loadTrackSource;
    _playbackStarter = playbackStarter ?? _player.play;
    _seeker = seeker ?? ((position) => _player.seek(position));
    _stopper = stopper ?? _player.stop;
    _playerDisposer = playerDisposer ?? _player.dispose;
    _historyWriter =
        historyWriter ?? ((trackId) => _apiService.addToHistory(trackId));
    _remoteSourceSetter = remoteSourceSetter ?? _defaultSetRemoteAudioSource;
    _localSourceSetter = localSourceSetter ?? _defaultSetLocalAudioSource;
    _playerLoadInterrupter = playerLoadInterrupter ?? _player.stop;
    _playingReader = playingReader ?? (() => _player.playing);
    _positionReader = positionReader ?? (() => _player.position);
    _retryDelayMapper = retryDelayMapper ?? ((duration) => duration);
    final stateStream = playerStateStream ?? _player.playerStateStream;
    _playerStateSubscription = stateStream.listen(
      (state) {
        _buffering = state.processingState == ProcessingState.buffering;
        _watchForStall();
        if (state.processingState == ProcessingState.completed) {
          _handlePlaybackCompletion();
        } else if (state.processingState == ProcessingState.buffering) {
          _yieldPreloadToPlayback();
        } else if (state.processingState == ProcessingState.ready) {
          _preloadNextWhenIdle();
        }
      },
      onError: (Object error, StackTrace stackTrace) {
        _handlePlayerStreamError(error, stackTrace);
      },
    );
    _playerErrorSubscription = (playerErrorStream ?? _player.errorStream)
        .listen((error) => _handlePlayerStreamError(error, StackTrace.current));
    _bufferedPositionSubscription =
        (bufferedPositionStream ?? _player.bufferedPositionStream).listen((
          position,
        ) {
          _bufferedPosition = position;
          _updateShownBuffer();
          _watchForStall();
          _preloadNextWhenIdle();
        }, onError: (_) {});
    unawaited(_initAudioSession());
    if (restorePersistedState) {
      unawaited(restorePlaybackState());
    }
  }

  AudioPlayer get player => _player;

  Stream<Duration?> get positionStream => _player.positionStream;
  Stream<Duration?> get durationStream => _player.durationStream;
  Stream<PlayerState> get playerStateStream => _player.playerStateStream;
  Stream<bool> get playingStream => _player.playingStream;
  Stream<double> get volumeStream => _player.volumeStream;

  /// True while audio is loading, including while a dropped stream reconnects.
  Stream<bool> get bufferingStream => Stream<bool>.multi((controller) {
    var buffering = false;
    void emit() => controller.add(buffering || _reconnecting.value);
    final states =
        (_playerStateStream == const Stream<PlayerState>.empty()
                ? _player.playerStateStream
                : _playerStateStream)
            .listen(
              (state) {
                buffering =
                    state.processingState == ProcessingState.loading ||
                    state.processingState == ProcessingState.buffering;
                emit();
              },
              onError: controller.addError,
              onDone: controller.close,
            );
    _reconnecting.addListener(emit);
    controller.onCancel = () {
      _reconnecting.removeListener(emit);
      return states.cancel();
    };
  }).distinct();

  /// How far the current song can play without waiting for the network. A
  /// stored song is available as a whole, however little the player has read.
  Stream<Duration> get bufferedPositionStream =>
      Stream<Duration>.multi((controller) {
        void emit() => controller.add(_shownBuffer.value);
        emit();
        _shownBuffer.addListener(emit);
        controller.onCancel = () => _shownBuffer.removeListener(emit);
      });

  void _updateShownBuffer() {
    if (_disposed) return;
    _shownBuffer.value = _showsStoredFile
        ? _player.duration ??
              Duration(
                seconds: _ref.read(currentTrackProvider)?.durationSeconds ?? 0,
              )
        : _bufferedPosition;
  }

  bool get isPlaying => _player.playing;
  Duration get position => _player.position;
  Duration? get duration => _player.duration;

  Future<void> _initAudioSession() async {
    try {
      final session = await AudioSession.instance;
      await session.configure(const AudioSessionConfiguration.music());
      if (_disposed) return;

      _becomingNoisySubscription = session.becomingNoisyEventStream.listen((_) {
        if (!_disposed) {
          unawaited(pause());
        }
      });

      _interruptionSubscription = session.interruptionEventStream.listen(
        _handleAudioInterruption,
      );
    } on MissingPluginException {
      // Headless Flutter test environments do not register audio_session.
    } on PlatformException {
      // Platform does not support audio_session configuration.
    } catch (e) {
      debugPrint('AudioSession configuration skipped: $e');
    }
  }

  void _handleAudioInterruption(AudioInterruptionEvent event) {
    if (_disposed) return;
    if (event.begin) {
      switch (event.type) {
        case AudioInterruptionType.duck:
          _preDuckVolume ??= _player.volume;
          unawaited(_player.setVolume((_preDuckVolume! * 0.3).clamp(0.0, 1.0)));
        case AudioInterruptionType.pause:
        case AudioInterruptionType.unknown:
          _resumeAfterInterruption = _player.playing || _waitsForServer;
          unawaited(pause());
      }
    } else {
      switch (event.type) {
        case AudioInterruptionType.duck:
          final previous = _preDuckVolume;
          _preDuckVolume = null;
          if (previous != null) {
            unawaited(_player.setVolume(previous));
          }
        case AudioInterruptionType.pause:
          if (_resumeAfterInterruption) {
            _resumeAfterInterruption = false;
            unawaited(play());
          }
        case AudioInterruptionType.unknown:
          _resumeAfterInterruption = false;
      }
    }
  }

  Future<void> _persistQueueAndIndex() async {
    _preloadNextWhenIdle();
    try {
      final prefs = await SharedPreferences.getInstance();
      final queue = _ref.read(playQueueProvider);
      final currentIndex = _ref.read(currentIndexProvider);
      // Skipping between songs only moves the index. Encoding a long queue
      // again on every skip would stall the interface.
      if (!identical(queue, _persistedQueue)) {
        final encoded = jsonEncode(
          queue.map(_serializeLightweightTrack).toList(growable: false),
        );
        _persistedQueue = queue;
        await prefs.setString(_prefQueueKey, encoded);
      }
      await prefs.setInt(_prefIndexKey, currentIndex);
    } on MissingPluginException {
      // Uninitialized in headless unit tests.
    } on PlatformException {
      // Ignore storage errors on unsupported platforms.
    } catch (e) {
      _persistedQueue = null;
      debugPrint('Failed to persist playback queue: $e');
    }
  }

  Future<void> _clearPersistedQueueAndIndex() async {
    _persistedQueue = null;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_prefQueueKey);
      await prefs.remove(_prefIndexKey);
    } on MissingPluginException {
      // Uninitialized in headless unit tests.
    } on PlatformException {
      // Ignore storage errors on unsupported platforms.
    } catch (e) {
      debugPrint('Failed to clear persisted playback queue: $e');
    }
  }

  Future<void> _persistPlayMode(PlayMode mode) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefModeKey, mode.name);
    } on MissingPluginException {
      // Uninitialized in headless unit tests.
    } on PlatformException {
      // Ignore storage errors.
    } catch (e) {
      debugPrint('Failed to persist play mode: $e');
    }
  }

  Future<void> _persistVolume(double volume) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setDouble(_prefVolumeKey, volume.clamp(0.0, 1.0));
    } on MissingPluginException {
      // Uninitialized in headless unit tests.
    } on PlatformException {
      // Ignore storage errors.
    } catch (e) {
      debugPrint('Failed to persist volume: $e');
    }
  }

  /// Restores saved queue, index, play mode, and volume from SharedPreferences.
  Future<void> restorePlaybackState() async {
    final startGeneration = _playbackGeneration;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (_disposed || _playbackGeneration != startGeneration) return;

      final savedVolume = prefs.getDouble(_prefVolumeKey);
      if (savedVolume != null && savedVolume >= 0.0 && savedVolume <= 1.0) {
        try {
          await _player.setVolume(savedVolume);
        } catch (_) {}
      }

      if (_disposed || _playbackGeneration != startGeneration) return;

      final savedModeName = prefs.getString(_prefModeKey);
      PlayMode? restoredMode;
      if (savedModeName != null) {
        for (final mode in PlayMode.values) {
          if (mode.name == savedModeName) {
            restoredMode = mode;
            break;
          }
        }
      }

      final queueRaw = prefs.getString(_prefQueueKey);
      if (queueRaw != null &&
          _ref.read(playQueueProvider).isEmpty &&
          _ref.read(currentTrackProvider) == null) {
        final decoded = jsonDecode(queueRaw);
        if (decoded is List) {
          final restoredQueue = decoded
              .map(_deserializeLightweightTrack)
              .whereType<Track>()
              .toList(growable: false);
          if (restoredQueue.isNotEmpty) {
            final savedIndex = prefs.getInt(_prefIndexKey) ?? 0;
            final clampedIndex = savedIndex.clamp(0, restoredQueue.length - 1);
            _ref.read(playQueueProvider.notifier).setQueue(restoredQueue);
            _ref.read(currentIndexProvider.notifier).setIndex(clampedIndex);
            _ref
                .read(currentTrackProvider.notifier)
                .setTrack(restoredQueue[clampedIndex]);
            _needsInitialLoadForRestoredTrack = true;
            if (restoredMode == PlayMode.shuffle) {
              _ref
                  .read(shuffledIndicesProvider.notifier)
                  .reshuffle(restoredQueue.length);
            }
          }
        }
      }

      if (restoredMode != null && !_disposed) {
        _ref.read(playerModeProvider.notifier).restoreMode(restoredMode);
        try {
          await applyPlayMode(restoredMode);
        } catch (_) {}
      }
    } on MissingPluginException {
      // Uninitialized in headless unit tests.
    } on PlatformException {
      // Ignore storage errors.
    } catch (e) {
      debugPrint('Failed to restore playback state: $e');
    }
  }

  void _cancelActiveProbe([String reason = 'Superseded by newer playback']) {
    final token = _activeProbeCancelToken;
    _activeProbeCancelToken = null;
    if (token != null && !token.isCancelled) {
      token.cancel(reason);
    }
  }

  void _interruptInFlightPlayerLoadIfStale() {
    final loadGen = _inFlightPlayerLoadGeneration;
    if (loadGen != null && loadGen != _playbackGeneration) {
      unawaited(_interruptInFlightPlayerLoad());
    }
  }

  Future<void> _interruptInFlightPlayerLoad() async {
    try {
      await _playerLoadInterrupter();
    } catch (_) {
      // Interrupting an in-flight audio load is best-effort.
    }
  }

  int _beginPlayback(Track track) {
    _cancelQualitySwitch();
    _endStreamRecovery();
    final generation = ++_playbackGeneration;
    _activePlaybackGeneration = null;
    _needsInitialLoadForRestoredTrack = false;
    _cancelActiveProbe();
    _stallTimer?.cancel();
    _cancelPreload();
    _cancelPendingPreparation();
    _interruptInFlightPlayerLoadIfStale();
    _ref.read(playbackFailureProvider.notifier).clear();
    _ref.read(currentTrackProvider.notifier).setTrack(track);
    return generation;
  }

  int _beginPlaybackRestart() {
    final generation = ++_playbackGeneration;
    _activePlaybackGeneration = null;
    _needsInitialLoadForRestoredTrack = false;
    _cancelActiveProbe();
    _stallTimer?.cancel();
    _cancelPreload();
    _cancelPendingPreparation();
    _interruptInFlightPlayerLoadIfStale();
    _ref.read(playbackFailureProvider.notifier).clear();
    return generation;
  }

  /// Whether music plays, or will once the current song has loaded.
  bool get _wantsToPlay =>
      _playingReader() ||
      (_activePlaybackGeneration == null &&
          !_needsInitialLoadForRestoredTrack &&
          _pausedGeneration != _playbackGeneration);

  /// Shows [track] as the current song without starting it; [play] loads it.
  Future<void> _selectWithoutPlaying(Track track) async {
    final generation = _invalidatePlayback();
    _loadedTrackId = null;
    _pendingSeek = null;
    _needsInitialLoadForRestoredTrack = true;
    audioRepresentation.value = null;
    _ref.read(playbackFailureProvider.notifier).clear();
    _ref.read(currentTrackProvider.notifier).setTrack(track);
    await _enqueuePlayerMutation(generation, () async {
      try {
        // Stopping keeps the position, which belongs to the previous song.
        await _seeker(Duration.zero);
      } catch (_) {
        // The next load starts at the beginning anyway.
      }
      await _stopper();
    });
  }

  int _invalidatePlayback() {
    _cancelQualitySwitch();
    _activePlaybackGeneration = null;
    final generation = ++_playbackGeneration;
    _cancelActiveProbe();
    _stallTimer?.cancel();
    _cancelPreload();
    _cancelPendingPreparation();
    _endStreamRecovery();
    _interruptInFlightPlayerLoadIfStale();
    return generation;
  }

  bool _isCurrentPlayback(int generation) {
    return generation == _playbackGeneration;
  }

  Future<void> _enqueuePlayerMutation(
    int generation,
    Future<void> Function() mutation, {
    bool requireCurrentGeneration = true,
  }) {
    final queued = _commitTail.then((_) async {
      if (requireCurrentGeneration && !_isCurrentPlayback(generation)) return;
      await mutation();
    });

    // A failed source/seek/stop operation must not poison later mutations.
    _commitTail = queued.then<void>(
      (_) {},
      onError: (Object _, StackTrace __) {},
    );
    return queued;
  }

  void _reportPlaybackFailure(Object error, StackTrace stackTrace) {
    // Preserve currentTrack so PlayerPage can show a retry banner instead of
    // collapsing to the empty "Nothing Playing" state.
    _ref.read(playbackFailureProvider.notifier).report(error);
    _errorObserver?.call(error, stackTrace);
    debugPrint('Playback failed: $error\n$stackTrace');
  }

  void _reportPlaybackFailureForGeneration(
    int generation,
    Object error,
    StackTrace stackTrace, {
    bool? wanted,
  }) {
    if (!_isCurrentPlayback(generation)) {
      debugPrint('Ignored stale playback failure: $error');
      return;
    }
    wanted ??= _pausedGeneration != generation;

    _activePlaybackGeneration = null;
    _endStreamRecovery();
    final track = _ref.read(currentTrackProvider);
    if (_loadedTrackId != null) {
      // Trying again continues where the song broke off.
      final position = _positionReader();
      if (track != null &&
          _loadedTrackId == track.id &&
          _pendingSeek?.trackId != track.id &&
          position > Duration.zero) {
        _pendingSeek = (trackId: track.id, position: position);
      }
      _loadedTrackId = null;
      unawaited(
        _enqueuePlayerMutation(generation, () async {
          try {
            await _stopper();
          } catch (_) {
            // Stopping stale audio after a load failure is best-effort.
          }
        }),
      );
    }
    _reportPlaybackFailure(error, stackTrace);
    if (wanted && _mayBeCausedByOutage(error)) {
      _interruptedGeneration = generation;
      _interruptedAt = _clock();
      if (_serverOffline()) _showWaitingForServer();
    }
  }

  bool get _waitsForServer =>
      _interruptedGeneration != null &&
      _isCurrentPlayback(_interruptedGeneration!);

  /// Players rarely say why a connection failed, so anything the server did
  /// not answer itself counts.
  bool _mayBeCausedByOutage(Object error) =>
      !isAudioAuthError(error) &&
      !isLibraryOfflineError(error) &&
      !_isMissingSourceError(error) &&
      const {null, 502, 504}.contains(_extractPlaybackHttpStatus(error));

  void _showWaitingForServer() {
    _reconnecting.value = true;
    _ref
        .read(playbackFailureProvider.notifier)
        .report(const _WaitingForServerException());
  }

  /// Continues what an outage ended, unless it was paused or replaced since.
  void handleServerReachability({required bool offline}) {
    if (_disposed) return;
    if (offline) {
      // Slow connections may fail in the player before anything else notices.
      if (!_waitsForServer) return;
      if (_clock().difference(_interruptedAt!) > _lateOutageNotice) {
        _interruptedGeneration = null;
      } else {
        _showWaitingForServer();
      }
      return;
    }
    final track = _ref.read(currentTrackProvider);
    if (_waitsForServer && track != null) {
      unawaited(playTrack(track));
    } else {
      refreshPreload();
    }
  }

  bool _canRecoverFromAuthError(int generation) {
    if (_lastAuthRecoveredGeneration != generation) return true;
    final lastRecoveryAt = _lastAuthRecoveryAt;
    return lastRecoveryAt != null &&
        _clock().difference(lastRecoveryAt) >= _authRecoveryCooldown;
  }

  void _handleDeferredPlaybackFailure(
    int generation,
    Object error,
    StackTrace stackTrace,
  ) {
    if (!_isCurrentPlayback(generation) ||
        _activePlaybackGeneration != generation) {
      debugPrint('Ignored stale deferred playback failure: $error');
      return;
    }

    if (isAudioAuthError(error) && _canRecoverFromAuthError(generation)) {
      unawaited(
        _recoverFromMidPlaybackAuthError(
          generation,
          error,
          stackTrace,
          resumePlayback: true,
        ),
      );
      return;
    }

    _reportPlaybackFailureForGeneration(generation, error, stackTrace);
  }

  void _handlePlayerStreamError(Object error, StackTrace stackTrace) {
    if (_disposed) return;
    // Source-loading failures are handled by the load operation itself.
    final generation = _activePlaybackGeneration;
    if (generation == null || !_isCurrentPlayback(generation)) return;

    if (isAudioAuthError(error) && _canRecoverFromAuthError(generation)) {
      unawaited(
        _recoverFromMidPlaybackAuthError(
          generation,
          error,
          stackTrace,
          resumePlayback: _playingReader(),
        ),
      );
      return;
    }

    unawaited(_reportStreamError(generation, error, stackTrace));
  }

  Future<bool> _isCausedByOfflineLibrary(String trackId, Object error) async {
    if (isLibraryOfflineError(error)) return true;
    final status = _extractPlaybackHttpStatus(error);
    if (isAudioAuthError(error) || (status != null && status != 503)) {
      return false;
    }
    return _apiService.isLibraryOffline(trackId);
  }

  /// A drive ejected mid-song surfaces as a generic player error.
  Future<void> _reportStreamError(
    int generation,
    Object error,
    StackTrace stackTrace,
  ) async {
    // Further errors of the same failure must not start this again.
    _activePlaybackGeneration = null;
    final position = _positionReader();
    final representation = audioRepresentation.value;
    final streamed = representation != null && !representation.offline;
    if (streamed) {
      _recoveryPosition = position;
      _reconnecting.value = true;
    }
    final offline =
        streamed &&
        await _isCausedByOfflineLibrary(representation.trackId, error);
    if (_disposed || !_isCurrentPlayback(generation)) return;
    if (streamed && !offline && _mayRecoverStream(error)) {
      await _recoverDroppedStream(
        generation,
        error,
        stackTrace,
        position: position,
        quality: representation.quality,
      );
      return;
    }
    _reportPlaybackFailureForGeneration(
      generation,
      offline ? const LibraryOfflineException() : error,
      stackTrace,
    );
  }

  /// Waits for audio to arrive, starting over whenever some does.
  void _watchForStall() {
    _stallTimer?.cancel();
    final generation = _activePlaybackGeneration;
    if (_disposed ||
        !_buffering ||
        _playsStoredFile ||
        generation == null ||
        !_isCurrentPlayback(generation)) {
      return;
    }
    _stallTimer = Timer(_stallTimeout, () {
      if (_disposed ||
          !_buffering ||
          _activePlaybackGeneration != generation ||
          !_playingReader()) {
        return;
      }
      unawaited(
        _reportStreamError(
          generation,
          TimeoutException('No audio received', _stallTimeout),
          StackTrace.current,
        ),
      );
    });
  }

  bool _mayRecoverStream(Object error) =>
      !isAudioAuthError(error) &&
      !const {404, 429}.contains(_extractPlaybackHttpStatus(error));

  void _endStreamRecovery() {
    _recoveryPosition = null;
    if (!_disposed) _reconnecting.value = false;
  }

  /// Loads the current song again at [position] after its connection broke,
  /// waiting a little longer before each attempt.
  Future<void> _recoverDroppedStream(
    int generation,
    Object error,
    StackTrace stackTrace, {
    required Duration position,
    required AudioQuality quality,
  }) async {
    final track = _ref.read(currentTrackProvider);
    if (track == null) return;

    // A stored song needs no connection, so an error means it is damaged.
    final damaged = _playingCachedSong;
    if (damaged != null) {
      _playingCachedSong = null;
      await _ref.read(songCacheProvider).remove(damaged);
      if (!_isCurrentPlayback(generation)) return;
    }

    final lastDrop = _lastStreamDropAt;
    if (_lastDroppedTrackId != track.id ||
        lastDrop == null ||
        _clock().difference(lastDrop) >= _streamRetryReset ||
        position - _lastDropPosition >= _streamProgress) {
      _streamRetries = 0;
    }
    _lastDroppedTrackId = track.id;
    _lastDropPosition = position;

    var current = generation;
    var lastError = error;
    var lastTrace = stackTrace;
    while (_streamRetries < _streamRetryDelays.length) {
      final delay = _streamRetryDelays[_streamRetries++];
      _lastStreamDropAt = _clock();
      final cancelToken = CancelToken();
      _cancelActiveProbe('Replaced by stream recovery');
      _activeProbeCancelToken = cancelToken;
      if (!await _delayForGeneration(delay, current, cancelToken)) return;

      current = _beginPlaybackRestart();
      try {
        final tokens = await _tokenReader();
        if (!_isCurrentPlayback(current)) return;
        await _enqueuePlayerMutation(current, () async {
          // The song may have finished downloading in the meantime.
          final downloaded = await _localTrackPathResolver(track.id) != null;
          await _loadTrackSource(
            track,
            tokens,
            requestedQuality: downloaded ? null : quality,
          );
          final resumeAt = _recoveryPosition ?? position;
          if (_isCurrentPlayback(current) && resumeAt > Duration.zero) {
            await _seeker(resumeAt);
          }
        });
        if (!_isCurrentPlayback(current)) return;
        _endStreamRecovery();
        _activePlaybackGeneration = current;
        _watchForStall();
        _preloadNextWhenIdle();
        // Pausing while the stream was gone still counts.
        if (_playingReader()) {
          final resumed = current;
          await startPlaybackWithoutWaitingForCompletion(
            play: _playbackStarter,
            onError: (error, trace) =>
                _handleDeferredPlaybackFailure(resumed, error, trace),
          );
        }
        return;
      } catch (retryError, retryTrace) {
        if (!_isCurrentPlayback(current)) return;
        lastError = retryError;
        lastTrace = retryTrace;
        if (retryError is LibraryOfflineException ||
            !_mayRecoverStream(retryError)) {
          break;
        }
      }
    }
    _pendingSeek = (trackId: track.id, position: _recoveryPosition ?? position);
    _reportPlaybackFailureForGeneration(
      current,
      lastError,
      lastTrace,
      wanted: _playingReader(),
    );
  }

  Track? _upcomingTrack() => _upcomingTracks(1).firstOrNull;

  /// The next [count] songs in playing order, fewer in a short queue.
  List<Track> _upcomingTracks(int count) {
    final mode = _ref.read(playerModeProvider);
    if (mode == PlayMode.single) return const [];
    final queue = _ref.read(playQueueProvider);
    final visited = {_ref.read(currentIndexProvider)};
    final upcoming = <Track>[];
    while (upcoming.length < count) {
      final next = resolveAdjacentQueueIndex(
        queueLength: queue.length,
        currentIndex: visited.last,
        mode: mode,
        shuffledIndices: _ref.read(shuffledIndicesProvider),
        delta: 1,
      );
      if (next == null || next >= queue.length || !visited.add(next)) break;
      upcoming.add(queue[next]);
    }
    return upcoming;
  }

  /// Has the server convert the next songs. Unlike storing them here, that
  /// needs no bandwidth, so it does not wait for the current song to buffer.
  void _prepareUpcomingTracks() {
    final generation = _activePlaybackGeneration;
    if (_disposed ||
        generation == null ||
        !_isCurrentPlayback(generation) ||
        _serverOffline()) {
      return;
    }
    final quality = _ref.read(streamingAudioQualityProvider).value;
    if (quality == null || quality == AudioQuality.original) return;
    final upcoming = _upcomingTracks(_preparedSongs)
        .where((track) => !track.isDownloaded && track.missingSince == null)
        .toList(growable: false);
    final key = [
      quality.name,
      for (final track in upcoming) '${track.id}:${track.audioVersion}',
    ].join('|');
    if (_preparedKey == key) return;
    _cancelPendingPreparation();
    _preparedKey = key;
    if (upcoming.isEmpty) return;
    _prepareTimer = Timer(
      _retryDelayMapper(_prepareDelay),
      () => unawaited(_requestPreparation(upcoming, quality)),
    );
  }

  Future<void> _requestPreparation(
    List<Track> upcoming,
    AudioQuality quality,
  ) async {
    final cache = _ref.read(songCacheProvider);
    try {
      final ids = <String>[
        for (final track in upcoming)
          if (await _localTrackPathResolver(track.id) == null &&
              await cache.find(track, quality: quality) == null)
            track.id,
      ];
      if (_disposed || ids.isEmpty) return;
      await _apiService.prepareTracks(ids, quality);
    } catch (error) {
      // The server converts each song when its turn comes, as it does when it
      // is too old to know this request.
      debugPrint('Preparing the next songs skipped: $error');
    }
  }

  void _cancelPendingPreparation() {
    if (_prepareTimer?.isActive ?? false) _preparedKey = null;
    _prepareTimer?.cancel();
    _prepareTimer = null;
  }

  bool _isBufferedForPreload(Track current) {
    if (_playsStoredFile) return true;
    final duration =
        _player.duration ?? Duration(seconds: current.durationSeconds);
    if (duration > Duration.zero &&
        _bufferedPosition >= duration - const Duration(seconds: 1)) {
      return true;
    }
    return !_preloadStarvedPlayback &&
        _bufferedPosition - _positionReader() >= _preloadBufferAhead;
  }

  /// Looks again at which song comes next, after the order has changed or the
  /// server came back.
  void refreshPreload() {
    if (_preloadToken == null) _preloadKey = null;
    _preparedKey = null;
    _preloadNextWhenIdle();
  }

  /// Stores the next song once the current one no longer needs the connection.
  void _preloadNextWhenIdle() {
    _prepareUpcomingTracks();
    final generation = _activePlaybackGeneration;
    if (_disposed ||
        kIsWeb ||
        generation == null ||
        !_isCurrentPlayback(generation) ||
        _serverOffline() ||
        !_ref.read(preloadNextSongProvider)) {
      return;
    }
    final current = _ref.read(currentTrackProvider);
    final next = _upcomingTrack();
    if (current == null ||
        next == null ||
        next.id == current.id ||
        next.isDownloaded ||
        next.missingSince != null) {
      return;
    }
    final key = '$generation:${next.id}:${next.audioVersion}';
    if (_preloadKey == key || !_isBufferedForPreload(current)) return;
    _cancelPreload();
    _preloadKey = key;
    final cancelToken = _preloadToken = CancelToken();
    unawaited(_preload(next, cancelToken));
  }

  Future<void> _preload(Track track, CancelToken cancelToken) async {
    const attempts = 2;
    final cache = _ref.read(songCacheProvider);
    try {
      final quality = await _ref.read<Future<AudioQuality>>(
        streamingAudioQualityProvider.future,
      );
      if (await _localTrackPathResolver(track.id) != null ||
          await cache.find(track, quality: quality) != null) {
        return;
      }
      for (var attempt = 1; !cancelToken.isCancelled && !_disposed; attempt++) {
        try {
          await cache.store(
            track,
            quality,
            extensionFor: (representation) => resolveAudioExtension(
              representation.contentType == null
                  ? track
                  : track.copyWith(format: representation.contentType),
            ),
            download: (path) => _apiService.downloadAudio(
              track,
              quality,
              path,
              // One huge file must not push out everything else.
              maxBytes: _ref.read(diskCacheProvider).limitBytes ~/ 2,
              cancelToken: cancelToken,
            ),
          );
          break;
        } on DioException catch (error) {
          final status = error.response?.statusCode;
          if (cancelToken.isCancelled ||
              attempt >= attempts ||
              (status != null && status < 500)) {
            rethrow;
          }
          await _cancellableDelay(const Duration(seconds: 10), cancelToken);
        }
      }
      if (_disposed || cancelToken.isCancelled) return;
      if (track.externalLyrics || (track.lyricsUrl?.isNotEmpty ?? false)) {
        await _ref.read(lyricsServiceProvider).fetchPayload(track.id);
      }
    } catch (error) {
      // The song is simply streamed when its turn comes.
      if (!cancelToken.isCancelled) debugPrint('Preload skipped: $error');
    } finally {
      if (identical(_preloadToken, cancelToken)) _preloadToken = null;
    }
  }

  void _cancelPreload() {
    final token = _preloadToken;
    _preloadToken = null;
    _preloadKey = null;
    if (token != null && !token.isCancelled) token.cancel('Preload superseded');
  }

  /// The song being heard ran dry while the next one was loading.
  void _yieldPreloadToPlayback() {
    if (_preloadToken == null) return;
    // Players also report buffering for a moment whenever a song starts.
    final current = _ref.read(currentTrackProvider);
    if (current != null && _isBufferedForPreload(current)) return;
    _preloadStarvedPlayback = true;
    _cancelPreload();
  }

  Future<bool> _recoverFromMidPlaybackAuthError(
    int generation,
    Object error,
    StackTrace stackTrace, {
    Duration? targetPosition,
    required bool resumePlayback,
  }) async {
    if (_disposed ||
        !_isCurrentPlayback(generation) ||
        !_canRecoverFromAuthError(generation)) {
      return false;
    }
    final track = _ref.read(currentTrackProvider);
    final previousRep = audioRepresentation.value;
    if (track == null ||
        (previousRep?.trackId == track.id && previousRep?.offline == true)) {
      _reportPlaybackFailureForGeneration(generation, error, stackTrace);
      return false;
    }

    _lastAuthRecoveredGeneration = generation;
    _lastAuthRecoveryAt = _clock();

    AuthTokenPair? freshTokens;
    var usedRefresher = false;
    try {
      final latestTokens = await _tokenReader();
      if (!_isCurrentPlayback(generation)) return false;
      if (latestTokens != null &&
          latestTokens.accessToken != _activeAccessToken) {
        freshTokens = latestTokens;
      } else {
        usedRefresher = true;
        freshTokens = await _tokenRefresher();
      }
    } catch (_) {
      freshTokens = null;
    }

    if (!_isCurrentPlayback(generation)) return false;
    if (freshTokens == null) {
      _reportPlaybackFailureForGeneration(generation, error, stackTrace);
      return false;
    }

    final resumePosition = targetPosition ?? _positionReader();
    final previousQuality =
        previousRep != null &&
            previousRep.trackId == track.id &&
            !previousRep.offline
        ? previousRep.quality
        : null;
    final newGeneration = _beginPlaybackRestart();
    _lastAuthRecoveredGeneration = newGeneration;
    _lastAuthRecoveryAt = _clock();
    try {
      await _enqueuePlayerMutation(newGeneration, () async {
        await _loadTrackSource(
          track,
          freshTokens,
          requestedQuality: previousQuality,
          tokensAlreadyRefreshed: usedRefresher,
        );
        if (_isCurrentPlayback(newGeneration) &&
            resumePosition > Duration.zero) {
          await _seeker(resumePosition);
        }
      });
      if (!_isCurrentPlayback(newGeneration)) return false;
      _activePlaybackGeneration = newGeneration;
      if (resumePlayback) {
        await startPlaybackWithoutWaitingForCompletion(
          play: _playbackStarter,
          onError: (playError, playTrace) => _handleDeferredPlaybackFailure(
            newGeneration,
            playError,
            playTrace,
          ),
        );
      }
      return true;
    } catch (reloadError, reloadTrace) {
      _reportPlaybackFailureForGeneration(
        newGeneration,
        reloadError,
        reloadTrace,
      );
      return false;
    }
  }

  Future<void> _recordHistory(int generation, String trackId) async {
    try {
      await _historyWriter(trackId);
      if (!_isCurrentPlayback(generation)) return;
      _ref.invalidate(historyProvider);
    } catch (error) {
      debugPrint('Failed to record history: $error');
    }
  }

  Future<void> _defaultSetRemoteAudioSource(
    String url,
    AuthTokenPair? tokens,
    MediaItem mediaItem,
  ) {
    return _player.setAudioSource(
      AudioSource.uri(
        Uri.parse(url),
        headers: tokens != null
            ? {'Authorization': 'Bearer ${tokens.accessToken}'}
            : null,
        tag: mediaItem,
      ),
    );
  }

  Future<void> _defaultSetLocalAudioSource(
    String localPath,
    MediaItem mediaItem,
  ) {
    return _player.setAudioSource(AudioSource.file(localPath, tag: mediaItem));
  }

  Future<void> _setRemoteAudioSource(
    String url,
    AuthTokenPair? tokens,
    MediaItem mediaItem, {
    required int generation,
  }) async {
    _inFlightPlayerLoadGeneration = generation;
    try {
      await _remoteSourceSetter(url, tokens, mediaItem);
    } finally {
      if (_inFlightPlayerLoadGeneration == generation) {
        _inFlightPlayerLoadGeneration = null;
      }
    }
  }

  Future<void> _setLocalAudioSource(
    String localPath,
    MediaItem mediaItem, {
    required int generation,
  }) async {
    _inFlightPlayerLoadGeneration = generation;
    try {
      await _localSourceSetter(localPath, mediaItem);
    } finally {
      if (_inFlightPlayerLoadGeneration == generation) {
        _inFlightPlayerLoadGeneration = null;
      }
    }
  }

  Future<bool> _delayForGeneration(
    Duration duration,
    int generation,
    CancelToken cancelToken,
  ) async {
    if (!_isCurrentPlayback(generation) || cancelToken.isCancelled) {
      return false;
    }
    await _cancellableDelay(duration, cancelToken);
    return _isCurrentPlayback(generation) && !cancelToken.isCancelled;
  }

  Future<void> _cancellableDelay(
    Duration duration,
    CancelToken cancelToken,
  ) async {
    final mapped = _retryDelayMapper(duration);
    if (mapped <= Duration.zero) {
      await Future<void>.delayed(Duration.zero);
      return;
    }
    final completer = Completer<void>();
    final timer = Timer(mapped, () {
      if (!completer.isCompleted) completer.complete();
    });
    unawaited(
      cancelToken.whenCancel.then<void>((_) {
        timer.cancel();
        if (!completer.isCompleted) completer.complete();
      }),
    );
    await completer.future;
  }

  Future<({AudioQuality quality, String? contentType})?>
  _probeAudioRepresentation(
    Track track,
    AudioQuality requested,
    int generation,
  ) async {
    const maxProbeRetries = 2;
    final cancelToken = CancelToken();
    _cancelActiveProbe('Replaced by new probe');
    _activeProbeCancelToken = cancelToken;
    try {
      for (var attempt = 0; ; attempt++) {
        if (!_isCurrentPlayback(generation) || cancelToken.isCancelled) {
          return null;
        }
        try {
          return await _apiService.getAudioRepresentation(
            track.id,
            requested,
            cancelToken: cancelToken,
          );
        } on DioException catch (error) {
          if (error.type == DioExceptionType.cancel ||
              cancelToken.isCancelled ||
              !_isCurrentPlayback(generation)) {
            return null;
          }
          if (error.response?.statusCode == 503 &&
              !isLibraryOfflineError(error) &&
              attempt < maxProbeRetries) {
            final stillCurrent = await _delayForGeneration(
              _parseRetryAfter(error),
              generation,
              cancelToken,
            );
            if (!stillCurrent) return null;
            continue;
          }
          rethrow;
        }
      }
    } finally {
      if (identical(_activeProbeCancelToken, cancelToken)) {
        _activeProbeCancelToken = null;
      }
    }
  }

  Future<void> _loadTrackSource(
    Track track,
    AuthTokenPair? tokens, {
    AudioQuality? requestedQuality,
    ({AudioQuality quality, String? contentType})? preResolvedRepresentation,
    bool tokensAlreadyRefreshed = false,
  }) async {
    final generation = _playbackGeneration;
    _preloadStarvedPlayback = false;
    _bufferedPosition = Duration.zero;
    _showsStoredFile = false;
    _updateShownBuffer();
    void report(AudioQuality quality, {bool offline = false}) {
      if (!_disposed && _isCurrentPlayback(generation)) {
        audioRepresentation.value = (
          trackId: track.id,
          quality: quality,
          offline: offline,
        );
      }
    }

    final mediaItem = MediaItem(
      id: track.id,
      title: track.title,
      artist: track.artist?.name,
      album: track.album?.title,
      artUri: resolveCoverUri(track.coverUrl),
      duration: track.durationSeconds > 0
          ? Duration(seconds: track.durationSeconds)
          : null,
    );

    void setStoredFile({required bool stored, CachedSong? cached}) {
      if (!_isCurrentPlayback(generation)) return;
      _playsStoredFile = stored;
      _playingCachedSong = cached;
      _showsStoredFile = stored;
      _updateShownBuffer();
    }

    final allowLocal = requestedQuality == null;
    final localPath = allowLocal
        ? (track.isDownloaded &&
                  track.localPath != null &&
                  await File(track.localPath!).exists()
              ? track.localPath
              : await _localTrackPathResolver(track.id))
        : null;
    final hasLocal = localPath != null && await File(localPath).exists();
    Future<void> loadLocal() async {
      await _setLocalAudioSource(localPath!, mediaItem, generation: generation);
      _activeAccessToken = null;
      setStoredFile(stored: true);
      report(await readDownloadedAudioQuality(track.id), offline: true);
    }

    final localVersion = hasLocal
        ? await readDownloadedAudioVersion(track.id)
        : null;
    if (allowLocal &&
        hasLocal &&
        (track.isDownloaded ||
            track.missingSince != null ||
            !isDownloadedAudioOutdated(localVersion, track.audioVersion))) {
      await loadLocal();
      return;
    }
    if (track.missingSince != null) {
      throw const MissingTrackSourceException();
    }

    // 2. Remote streaming: resolve quality representation without silently
    // falling back to lossless original on error.
    final AudioQuality requested =
        requestedQuality ??
        await _ref.read<Future<AudioQuality>>(
          streamingAudioQualityProvider.future,
        );
    if (!_isCurrentPlayback(generation)) return;

    final cache = _ref.read(songCacheProvider);
    // Returns true when nothing is left to load.
    Future<bool> loadCached(CachedSong? song) async {
      if (!_isCurrentPlayback(generation)) return true;
      if (song == null) return false;
      _ref.read(diskCacheProvider).pin({song.path});
      try {
        await _setLocalAudioSource(
          song.path,
          mediaItem,
          generation: generation,
        );
      } catch (error) {
        if (!_isCurrentPlayback(generation)) return true;
        debugPrint('Discarding an unplayable cached song: $error');
        await cache.remove(song);
        return false;
      }
      _activeAccessToken = null;
      setStoredFile(stored: true, cached: song);
      report(song.quality);
      return true;
    }

    // Whatever is stored beats silence, unless a certain quality was asked for.
    Future<bool> loadAnyStored() async {
      if (preResolvedRepresentation != null) return false;
      if (allowLocal && hasLocal && _isCurrentPlayback(generation)) {
        await loadLocal();
        return true;
      }
      return loadCached(await cache.find(track, allowOutdated: true));
    }

    if (await loadCached(await cache.find(track, quality: requested))) return;
    if (_serverOffline() && await loadAnyStored()) return;

    var actual = AudioQuality.original;
    String? expectedType;
    if (preResolvedRepresentation != null) {
      actual = preResolvedRepresentation.quality;
      expectedType = preResolvedRepresentation.contentType;
    } else if (requested != AudioQuality.original) {
      try {
        final representation = await _probeAudioRepresentation(
          track,
          requested,
          generation,
        );
        if (representation == null || !_isCurrentPlayback(generation)) return;
        actual = representation.quality;
        expectedType = representation.contentType;
      } catch (_) {
        if (await loadAnyStored()) return;
        rethrow;
      }
    }
    if (!_isCurrentPlayback(generation)) return;

    final url = _apiService.getStreamUrl(
      track.id,
      quality: actual,
      expectedContentType: expectedType,
    );
    var activeTokens = requested != AudioQuality.original
        ? (await _tokenReader() ?? tokens)
        : tokens;
    var alreadyRefreshed = tokensAlreadyRefreshed;
    var replayedNewerToken = false;

    if (activeTokens == null && !alreadyRefreshed) {
      activeTokens = await _tokenRefresher();
      alreadyRefreshed = true;
    }
    if (!_isCurrentPlayback(generation)) return;

    const maxTranscodeRetries = 2;
    var transcodeAttempt = 0;
    final retryCancelToken = CancelToken();
    _cancelActiveProbe('Replaced by stream retry token');
    _activeProbeCancelToken = retryCancelToken;
    try {
      while (true) {
        if (!_isCurrentPlayback(generation)) return;
        try {
          await _setRemoteAudioSource(
            url,
            activeTokens,
            mediaItem,
            generation: generation,
          );
          if (!_isCurrentPlayback(generation)) return;
          _activeAccessToken = activeTokens?.accessToken;
          _ref.read(diskCacheProvider).pin(const {});
          setStoredFile(stored: false);
          report(actual);
          return;
        } catch (error) {
          if (!_isCurrentPlayback(generation)) return;

          if (isAudioAuthError(error)) {
            if (!replayedNewerToken) {
              final latestTokens = await _tokenReader();
              if (!_isCurrentPlayback(generation)) return;
              if (latestTokens != null &&
                  latestTokens.accessToken != activeTokens?.accessToken) {
                replayedNewerToken = true;
                activeTokens = latestTokens;
                continue;
              }
            }
            if (!alreadyRefreshed) {
              alreadyRefreshed = true;
              final refreshed = await _tokenRefresher();
              if (!_isCurrentPlayback(generation)) return;
              if (refreshed != null) {
                activeTokens = refreshed;
                continue;
              }
            }
          }

          if (actual != AudioQuality.original &&
              isTransientTranscodeError(error) &&
              transcodeAttempt < maxTranscodeRetries) {
            final delay = Duration(seconds: transcodeAttempt == 0 ? 3 : 5);
            transcodeAttempt++;
            final stillCurrent = await _delayForGeneration(
              delay,
              generation,
              retryCancelToken,
            );
            if (!stillCurrent) return;
            continue;
          }

          if (await loadAnyStored()) return;
          if (await _isCausedByOfflineLibrary(track.id, error)) {
            throw const LibraryOfflineException();
          }
          rethrow;
        }
      }
    } finally {
      if (identical(_activeProbeCancelToken, retryCancelToken)) {
        _activeProbeCancelToken = null;
      }
    }
  }

  /// Retries while the server reports that a transcode is still running.
  Future<T> _retryWhileTranscoding<T>(
    CancelToken cancelToken,
    Future<T> Function() request,
  ) async {
    const maxRetries = 2;
    for (var attempt = 0; ; attempt++) {
      try {
        return await request();
      } on DioException catch (error) {
        // A relay in front of the server may give up before the transcode does.
        final gatewayTimeout = error.response?.statusCode == 504;
        if (cancelToken.isCancelled ||
            attempt >= maxRetries ||
            !(gatewayTimeout || isTransientTranscodeError(error))) {
          rethrow;
        }
        await _cancellableDelay(_parseRetryAfter(error), cancelToken);
        if (cancelToken.isCancelled) rethrow;
      }
    }
  }

  void _cancelQualitySwitch() {
    final token = _qualitySwitchToken;
    if (token == null) return;
    _qualitySwitchToken = null;
    token.cancel('Superseded quality switch');
    if (!_disposed) _ref.read(pendingAudioQualityProvider.notifier).set(null);
  }

  /// Moves the current track to [quality]. What is playing carries on until the
  /// server has the new representation ready, and stays if that fails.
  ///
  /// Returns false only when the switch failed, not when it was superseded.
  Future<bool> switchAudioQuality(AudioQuality quality) async {
    _cancelQualitySwitch();
    final track = _ref.read(currentTrackProvider);
    if (track == null) return true;
    ({String trackId, AudioQuality quality, bool offline})? playing() {
      final value = audioRepresentation.value;
      return value?.trackId == track.id ? value : null;
    }

    final before = playing();
    if (before != null && (before.offline || before.quality == quality)) {
      return true;
    }

    final cancelToken = CancelToken();
    _qualitySwitchToken = cancelToken;
    var resolved = (
      quality: AudioQuality.original,
      contentType: null as String?,
    );
    final AuthTokenPair? tokens;
    try {
      if (quality != AudioQuality.original) {
        _ref.read(pendingAudioQualityProvider.notifier).set(quality);
        resolved = await _retryWhileTranscoding(
          cancelToken,
          () => _apiService.getAudioRepresentation(
            track.id,
            quality,
            cancelToken: cancelToken,
          ),
        );
        if (cancelToken.isCancelled) return true;
        // The server may resolve to what is already playing, for example the
        // original of a 128 kbps MP3 when asked for high.
        if (resolved.quality == playing()?.quality) return true;
        if (resolved.quality != AudioQuality.original) {
          await _retryWhileTranscoding(
            cancelToken,
            () => _apiService.prepareAudioRepresentation(
              track.id,
              resolved.quality,
              cancelToken: cancelToken,
            ),
          );
        }
      }
      tokens = await _tokenReader();
      if (cancelToken.isCancelled) return true;
    } catch (error) {
      if (cancelToken.isCancelled) return true;
      debugPrint('Failed to prepare audio quality: $error');
      return false;
    } finally {
      if (identical(_qualitySwitchToken, cancelToken)) {
        _qualitySwitchToken = null;
        if (!_disposed) {
          _ref.read(pendingAudioQualityProvider.notifier).set(null);
        }
      }
    }

    final previous = playing();
    if (previous != null && previous.offline) return true;
    _endStreamRecovery();
    final generation = _beginPlaybackRestart();
    try {
      // Capture live playing & position right before swapping audio source.
      final resume = _playingReader();
      final position = _positionReader();

      await _enqueuePlayerMutation(generation, () async {
        try {
          await _loadTrackSource(
            track,
            tokens,
            requestedQuality: quality,
            preResolvedRepresentation: resolved,
          );
        } catch (_) {
          if (!_isCurrentPlayback(generation)) return;
          if (previous == null || previous.quality == resolved.quality) {
            rethrow;
          }
          await _loadTrackSource(
            track,
            tokens,
            requestedQuality: previous.quality,
          );
        }
        if (_isCurrentPlayback(generation)) await _seeker(position);
      });
      if (!_isCurrentPlayback(generation)) return true;
      _activePlaybackGeneration = generation;
      _watchForStall();
      _preloadNextWhenIdle();
      if (resume) {
        await startPlaybackWithoutWaitingForCompletion(
          play: _playbackStarter,
          onError: (error, trace) =>
              _handleDeferredPlaybackFailure(generation, error, trace),
        );
      }
      return playing()?.quality == resolved.quality;
    } catch (error, trace) {
      _reportPlaybackFailureForGeneration(generation, error, trace);
      // Already surfaced as a playback failure.
      return true;
    }
  }

  Future<bool> _isTrackPlayable(Track track) async {
    if (track.missingSince == null || track.isDownloaded) return true;
    return await _localTrackPathResolver(track.id) != null;
  }

  /// The tracks of [queue] that play without a connection.
  Future<Set<String>> _storedTrackIds(List<Track> queue) async => {
    for (final track in queue)
      if (track.isDownloaded) track.id,
    if (_usesDefaultLocalPathResolver)
      ...await resolveDownloadedTrackIds(queue.map((track) => track.id))
    else
      for (final track in queue)
        if (await _localTrackPathResolver(track.id) != null) track.id,
    ...await _ref.read(songCacheProvider).storedTrackIds(),
  };

  Future<int?> _findNextPlayableQueueIndex({
    required List<Track> queue,
    required int fromIndex,
    required PlayMode mode,
    required List<int> shuffledIndices,
    required int delta,
    Set<String>? onlyTrackIds,
  }) async {
    if (queue.isEmpty) return null;
    var cursor = fromIndex;
    for (var step = 0; step < queue.length; step++) {
      final candidate = resolveAdjacentQueueIndex(
        queueLength: queue.length,
        currentIndex: cursor,
        mode: mode,
        shuffledIndices: shuffledIndices,
        delta: delta,
      );
      if (candidate == null) return null;
      if (candidate == fromIndex && step > 0) return null;
      if (onlyTrackIds == null
          ? await _isTrackPlayable(queue[candidate])
          : onlyTrackIds.contains(queue[candidate].id)) {
        return candidate;
      }
      cursor = candidate;
    }
    return null;
  }

  Future<void> playTrack(Track track) =>
      _playTrackInternal(track, allowMissingAutoSkip: true);

  bool _isMissingSourceError(Object error) =>
      error is MissingTrackSourceException ||
      _extractPlaybackHttpStatus(error) == 404;

  Future<void> _playTrackInternal(
    Track track, {
    required bool allowMissingAutoSkip,
    int completionAutoSkipRemaining = 0,
  }) async {
    final generation = _beginPlayback(track);
    Duration? pendingSeek;

    try {
      if (allowMissingAutoSkip &&
          track.missingSince != null &&
          !track.isDownloaded) {
        final localPath = await _localTrackPathResolver(track.id);
        if (!_isCurrentPlayback(generation)) return;
        if (localPath == null) {
          final queue = _ref.read(playQueueProvider);
          final currentIndex = _ref.read(currentIndexProvider);
          if (queue.length > 1 &&
              currentIndex >= 0 &&
              currentIndex < queue.length &&
              queue[currentIndex].id == track.id) {
            final nextPlayable = await _findNextPlayableQueueIndex(
              queue: queue,
              fromIndex: currentIndex,
              mode: _ref.read(playerModeProvider),
              shuffledIndices: _ref.read(shuffledIndicesProvider),
              delta: 1,
            );
            if (!_isCurrentPlayback(generation)) return;
            if (nextPlayable != null && nextPlayable != currentIndex) {
              _ref.read(currentIndexProvider.notifier).setIndex(nextPlayable);
              unawaited(_persistQueueAndIndex());
              await _playTrackInternal(
                queue[nextPlayable],
                allowMissingAutoSkip: false,
                completionAutoSkipRemaining: completionAutoSkipRemaining,
              );
              return;
            }
          }
        }
      }

      final tokens = await _tokenReader();
      if (!_isCurrentPlayback(generation)) return;

      final pending = _pendingSeek;
      _pendingSeek = null;
      // A position left over from another song must not carry over.
      final startAt = pending?.trackId == track.id ? pending!.position : null;
      pendingSeek = startAt;
      await _enqueuePlayerMutation(generation, () async {
        await _sourceLoader(track, tokens);
        if (_isCurrentPlayback(generation)) {
          _loadedTrackId = track.id;
          if (startAt != null && startAt > Duration.zero) {
            await _seeker(startAt);
          }
        }
      });
      if (!_isCurrentPlayback(generation)) return;
      pendingSeek = null;

      _activePlaybackGeneration = generation;
      await startPlaybackWithoutWaitingForCompletion(
        play: _playbackStarter,
        onError: (error, stackTrace) =>
            _handleDeferredPlaybackFailure(generation, error, stackTrace),
      );
      if (!_isCurrentPlayback(generation) ||
          _activePlaybackGeneration != generation) {
        return;
      }

      // Recording history must never block or fail playback.
      unawaited(_recordHistory(generation, track.id));
      _watchForStall();
      _preloadNextWhenIdle();
    } catch (error, stackTrace) {
      if (completionAutoSkipRemaining > 0 && _isCurrentPlayback(generation)) {
        final queue = _ref.read(playQueueProvider);
        final currentIndex = _ref.read(currentIndexProvider);
        if (queue.length > 1 &&
            currentIndex >= 0 &&
            currentIndex < queue.length &&
            queue[currentIndex].id == track.id) {
          // Without a connection only stored songs can keep the music going.
          final Set<String>? stored = _isMissingSourceError(error)
              ? null
              : await _storedTrackIds(queue);
          final nextIndex = await _findNextPlayableQueueIndex(
            queue: queue,
            fromIndex: currentIndex,
            mode: _ref.read(playerModeProvider),
            shuffledIndices: _ref.read(shuffledIndicesProvider),
            delta: 1,
            onlyTrackIds: stored,
          );
          if (_isCurrentPlayback(generation) &&
              nextIndex != null &&
              nextIndex != currentIndex) {
            _ref.read(currentIndexProvider.notifier).setIndex(nextIndex);
            unawaited(_persistQueueAndIndex());
            await _playTrackInternal(
              queue[nextIndex],
              allowMissingAutoSkip: false,
              completionAutoSkipRemaining: completionAutoSkipRemaining - 1,
            );
            return;
          }
        }
      }
      // The next try starts at the same position, unless it was changed since.
      if (pendingSeek != null && _isCurrentPlayback(generation)) {
        _pendingSeek ??= (trackId: track.id, position: pendingSeek);
      }
      _reportPlaybackFailureForGeneration(generation, error, stackTrace);
    }
  }

  /// Play all tracks in a list starting from [startIndex].
  Future<void> playAll(List<Track> tracks, {int startIndex = 0}) async {
    await _replaceQueueAndPlay(
      tracks,
      startIndex: startIndex,
      playlistId: null,
    );
  }

  /// Replace the queue with a playlist and remember its source.
  Future<void> playPlaylist(
    String playlistId,
    List<Track> tracks, {
    int startIndex = 0,
  }) async {
    if (tracks.isEmpty) return;
    await _replaceQueueAndPlay(
      tracks,
      startIndex: startIndex,
      playlistId: playlistId,
    );
  }

  Future<void> _replaceQueueAndPlay(
    List<Track> tracks, {
    int startIndex = 0,
    required String? playlistId,
  }) async {
    if (tracks.isEmpty) return;
    final selectionVersion = ++_queueSelectionVersion;
    final playbackGeneration = _playbackGeneration;
    var index = startIndex.clamp(0, tracks.length - 1);
    if (tracks.any(
      (track) => track.missingSince != null && !track.isDownloaded,
    )) {
      final List<bool> playable;
      if (_usesDefaultLocalPathResolver) {
        final missingIds = tracks
            .where((t) => t.missingSince != null && !t.isDownloaded)
            .map((t) => t.id);
        final downloadedIds = await resolveDownloadedTrackIds(missingIds);
        playable = tracks
            .map(
              (track) =>
                  track.missingSince == null ||
                  track.isDownloaded ||
                  downloadedIds.contains(track.id),
            )
            .toList(growable: false);
      } else {
        playable = await Future.wait(
          tracks.map(
            (track) async =>
                track.missingSince == null ||
                track.isDownloaded ||
                await _localTrackPathResolver(track.id) != null,
          ),
        );
      }
      if (_disposed ||
          selectionVersion != _queueSelectionVersion ||
          playbackGeneration != _playbackGeneration) {
        return;
      }
      if (!playable.contains(true)) {
        _ref
            .read(playbackFailureProvider.notifier)
            .report(const MissingTrackSourceException());
        return;
      }
      var next = playable.indexOf(true, index);
      if (next < 0) next = playable.indexOf(true);
      index = playable.take(next).where((item) => item).length;
      tracks = [
        for (var position = 0; position < tracks.length; position++)
          if (playable[position]) tracks[position],
      ];
    }
    _ref.read(currentPlaylistIdProvider.notifier).setPlaylistId(playlistId);
    _ref.read(playQueueProvider.notifier).setQueue(tracks);
    _ref.read(currentIndexProvider.notifier).setIndex(index);

    // Regenerate shuffle indices for the new queue
    final mode = _ref.read(playerModeProvider);
    if (mode == PlayMode.shuffle) {
      _ref.read(shuffledIndicesProvider.notifier).reshuffle(tracks.length);
    }

    unawaited(_persistQueueAndIndex());
    await playTrack(tracks[index]);
  }

  /// Inserts [track] immediately after the current track in the queue.
  Future<void> playNextInQueue(Track track) async {
    final queue = _ref.read(playQueueProvider);
    if (queue.isEmpty) {
      await playAll([track]);
      return;
    }

    final currentIndex = _ref.read(currentIndexProvider);
    final insertIndex = (currentIndex + 1).clamp(0, queue.length);
    _queueSelectionVersion++;
    _ref.read(currentPlaylistIdProvider.notifier).setPlaylistId(null);
    _ref.read(playQueueProvider.notifier).insertAt(insertIndex, track);
    if (_ref.read(playerModeProvider) == PlayMode.shuffle) {
      _ref
          .read(shuffledIndicesProvider.notifier)
          .insertIndex(insertIndex, afterIndex: currentIndex);
    }
    unawaited(_persistQueueAndIndex());
  }

  /// Appends [track] to the end of the current play queue.
  Future<void> enqueueTrack(Track track) async {
    final queue = _ref.read(playQueueProvider);
    if (queue.isEmpty) {
      await playAll([track]);
      return;
    }

    final insertIndex = queue.length;
    _queueSelectionVersion++;
    _ref.read(currentPlaylistIdProvider.notifier).setPlaylistId(null);
    _ref.read(playQueueProvider.notifier).addToQueue(track);
    if (_ref.read(playerModeProvider) == PlayMode.shuffle) {
      _ref.read(shuffledIndicesProvider.notifier).insertIndex(insertIndex);
    }
    unawaited(_persistQueueAndIndex());
  }

  /// Select an item already in the queue without changing its playlist source.
  Future<void> playQueueItemAt(int index) async {
    final queue = _ref.read(playQueueProvider);
    if (index < 0 || index >= queue.length) return;

    _ref.read(currentIndexProvider.notifier).setIndex(index);
    unawaited(_persistQueueAndIndex());
    await playTrack(queue[index]);
  }

  Future<void> play() async {
    final currentTrack = _ref.read(currentTrackProvider);
    if (currentTrack != null &&
        (_needsInitialLoadForRestoredTrack ||
            (_activePlaybackGeneration == null &&
                _loadedTrackId != currentTrack.id))) {
      await playTrack(currentTrack);
      return;
    }
    final generation = _playbackGeneration;
    _pausedGeneration = null;
    await startPlaybackWithoutWaitingForCompletion(
      play: _playbackStarter,
      onError: (error, stackTrace) =>
          _handleDeferredPlaybackFailure(generation, error, stackTrace),
    );
  }

  Future<void> pause() async {
    _pausedGeneration = _playbackGeneration;
    if (_waitsForServer) {
      _interruptedGeneration = null;
      _reconnecting.value = false;
      _ref.read(playbackFailureProvider.notifier).clear();
    }
    await _playbackPauser();
  }

  Future<void> stop() async {
    final generation = _invalidatePlayback();
    _pausedGeneration = generation;
    _loadedTrackId = null;
    await _enqueuePlayerMutation(generation, _stopper);
  }

  Future<void> seek(Duration position) async {
    final currentTrack = _ref.read(currentTrackProvider);
    if (_needsInitialLoadForRestoredTrack && currentTrack != null) {
      _pendingSeek = (trackId: currentTrack.id, position: position);
      return;
    }
    if (_recoveryPosition != null) {
      _recoveryPosition = position;
      return;
    }
    if (_waitsForServer && currentTrack != null) {
      _pendingSeek = (trackId: currentTrack.id, position: position);
      return;
    }
    final generation = _playbackGeneration;
    try {
      await _seeker(position);
    } catch (error, stackTrace) {
      if (_isCurrentPlayback(generation) &&
          isAudioAuthError(error) &&
          await _recoverFromMidPlaybackAuthError(
            generation,
            error,
            stackTrace,
            targetPosition: position,
            resumePlayback: _playingReader(),
          )) {
        return;
      }
      rethrow;
    }
  }

  Future<void> setVolume(double volume) async {
    await _player.setVolume(volume);
    unawaited(_persistVolume(volume));
  }

  Future<void> applyPlayMode(PlayMode mode) async {
    await _player.setShuffleModeEnabled(false);
    await _player.setLoopMode(
      mode == PlayMode.single ? LoopMode.one : LoopMode.off,
    );
    unawaited(_persistPlayMode(mode));
    // The caller shuffles only after this returns.
    Timer.run(refreshPreload);
  }

  Future<void> _navigateQueue({
    required int delta,
    bool fromCompletion = false,
  }) async {
    final mode = _ref.read(playerModeProvider);
    final queue = _ref.read(playQueueProvider);
    final currentIndex = _ref.read(currentIndexProvider);

    if (queue.isEmpty) return;

    final selectionVersion = ++_queueSelectionVersion;
    final playbackGeneration = _playbackGeneration;
    final hasMissing = queue.any(
      (track) => track.missingSince != null && !track.isDownloaded,
    );
    final targetIndex = hasMissing
        ? await _findNextPlayableQueueIndex(
            queue: queue,
            fromIndex: currentIndex,
            mode: mode,
            shuffledIndices: _ref.read(shuffledIndicesProvider),
            delta: delta,
          )
        : resolveAdjacentQueueIndex(
            queueLength: queue.length,
            currentIndex: currentIndex,
            mode: mode,
            shuffledIndices: _ref.read(shuffledIndicesProvider),
            delta: delta,
          );
    if (_disposed ||
        selectionVersion != _queueSelectionVersion ||
        playbackGeneration != _playbackGeneration) {
      return;
    }
    if (targetIndex == null) {
      if (hasMissing) {
        _ref
            .read(playbackFailureProvider.notifier)
            .report(const MissingTrackSourceException());
      }
      return;
    }
    final currentQueue = _ref.read(playQueueProvider);
    if (targetIndex < 0 ||
        targetIndex >= currentQueue.length ||
        currentQueue[targetIndex].id != queue[targetIndex].id) {
      return;
    }

    _ref.read(currentIndexProvider.notifier).setIndex(targetIndex);
    unawaited(_persistQueueAndIndex());
    await _playTrackInternal(
      currentQueue[targetIndex],
      allowMissingAutoSkip: false,
      completionAutoSkipRemaining: fromCompletion
          ? (currentQueue.length - 1).clamp(0, 10)
          : 0,
    );
  }

  Future<void> playNext() => _navigateQueue(delta: 1);

  Future<void> playPrevious() => _navigateQueue(delta: -1);

  Future<void> removeQueueItemAt(int index) async {
    final queue = _ref.read(playQueueProvider);
    final currentIndex = _ref.read(currentIndexProvider);

    if (index < 0 || index >= queue.length) return;

    // The song that follows, in the order that is being played.
    final following = _ref.read(playerModeProvider) == PlayMode.shuffle
        ? resolveAdjacentQueueIndex(
            queueLength: queue.length,
            currentIndex: index,
            mode: PlayMode.shuffle,
            shuffledIndices: _ref.read(shuffledIndicesProvider),
            delta: 1,
          )
        : null;

    _queueSelectionVersion++;
    _ref.read(currentPlaylistIdProvider.notifier).setPlaylistId(null);

    _ref.read(playQueueProvider.notifier).removeFromQueue(index);

    // Keep shuffle indices consistent after removal
    if (_ref.read(playerModeProvider) == PlayMode.shuffle) {
      _ref.read(shuffledIndicesProvider.notifier).removeIndex(index);
    }

    if (index < currentIndex) {
      // Removing item before current, so current shifts down
      _ref.read(currentIndexProvider.notifier).setIndex(currentIndex - 1);
      unawaited(_persistQueueAndIndex());
    } else if (index == currentIndex) {
      final newQueueLength = queue.length - 1;

      if (newQueueLength == 0) {
        final generation = _invalidatePlayback();
        _loadedTrackId = null;
        await _enqueuePlayerMutation(generation, _stopper);
        if (!_isCurrentPlayback(generation)) return;
        _needsInitialLoadForRestoredTrack = false;
        _ref.read(currentTrackProvider.notifier).setTrack(null);
        _ref.read(currentIndexProvider.notifier).setIndex(0);
        unawaited(_persistQueueAndIndex());
      } else {
        int newIndex = index;
        if (following != null && following != index) {
          newIndex = following > index ? following - 1 : following;
        }
        if (newIndex >= newQueueLength) {
          newIndex = 0;
        }

        _ref.read(currentIndexProvider.notifier).setIndex(newIndex);
        unawaited(_persistQueueAndIndex());
        final newTrack = _ref.read(playQueueProvider)[newIndex];
        if (_wantsToPlay) {
          await playTrack(newTrack);
        } else {
          await _selectWithoutPlaying(newTrack);
        }
      }
    } else {
      unawaited(_persistQueueAndIndex());
    }
  }

  Future<void> clearQueue() async {
    _queueSelectionVersion++;
    final generation = _invalidatePlayback();
    _loadedTrackId = null;
    _pendingSeek = null;
    await _enqueuePlayerMutation(generation, _stopper);
    if (!_isCurrentPlayback(generation)) return;
    _needsInitialLoadForRestoredTrack = false;
    _activeAccessToken = null;
    if (!_disposed) {
      audioRepresentation.value = null;
    }
    _ref.read(currentPlaylistIdProvider.notifier).setPlaylistId(null);
    _ref.read(playQueueProvider.notifier).clearQueue();
    _ref.read(shuffledIndicesProvider.notifier).reshuffle(0);
    _ref.read(currentTrackProvider.notifier).setTrack(null);
    _ref.read(currentIndexProvider.notifier).setIndex(0);
    _ref.read(playbackFailureProvider.notifier).clear();
    await _clearPersistedQueueAndIndex();
  }

  void _handlePlaybackCompletion() {
    final generation = _activePlaybackGeneration;
    if (generation == null || !_isCurrentPlayback(generation)) return;

    _activePlaybackGeneration = null;
    if (_ref.read(playerModeProvider) == PlayMode.single) {
      unawaited(_restartCurrentTrack());
    } else {
      unawaited(_navigateQueue(delta: 1, fromCompletion: true));
    }
  }

  Future<void> _restartCurrentTrack() async {
    final generation = _beginPlaybackRestart();

    try {
      await _enqueuePlayerMutation(generation, () => _seeker(Duration.zero));
      if (!_isCurrentPlayback(generation)) return;

      _activePlaybackGeneration = generation;
      await startPlaybackWithoutWaitingForCompletion(
        play: _playbackStarter,
        onError: (error, stackTrace) =>
            _handleDeferredPlaybackFailure(generation, error, stackTrace),
      );
    } catch (error, stackTrace) {
      _reportPlaybackFailureForGeneration(generation, error, stackTrace);
    }
  }

  Future<void> _disposePlayerWhenReady(int generation) async {
    try {
      await _enqueuePlayerMutation(
        generation,
        _playerDisposer,
        requireCurrentGeneration: false,
      );
    } catch (error, stackTrace) {
      debugPrint('Failed to dispose audio player: $error\n$stackTrace');
    }
  }

  Future<void> _cancelPlayerSubscriptions() async {
    try {
      await Future.wait([
        _playerStateSubscription.cancel(),
        _playerErrorSubscription.cancel(),
      ]);
    } catch (error, stackTrace) {
      debugPrint('Failed to cancel player subscriptions: $error\n$stackTrace');
      _errorObserver?.call(error, stackTrace);
    }
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    audioRepresentation.dispose();
    final generation = _invalidatePlayback();
    _reconnecting.dispose();
    _shownBuffer.dispose();
    unawaited(_bufferedPositionSubscription?.cancel());
    unawaited(_becomingNoisySubscription?.cancel());
    unawaited(_interruptionSubscription?.cancel());
    unawaited(_cancelPlayerSubscriptions());
    unawaited(_disposePlayerWhenReady(generation));
  }
}

/// Audio player service provider - keepAlive to prevent disposal during async operations
@Riverpod(keepAlive: true)
AudioPlayerService audioPlayerService(Ref ref) {
  final service = AudioPlayerService(ref, restorePersistedState: true);
  ref.onDispose(() => service.dispose());
  return service;
}

/// Is playing provider
@riverpod
Stream<bool> isPlaying(Ref ref) {
  final service = ref.watch(audioPlayerServiceProvider);
  return service.playingStream;
}

/// Is buffering/loading provider
@riverpod
Stream<bool> isBuffering(Ref ref) {
  final service = ref.watch(audioPlayerServiceProvider);
  try {
    return service.bufferingStream;
  } on UnimplementedError {
    return const Stream<bool>.empty();
  }
}

/// Position stream provider
@riverpod
Stream<Duration?> playerPosition(Ref ref) {
  final service = ref.watch(audioPlayerServiceProvider);
  return service.positionStream;
}

/// Buffered position stream provider
@riverpod
Stream<Duration> playerBufferedPosition(Ref ref) {
  final service = ref.watch(audioPlayerServiceProvider);
  return service.bufferedPositionStream;
}

/// Duration stream provider
@riverpod
Stream<Duration?> playerDuration(Ref ref) {
  final service = ref.watch(audioPlayerServiceProvider);
  return service.durationStream;
}

/// Volume stream provider
@riverpod
Stream<double> playerVolume(Ref ref) {
  final service = ref.watch(audioPlayerServiceProvider);
  return service.volumeStream;
}

enum PlayMode { sequence, shuffle, single }

@Riverpod(keepAlive: true)
class PlayerMode extends _$PlayerMode {
  @override
  PlayMode build() => PlayMode.sequence;

  void restoreMode(PlayMode mode) {
    state = mode;
  }

  Future<void> setMode(PlayMode mode) async {
    state = mode;
    final service = ref.read(audioPlayerServiceProvider);

    await service.applyPlayMode(mode);

    switch (mode) {
      case PlayMode.sequence:
        break;
      case PlayMode.shuffle:
        final queue = ref.read(playQueueProvider);
        ref.read(shuffledIndicesProvider.notifier).reshuffle(queue.length);
        break;
      case PlayMode.single:
        break;
    }
  }

  Future<void> nextMode() async {
    final next = switch (state) {
      PlayMode.sequence => PlayMode.shuffle,
      PlayMode.shuffle => PlayMode.single,
      PlayMode.single => PlayMode.sequence,
    };
    await setMode(next);
  }
}

@riverpod
class IsFavorite extends _$IsFavorite {
  @override
  Future<bool> build(String? trackId) async {
    if (trackId == null) return false;
    final favorites = await ref.watch(favoritesProvider.future);
    return favorites.any((t) => t.id == trackId);
  }

  Future<void> toggle() async {
    final trackId = this.trackId;
    if (trackId == null) return;

    final link = ref.keepAlive();
    final service = ref.read(apiServiceProvider);
    final current = state.value ?? false;

    // Optimistic update
    state = AsyncData(!current);

    try {
      if (current) {
        await service.removeFromFavorites(trackId);
      } else {
        await service.addToFavorites(trackId);
      }
      // Refresh the global favorites list so Home Page & all tiles stay in sync
      if (ref.mounted) ref.invalidate(favoritesProvider);
    } catch (e) {
      // Revert on error
      if (ref.mounted) state = AsyncData(current);
      rethrow;
    } finally {
      link.close();
    }
  }
}
