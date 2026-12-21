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
import 'package:follow/core/network/media_url.dart';
import 'package:follow/core/network/audio_quality.dart';
import 'package:follow/data/providers/audio_quality_provider.dart';
import 'package:follow/core/platform/platform_capabilities.dart';
import 'package:follow/data/models/track.dart';
import 'package:follow/data/providers/api_provider.dart';
import 'package:follow/data/providers/download_provider.dart';
import 'package:follow/data/providers/history_provider.dart';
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

int? _extractPlaybackHttpStatus(Object error) {
  if (error is DioException) {
    return error.response?.statusCode;
  }
  if (error is PlayerException) {
    final code = error.code;
    if (code == 404 || code == 429 || code == 503) return code;
    final msg = error.message?.toLowerCase() ?? '';
    if (msg.contains('429') || msg.contains('too many requests')) return 429;
    if (msg.contains('503') || msg.contains('service unavailable')) return 503;
    if (msg.contains('404') || msg.contains('not found')) return 404;
    return null;
  }
  if (error is PlatformException) {
    final parsed = int.tryParse(error.code);
    if (parsed == 404 || parsed == 429 || parsed == 503) return parsed;
    final msg = error.message?.toLowerCase() ?? '';
    if (msg.contains('429') || msg.contains('too many requests')) return 429;
    if (msg.contains('503') || msg.contains('service unavailable')) return 503;
    if (msg.contains('404') || msg.contains('not found')) return 404;
    return null;
  }
  if (error is HttpException) {
    final msg = error.message.toLowerCase();
    if (msg.contains('429') || msg.contains('too many requests')) return 429;
    if (msg.contains('503') || msg.contains('service unavailable')) return 503;
    if (msg.contains('404') || msg.contains('not found')) return 404;
  }
  return null;
}

String playbackFailureMessage(Object error) {
  if (error is MissingTrackSourceException ||
      (error is StateError && error.message == 'Source file is missing.')) {
    return '此歌曲源文件已缺失，无法播放';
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
    if (error.code == 401) return true;
    final message = error.message?.toLowerCase() ?? '';
    if (message.contains('401') ||
        message.contains('unauthorized') ||
        message.contains('token expired')) {
      return true;
    }
  }
  if (error is PlatformException) {
    if (error.code == '401') return true;
    final message = error.message?.toLowerCase() ?? '';
    if (message.contains('401') ||
        message.contains('unauthorized') ||
        message.contains('token expired')) {
      return true;
    }
  }
  if (error is HttpException) {
    final message = error.message.toLowerCase();
    if (message.contains('401') ||
        message.contains('unauthorized') ||
        message.contains('token expired')) {
      return true;
    }
  }
  final text = error.toString().toLowerCase();
  return text.contains('401') ||
      text.contains('unauthorized') ||
      text.contains('token expired');
}

bool isTransientTranscodeError(Object error) {
  if (isAudioAuthError(error)) return false;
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
    return msg.contains('503') ||
        msg.contains('service unavailable') ||
        msg.contains('timed out') ||
        msg.contains('timeout');
  }
  if (error is PlatformException) {
    if (error.code == '503') return true;
    final msg = error.message?.toLowerCase() ?? '';
    return msg.contains('503') ||
        msg.contains('service unavailable') ||
        msg.contains('timed out') ||
        msg.contains('timeout');
  }
  if (error is HttpException) {
    final msg = error.message.toLowerCase();
    return msg.contains('503') ||
        msg.contains('service unavailable') ||
        msg.contains('timed out') ||
        msg.contains('timeout');
  }
  final text = error.toString().toLowerCase();
  return text.contains('503') ||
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
  StreamSubscription<void>? _becomingNoisySubscription;
  StreamSubscription<AudioInterruptionEvent>? _interruptionSubscription;
  final audioRepresentation =
      ValueNotifier<({String trackId, AudioQuality quality, bool offline})?>(
        null,
      );
  static const Duration _authRecoveryCooldown = Duration(seconds: 30);

  int _playbackGeneration = 0;
  int _queueSelectionVersion = 0;
  int? _activePlaybackGeneration;
  int? _inFlightPlayerLoadGeneration;
  int? _lastAuthRecoveredGeneration;
  DateTime? _lastAuthRecoveryAt;
  late final DateTime Function() _clock;
  String? _activeAccessToken;
  CancelToken? _activeProbeCancelToken;
  Future<void> _commitTail = Future<void>.value();
  bool _disposed = false;
  bool _needsInitialLoadForRestoredTrack = false;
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
    @visibleForTesting RemoteAudioSourceSetter? remoteSourceSetter,
    @visibleForTesting LocalAudioSourceSetter? localSourceSetter,
    @visibleForTesting PlaybackLoadInterrupter? playerLoadInterrupter,
    @visibleForTesting PlaybackPlayingReader? playingReader,
    @visibleForTesting PlaybackPositionReader? positionReader,
    @visibleForTesting RetryDelayMapper? retryDelayMapper,
    @visibleForTesting DateTime Function()? clock,
  }) : _errorObserver = errorObserver,
       _playerStateStream = playerStateStream ?? const Stream.empty() {
    _clock = clock ?? DateTime.now;
    _tokenReader = tokenReader ?? ApiClient.tokenStore.readTokens;
    _tokenRefresher = tokenRefresher ?? ApiClient.refreshAccessToken;
    _localTrackPathResolver =
        localTrackPathResolver ?? resolveDownloadedTrackPath;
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
        if (state.processingState == ProcessingState.completed) {
          _handlePlaybackCompletion();
        }
      },
      onError: (Object error, StackTrace stackTrace) {
        _handlePlayerStreamError(error, stackTrace);
      },
    );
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
  Stream<bool> get bufferingStream =>
      (_playerStateStream == const Stream<PlayerState>.empty()
              ? _player.playerStateStream
              : _playerStateStream)
          .map(
            (state) =>
                state.processingState == ProcessingState.loading ||
                state.processingState == ProcessingState.buffering,
          )
          .distinct();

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
          _resumeAfterInterruption = _player.playing;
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
    try {
      final prefs = await SharedPreferences.getInstance();
      final queue = _ref.read(playQueueProvider);
      final currentIndex = _ref.read(currentIndexProvider);
      final encoded = jsonEncode(
        queue.map(_serializeLightweightTrack).toList(growable: false),
      );
      await prefs.setString(_prefQueueKey, encoded);
      await prefs.setInt(_prefIndexKey, currentIndex);
    } on MissingPluginException {
      // Uninitialized in headless unit tests.
    } on PlatformException {
      // Ignore storage errors on unsupported platforms.
    } catch (e) {
      debugPrint('Failed to persist playback queue: $e');
    }
  }

  Future<void> _clearPersistedQueueAndIndex() async {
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
    final generation = ++_playbackGeneration;
    _activePlaybackGeneration = null;
    _needsInitialLoadForRestoredTrack = false;
    _cancelActiveProbe();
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
    _interruptInFlightPlayerLoadIfStale();
    _ref.read(playbackFailureProvider.notifier).clear();
    return generation;
  }

  int _invalidatePlayback() {
    _activePlaybackGeneration = null;
    final generation = ++_playbackGeneration;
    _cancelActiveProbe();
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
    StackTrace stackTrace,
  ) {
    if (!_isCurrentPlayback(generation)) {
      debugPrint('Ignored stale playback failure: $error');
      return;
    }

    _activePlaybackGeneration = null;
    _reportPlaybackFailure(error, stackTrace);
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
    final generation = _activePlaybackGeneration ?? _playbackGeneration;
    if (!_isCurrentPlayback(generation)) return;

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

    _reportPlaybackFailureForGeneration(generation, error, stackTrace);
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
    final mapped = _retryDelayMapper(duration);
    if (mapped <= Duration.zero) {
      await Future<void>.delayed(Duration.zero);
      return _isCurrentPlayback(generation) && !cancelToken.isCancelled;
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
    return _isCurrentPlayback(generation) && !cancelToken.isCancelled;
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
          if (error.response?.statusCode == 503 && attempt < maxProbeRetries) {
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
        if (allowLocal && hasLocal && _isCurrentPlayback(generation)) {
          await loadLocal();
          return;
        }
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

          if (allowLocal && hasLocal && _isCurrentPlayback(generation)) {
            await loadLocal();
            return;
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

  Future<void> switchAudioQuality(AudioQuality quality) async {
    final track = _ref.read(currentTrackProvider);
    final previous = audioRepresentation.value;
    final hasMatchingPrevious = previous != null && previous.trackId == track?.id;
    if (track == null ||
        (hasMatchingPrevious &&
            (previous.offline || previous.quality == quality))) {
      return;
    }

    final generation = _beginPlaybackRestart();
    try {
      final ({AudioQuality quality, String? contentType}) resolved;
      if (quality != AudioQuality.original) {
        final probed = await _probeAudioRepresentation(
          track,
          quality,
          generation,
        );
        if (probed == null || !_isCurrentPlayback(generation)) return;
        resolved = probed;
      } else {
        resolved = (quality: AudioQuality.original, contentType: null);
      }

      if (!_isCurrentPlayback(generation)) return;

      // Skip redundant reload if the server resolves to the same quality
      // already playing (e.g. requesting high on a 128kbps MP3 returns original).
      if (hasMatchingPrevious &&
          !previous.offline &&
          resolved.quality == previous.quality) {
        _activePlaybackGeneration = generation;
        return;
      }

      final tokens = await _tokenReader();
      if (!_isCurrentPlayback(generation)) return;

      // Capture live playing & position right before swapping audio source.
      final playing = _playingReader();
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
          if (hasMatchingPrevious &&
              !previous.offline &&
              previous.quality != resolved.quality) {
            await _loadTrackSource(
              track,
              tokens,
              requestedQuality: previous.quality,
            );
          } else {
            rethrow;
          }
        }
        if (_isCurrentPlayback(generation)) await _seeker(position);
      });
      if (!_isCurrentPlayback(generation)) return;
      _activePlaybackGeneration = generation;
      if (playing) {
        await startPlaybackWithoutWaitingForCompletion(
          play: _playbackStarter,
          onError: (error, trace) =>
              _handleDeferredPlaybackFailure(generation, error, trace),
        );
      }
    } catch (error, trace) {
      _reportPlaybackFailureForGeneration(generation, error, trace);
    }
  }

  Future<bool> _isTrackPlayable(Track track) async {
    if (track.missingSince == null || track.isDownloaded) return true;
    return await _localTrackPathResolver(track.id) != null;
  }

  Future<int?> _findNextPlayableQueueIndex({
    required List<Track> queue,
    required int fromIndex,
    required PlayMode mode,
    required List<int> shuffledIndices,
    required int delta,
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
      if (await _isTrackPlayable(queue[candidate])) {
        return candidate;
      }
      cursor = candidate;
    }
    return null;
  }

  Future<void> playTrack(Track track) =>
      _playTrackInternal(track, allowMissingAutoSkip: true);

  Future<void> _playTrackInternal(
    Track track, {
    required bool allowMissingAutoSkip,
  }) async {
    final generation = _beginPlayback(track);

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
              );
              return;
            }
          }
        }
      }

      final tokens = await _tokenReader();
      if (!_isCurrentPlayback(generation)) return;

      await _enqueuePlayerMutation(
        generation,
        () => _sourceLoader(track, tokens),
      );
      if (!_isCurrentPlayback(generation)) return;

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
    } catch (error, stackTrace) {
      _reportPlaybackFailureForGeneration(generation, error, stackTrace);
    }
  }

  /// Play all tracks in a list starting from [startIndex].
  Future<void> playAll(List<Track> tracks, {int startIndex = 0}) async {
    _ref.read(currentPlaylistIdProvider.notifier).setPlaylistId(null);
    await _replaceQueueAndPlay(tracks, startIndex: startIndex);
  }

  /// Replace the queue with a playlist and remember its source.
  Future<void> playPlaylist(
    String playlistId,
    List<Track> tracks, {
    int startIndex = 0,
  }) async {
    if (tracks.isEmpty) return;
    _ref.read(currentPlaylistIdProvider.notifier).setPlaylistId(playlistId);
    await _replaceQueueAndPlay(tracks, startIndex: startIndex);
  }

  Future<void> _replaceQueueAndPlay(
    List<Track> tracks, {
    int startIndex = 0,
  }) async {
    if (tracks.isEmpty) return;
    final selectionVersion = ++_queueSelectionVersion;
    final playbackGeneration = _playbackGeneration;
    var index = startIndex.clamp(0, tracks.length - 1);
    if (tracks.any(
      (track) => track.missingSince != null && !track.isDownloaded,
    )) {
      final playable = await Future.wait(
        tracks.map(
          (track) async =>
              track.missingSince == null ||
              track.isDownloaded ||
              await _localTrackPathResolver(track.id) != null,
        ),
      );
      if (_disposed ||
          selectionVersion != _queueSelectionVersion ||
          playbackGeneration != _playbackGeneration ||
          !playable.contains(true)) {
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
    if (_needsInitialLoadForRestoredTrack && currentTrack != null) {
      await playTrack(currentTrack);
      return;
    }
    final generation = _playbackGeneration;
    await startPlaybackWithoutWaitingForCompletion(
      play: _playbackStarter,
      onError: (error, stackTrace) =>
          _handleDeferredPlaybackFailure(generation, error, stackTrace),
    );
  }

  Future<void> pause() async {
    await _player.pause();
  }

  Future<void> stop() async {
    final generation = _invalidatePlayback();
    await _enqueuePlayerMutation(generation, _stopper);
  }

  Future<void> seek(Duration position) async {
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
  }

  Future<void> _navigateQueue({required int delta}) async {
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
    if (targetIndex == null) return;
    if (_disposed ||
        selectionVersion != _queueSelectionVersion ||
        playbackGeneration != _playbackGeneration) {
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
    );
  }

  Future<void> playNext() => _navigateQueue(delta: 1);

  Future<void> playPrevious() => _navigateQueue(delta: -1);

  Future<void> removeQueueItemAt(int index) async {
    final queue = _ref.read(playQueueProvider);
    final currentIndex = _ref.read(currentIndexProvider);

    if (index < 0 || index >= queue.length) return;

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
        await _enqueuePlayerMutation(generation, _stopper);
        if (!_isCurrentPlayback(generation)) return;
        _needsInitialLoadForRestoredTrack = false;
        _ref.read(currentTrackProvider.notifier).setTrack(null);
        _ref.read(currentIndexProvider.notifier).setIndex(0);
        unawaited(_persistQueueAndIndex());
      } else {
        int newIndex = index;
        if (newIndex >= newQueueLength) {
          newIndex = 0;
        }

        _ref.read(currentIndexProvider.notifier).setIndex(newIndex);
        unawaited(_persistQueueAndIndex());
        final newQueue = _ref.read(playQueueProvider);
        await playTrack(newQueue[newIndex]);
      }
    } else {
      unawaited(_persistQueueAndIndex());
    }
  }

  Future<void> clearQueue() async {
    _queueSelectionVersion++;
    final generation = _invalidatePlayback();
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
      unawaited(playNext());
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

  Future<void> _cancelPlayerStateSubscription() async {
    try {
      await _playerStateSubscription.cancel();
    } catch (error, stackTrace) {
      debugPrint(
        'Failed to cancel player state subscription: $error\n$stackTrace',
      );
      _errorObserver?.call(error, stackTrace);
    }
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    audioRepresentation.dispose();
    final generation = _invalidatePlayback();
    unawaited(_becomingNoisySubscription?.cancel());
    unawaited(_interruptionSubscription?.cancel());
    unawaited(_cancelPlayerStateSubscription());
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
    }
  }
}
