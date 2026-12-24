import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:follow/core/network/audio_quality.dart';
import 'package:follow/data/models/track.dart';
import 'package:follow/data/providers/api_provider.dart';
import 'package:follow/data/providers/audio_provider.dart';
import 'package:follow/data/providers/audio_quality_provider.dart';
import 'package:follow/data/providers/history_provider.dart';
import 'package:follow/data/services/api/api_service.dart';
import 'package:follow/data/services/auth/secure_token_store.dart';

class _FakeMediaApiService extends ApiService {
  _FakeMediaApiService({
    required this.onProbe,
    this.onPrepare,
  }) : super(dio: Dio(BaseOptions(baseUrl: 'https://music.home')));

  final Future<({AudioQuality quality, String? contentType})> Function(
    String trackId,
    AudioQuality requested,
    CancelToken? cancelToken,
  )
  onProbe;

  final Future<void> Function(AudioQuality quality, CancelToken? cancelToken)?
  onPrepare;

  @override
  Future<void> prepareAudioRepresentation(
    String trackId,
    AudioQuality quality, {
    CancelToken? cancelToken,
  }) async => onPrepare?.call(quality, cancelToken);

  @override
  Future<({AudioQuality quality, String? contentType})> getAudioRepresentation(
    String trackId,
    AudioQuality requested, {
    CancelToken? cancelToken,
  }) {
    return onProbe(trackId, requested, cancelToken);
  }
}

class _FixedStreamingQuality extends AudioQualityPreference {
  _FixedStreamingQuality(this.quality) : super(false);

  final AudioQuality quality;

  @override
  Future<AudioQuality> build() async => quality;
}

Future<void> _flush([int turns = 5]) async {
  for (var i = 0; i < turns; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test(
    'rapid playTrack cancels active HEAD probe CancelToken and interrupts in-flight player load',
    () async {
      final probeTokens = <String, CancelToken?>{};
      final probeGate = Completer<void>();
      final firstLoadStarted = Completer<void>();
      final firstLoadGate = Completer<void>();
      var interruptCount = 0;
      final loadedUrls = <String>[];

      final api = _FakeMediaApiService(
        onProbe: (trackId, requested, cancelToken) async {
          probeTokens[trackId] = cancelToken;
          if (trackId == 'track-probe-slow') {
            cancelToken?.whenCancel.then((_) {
              if (!probeGate.isCompleted) probeGate.complete();
            });
            await probeGate.future;
            throw DioException.requestCancelled(
              requestOptions: RequestOptions(path: '/api/tracks/$trackId/stream'),
              reason: 'cancelled',
            );
          }
          return (quality: requested, contentType: 'audio/mp4');
        },
      );

      final container = ProviderContainer(
        overrides: [
          apiServiceProvider.overrideWithValue(api),
          streamingAudioQualityProvider.overrideWith(
            () => _FixedStreamingQuality(AudioQuality.medium),
          ),
          historyProvider.overrideWith((ref) async => const <Track>[]),
        ],
      );
      addTearDown(container.dispose);

      late final AudioPlayerService service;
      service = AudioPlayerService(
        container.read(Provider((ref) => ref)),
        tokenReader: () async => const AuthTokenPair(
          accessToken: 'tok-1',
          refreshToken: 'ref-1',
        ),
        localTrackPathResolver: (_) async => null,
        remoteSourceSetter: (url, _, _) async {
          loadedUrls.add(url);
          if (url.contains('track-load-slow')) {
            firstLoadStarted.complete();
            await firstLoadGate.future;
          }
        },
        playerLoadInterrupter: () async {
          interruptCount++;
          if (!firstLoadGate.isCompleted) {
            firstLoadGate.completeError(
              PlayerInterruptedException('interrupted by next track'),
            );
          }
        },
        playbackStarter: () async {},
        seeker: (_) async {},
        stopper: () async {},
        playerDisposer: () async {},
        historyWriter: (_) async {},
        retryDelayMapper: (_) => Duration.zero,
      );
      addTearDown(service.dispose);

      // 1. Rapid switch while HEAD probe is blocked cancels its CancelToken immediately.
      final probeSlow = service.playTrack(
        const Track(id: 'track-probe-slow', title: 'Probe Slow'),
      );
      await _flush(20);
      expect(probeTokens['track-probe-slow'], isNotNull);
      expect(probeTokens['track-probe-slow']!.isCancelled, isFalse);

      final loadSlow = service.playTrack(
        const Track(id: 'track-load-slow', title: 'Load Slow'),
      );
      expect(probeTokens['track-probe-slow']!.isCancelled, isTrue);
      await probeSlow;
      await firstLoadStarted.future;

      // 2. Rapid switch while setAudioSource is blocked interrupts in-flight load and unblocks _commitTail.
      await service.playTrack(const Track(id: 'track-fast', title: 'Fast'));
      await loadSlow;
      await _flush();

      expect(interruptCount, 1);
      expect(loadedUrls.last, contains('/api/tracks/track-fast/stream'));
      expect(container.read(currentTrackProvider)?.id, 'track-fast');
      expect(container.read(playbackFailureProvider), isNull);
    },
  );

  test(
    'does NOT silently fall back to lossless original when transcode probe fails, retries 503 boundedly',
    () async {
      var probeAttempts = 0;
      final loadedUrls = <String>[];
      final api = _FakeMediaApiService(
        onProbe: (trackId, requested, cancelToken) async {
          probeAttempts++;
          throw DioException(
            requestOptions: RequestOptions(path: '/api/tracks/$trackId/stream'),
            response: Response(
              requestOptions: RequestOptions(
                path: '/api/tracks/$trackId/stream',
              ),
              statusCode: 503,
              headers: Headers.fromMap({
                'retry-after': ['5'],
              }),
            ),
            type: DioExceptionType.badResponse,
          );
        },
      );

      final container = ProviderContainer(
        overrides: [
          apiServiceProvider.overrideWithValue(api),
          streamingAudioQualityProvider.overrideWith(
            () => _FixedStreamingQuality(AudioQuality.low),
          ),
          historyProvider.overrideWith((ref) async => const <Track>[]),
        ],
      );
      addTearDown(container.dispose);

      final service = AudioPlayerService(
        container.read(Provider((ref) => ref)),
        tokenReader: () async => const AuthTokenPair(
          accessToken: 'tok-1',
          refreshToken: 'ref-1',
        ),
        localTrackPathResolver: (_) async => null,
        remoteSourceSetter: (url, _, _) async => loadedUrls.add(url),
        playbackStarter: () async {},
        seeker: (_) async {},
        stopper: () async {},
        playerDisposer: () async {},
        historyWriter: (_) async {},
        retryDelayMapper: (_) => Duration.zero,
      );
      addTearDown(service.dispose);

      await service.playTrack(const Track(id: 't1', title: 'Lossless Track'));
      await _flush();

      // 1 initial attempt + 2 retries on 503 = 3 attempts total; NEVER loaded lossless original.
      expect(probeAttempts, 3);
      expect(loadedUrls, isEmpty);
      expect(
        container.read(playbackFailureProvider),
        '服务器正在转码或繁忙，请稍后重试',
      );
    },
  );

  test(
    'remote setAudioSource retries boundedly on 503 during transcode without falling back to lossless',
    () async {
      var sourceAttempts = 0;
      final api = _FakeMediaApiService(
        onProbe: (trackId, requested, _) async =>
            (quality: requested, contentType: 'audio/mp4'),
      );

      final container = ProviderContainer(
        overrides: [
          apiServiceProvider.overrideWithValue(api),
          streamingAudioQualityProvider.overrideWith(
            () => _FixedStreamingQuality(AudioQuality.medium),
          ),
          historyProvider.overrideWith((ref) async => const <Track>[]),
        ],
      );
      addTearDown(container.dispose);

      final service = AudioPlayerService(
        container.read(Provider((ref) => ref)),
        tokenReader: () async => const AuthTokenPair(
          accessToken: 'tok-1',
          refreshToken: 'ref-1',
        ),
        localTrackPathResolver: (_) async => null,
        remoteSourceSetter: (url, _, _) async {
          sourceAttempts++;
          expect(url, contains('quality=medium'));
          if (sourceAttempts < 3) {
            throw PlayerException(503, 'Service Unavailable', null);
          }
        },
        playbackStarter: () async {},
        seeker: (_) async {},
        stopper: () async {},
        playerDisposer: () async {},
        historyWriter: (_) async {},
        retryDelayMapper: (_) => Duration.zero,
      );
      addTearDown(service.dispose);

      await service.playTrack(const Track(id: 't2', title: 'Cold Transcode'));
      await _flush();

      expect(sourceAttempts, 3);
      expect(service.audioRepresentation.value?.quality, AudioQuality.medium);
      expect(container.read(playbackFailureProvider), isNull);
    },
  );

  test(
    'switchAudioQuality skips redundant reload when resolved quality matches current, falls back to previous quality on error, and ignores local files',
    () async {
      final tempFile = File(
        '${Directory.systemTemp.path}/follow_switch_test_${DateTime.now().microsecondsSinceEpoch}.mp3',
      );
      await tempFile.writeAsBytes([1, 2, 3]);
      addTearDown(() async {
        if (await tempFile.exists()) await tempFile.delete();
      });

      final loadedUrls = <String>[];
      var localLoads = 0;
      final seekedPositions = <Duration>[];
      var playStarts = 0;
      var failLowStream = false;

      final api = _FakeMediaApiService(
        onProbe: (trackId, requested, _) async {
          if (requested == AudioQuality.high) {
            // Simulate low-bitrate source where server serves original for high.
            return (quality: AudioQuality.original, contentType: 'audio/mpeg');
          }
          return (quality: requested, contentType: 'audio/mp4');
        },
      );

      final container = ProviderContainer(
        overrides: [
          apiServiceProvider.overrideWithValue(api),
          streamingAudioQualityProvider.overrideWith(
            () => _FixedStreamingQuality(AudioQuality.original),
          ),
          historyProvider.overrideWith((ref) async => const <Track>[]),
        ],
      );
      addTearDown(container.dispose);

      final service = AudioPlayerService(
        container.read(Provider((ref) => ref)),
        tokenReader: () async => const AuthTokenPair(
          accessToken: 'tok-1',
          refreshToken: 'ref-1',
        ),
        localTrackPathResolver: (_) async => tempFile.path,
        localSourceSetter: (_, _) async => localLoads++,
        remoteSourceSetter: (url, _, _) async {
          loadedUrls.add(url);
          if (failLowStream && url.contains('quality=low')) {
            throw Exception('transcode broken');
          }
        },
        playingReader: () => true,
        positionReader: () => const Duration(seconds: 42),
        playbackStarter: () async => playStarts++,
        seeker: (pos) async => seekedPositions.add(pos),
        stopper: () async {},
        playerDisposer: () async {},
        historyWriter: (_) async {},
        retryDelayMapper: (_) => Duration.zero,
      );
      addTearDown(service.dispose);

      const track = Track(id: 't3', title: 'Switch Track');
      container.read(currentTrackProvider.notifier).setTrack(track);
      service.audioRepresentation.value = (
        trackId: track.id,
        quality: AudioQuality.original,
        offline: false,
      );

      // 1. Requesting high resolves to original == previous -> skips reload completely.
      await service.switchAudioQuality(AudioQuality.high);
      expect(loadedUrls, isEmpty);
      expect(seekedPositions, isEmpty);

      // 2. Switching to medium loads remote (NOT local file!), seeks to 42s, resumes play.
      await service.switchAudioQuality(AudioQuality.medium);
      expect(localLoads, 0);
      expect(loadedUrls, hasLength(1));
      expect(loadedUrls.single, contains('quality=medium'));
      expect(seekedPositions, [const Duration(seconds: 42)]);
      expect(playStarts, 1);
      expect(service.audioRepresentation.value?.quality, AudioQuality.medium);

      // 3. Switching from medium to low when low fails falls back to previous (medium), NOT original!
      failLowStream = true;
      await service.switchAudioQuality(AudioQuality.low);
      expect(localLoads, 0);
      expect(loadedUrls.last, contains('quality=medium'));
      expect(service.audioRepresentation.value?.quality, AudioQuality.medium);
    },
  );

  group('switchAudioQuality while the server is transcoding', () {
    const track = Track(id: 't', title: 'Playing');
    late ProviderContainer container;
    late AudioPlayerService service;
    late Future<void> Function(AudioQuality, CancelToken?) onPrepare;
    late List<String> loadedUrls;
    late List<Duration> seeks;
    late Duration position;
    var stops = 0;

    setUp(() {
      loadedUrls = [];
      seeks = [];
      stops = 0;
      position = const Duration(seconds: 10);
      container = ProviderContainer(
        overrides: [
          apiServiceProvider.overrideWithValue(
            _FakeMediaApiService(
              onProbe: (_, requested, _) async =>
                  (quality: requested, contentType: 'audio/mp4'),
              onPrepare: (quality, token) => onPrepare(quality, token),
            ),
          ),
          streamingAudioQualityProvider.overrideWith(
            () => _FixedStreamingQuality(AudioQuality.original),
          ),
          historyProvider.overrideWith((ref) async => const <Track>[]),
        ],
      );
      service = AudioPlayerService(
        container.read(Provider((ref) => ref)),
        tokenReader: () async =>
            const AuthTokenPair(accessToken: 'a', refreshToken: 'r'),
        localTrackPathResolver: (_) async => null,
        remoteSourceSetter: (url, _, _) async => loadedUrls.add(url),
        playerLoadInterrupter: () async => stops++,
        playingReader: () => true,
        positionReader: () => position,
        playbackStarter: () async {},
        seeker: (value) async => seeks.add(value),
        stopper: () async => stops++,
        playerDisposer: () async {},
        historyWriter: (_) async {},
        retryDelayMapper: (_) => Duration.zero,
      );
      addTearDown(container.dispose);
      addTearDown(service.dispose);
      container.read(currentTrackProvider.notifier).setTrack(track);
      service.audioRepresentation.value = (
        trackId: track.id,
        quality: AudioQuality.original,
        offline: false,
      );
    });

    test('keeps playing, then swaps at the position reached by then', () async {
      final ready = Completer<void>();
      onPrepare = (_, _) => ready.future;

      final switching = service.switchAudioQuality(AudioQuality.medium);
      await _flush();
      expect(loadedUrls, isEmpty);
      expect(stops, 0);
      expect(service.audioRepresentation.value?.quality, AudioQuality.original);
      expect(container.read(pendingAudioQualityProvider), AudioQuality.medium);

      position = const Duration(seconds: 35);
      ready.complete();
      expect(await switching, isTrue);
      expect(loadedUrls.single, contains('quality=medium'));
      expect(seeks, [const Duration(seconds: 35)]);
      expect(container.read(pendingAudioQualityProvider), isNull);
    });

    test('a failed transcode leaves the current audio alone', () async {
      var attempts = 0;
      onPrepare = (_, _) async {
        attempts++;
        final request = RequestOptions(path: '/stream');
        throw DioException.badResponse(
          statusCode: 503,
          requestOptions: request,
          response: Response<void>(requestOptions: request, statusCode: 503),
        );
      };
      expect(await service.switchAudioQuality(AudioQuality.low), isFalse);
      expect(attempts, 3);
      expect(loadedUrls, isEmpty);
      expect(stops, 0);
      expect(container.read(playbackFailureProvider), isNull);
      expect(container.read(pendingAudioQualityProvider), isNull);
    });

    test('picking the playing quality again cancels the switch', () async {
      CancelToken? token;
      onPrepare = (_, value) async {
        token = value;
        throw await value!.whenCancel;
      };
      final switching = service.switchAudioQuality(AudioQuality.medium);
      await _flush();
      expect(await service.switchAudioQuality(AudioQuality.original), isTrue);
      expect(await switching, isTrue);
      expect(token!.isCancelled, isTrue);
      expect(loadedUrls, isEmpty);
      expect(container.read(pendingAudioQualityProvider), isNull);
    });

    test('playing another track drops the pending switch', () async {
      final ready = Completer<void>();
      onPrepare = (_, _) => ready.future;
      final switching = service.switchAudioQuality(AudioQuality.medium);
      await _flush();
      await service.playTrack(const Track(id: 'next', title: 'Next'));
      ready.complete();
      expect(await switching, isTrue);
      expect(loadedUrls.single, contains('/next/'));
      expect(container.read(pendingAudioQualityProvider), isNull);
    });
  });

  test(
    'auth 401 checks newer token before refreshing, and mid-playback / seek 401 recovers once',
    () async {
      var currentToken = const AuthTokenPair(
        accessToken: 'stale-tok',
        refreshToken: 'ref-1',
      );
      var refreshCalls = 0;
      final usedHeaders = <String?>[];
      final seeked = <Duration>[];
      var failSeekOnce = true;

      final api = _FakeMediaApiService(
        onProbe: (_, requested, _) async =>
            (quality: requested, contentType: 'audio/mp4'),
      );

      final container = ProviderContainer(
        overrides: [
          apiServiceProvider.overrideWithValue(api),
          streamingAudioQualityProvider.overrideWith(
            () => _FixedStreamingQuality(AudioQuality.original),
          ),
          historyProvider.overrideWith((ref) async => const <Track>[]),
        ],
      );
      addTearDown(container.dispose);

      final stateController = StreamController<PlayerState>.broadcast(
        sync: true,
      );
      addTearDown(stateController.close);

      final service = AudioPlayerService(
        container.read(Provider((ref) => ref)),
        tokenReader: () async => currentToken,
        tokenRefresher: () async {
          refreshCalls++;
          currentToken = AuthTokenPair(
            accessToken: 'refreshed-tok-$refreshCalls',
            refreshToken: 'ref-$refreshCalls',
          );
          return currentToken;
        },
        localTrackPathResolver: (_) async => null,
        remoteSourceSetter: (_, tokens, _) async {
          usedHeaders.add(tokens?.accessToken);
          if (tokens?.accessToken == 'stale-tok') {
            // Another API call rotated tokenStore while this load ran.
            currentToken = const AuthTokenPair(
              accessToken: 'already-rotated-tok',
              refreshToken: 'ref-1',
            );
            throw PlayerException(401, 'Unauthorized', null);
          }
        },
        playingReader: () => true,
        positionReader: () => const Duration(seconds: 30),
        playbackStarter: () async {},
        seeker: (pos) async {
          if (failSeekOnce && pos == const Duration(seconds: 75)) {
            failSeekOnce = false;
            throw PlayerException(401, 'Unauthorized', null);
          }
          seeked.add(pos);
        },
        stopper: () async {},
        playerDisposer: () async {},
        historyWriter: (_) async {},
        playerStateStream: stateController.stream,
        retryDelayMapper: (_) => Duration.zero,
      );
      addTearDown(service.dispose);

      // 1. Initial load sees 401 -> detects newer token in store -> retries WITHOUT calling refresher!
      await service.playTrack(const Track(id: 'auth-t1', title: 'Auth Track'));
      await _flush();
      expect(refreshCalls, 0);
      expect(usedHeaders, ['stale-tok', 'already-rotated-tok']);

      // 2. Seek encounters 401 -> calls refresher once, reloads remote source, seeks to target position!
      await service.seek(const Duration(seconds: 75));
      await _flush();
      expect(refreshCalls, 1);
      expect(usedHeaders.last, 'refreshed-tok-1');
      expect(seeked, contains(const Duration(seconds: 75)));
      expect(container.read(playbackFailureProvider), isNull);
    },
  );

  test(
    'auto-skips un-downloaded missing track in restored queue to next playable track',
    () async {
      final loadedTracks = <String>[];
      final container = ProviderContainer(
        overrides: [
          historyProvider.overrideWith((ref) async => const <Track>[]),
        ],
      );
      addTearDown(container.dispose);

      final service = AudioPlayerService(
        container.read(Provider((ref) => ref)),
        tokenReader: () async => null,
        localTrackPathResolver: (_) async => null,
        sourceLoader: (track, _) async => loadedTracks.add(track.id),
        playbackStarter: () async {},
        seeker: (_) async {},
        stopper: () async {},
        playerDisposer: () async {},
        historyWriter: (_) async {},
      );
      addTearDown(service.dispose);

      final missingTrack = Track(
        id: 'missing-1',
        title: 'Missing',
        missingSince: DateTime.utc(2026, 1, 1),
      );
      const playableTrack = Track(id: 'ok-2', title: 'Playable');
      container.read(playQueueProvider.notifier).setQueue([
        missingTrack,
        playableTrack,
      ]);
      container.read(currentIndexProvider.notifier).setIndex(0);

      await service.playTrack(missingTrack);
      await _flush();

      expect(loadedTracks, ['ok-2']);
      expect(container.read(currentTrackProvider)?.id, 'ok-2');
      expect(container.read(currentIndexProvider), 1);
    },
  );

  test(
    'lightweight track serialization preserves Direct-mode lyrics and audio quality metadata',
    () {
      const original = Track(
        id: 'flac-1',
        title: 'Hi-Res Direct',
        durationSeconds: 245,
        externalLyrics: true,
        lyricsInstrumental: false,
        lyricsFormat: 'synced',
        codec: 'FLAC',
        isLossless: true,
        sampleRateHz: 96000,
        bitDepth: 24,
        bitRateKbps: 2800,
        downloadedQuality: 'original',
        format: 'flac',
        audioVersion: 'abc123',
        metadataLocked: true,
      );

      final restored = deserializeLightweightTrack(
        serializeLightweightTrack(original),
      );

      expect(restored, isNotNull);
      expect(restored!.externalLyrics, isTrue);
      expect(restored.lyricsInstrumental, isFalse);
      expect(restored.lyricsFormat, 'synced');
      expect(restored.codec, 'FLAC');
      expect(restored.isLossless, isTrue);
      expect(restored.sampleRateHz, 96000);
      expect(restored.bitDepth, 24);
      expect(restored.bitRateKbps, 2800);
      expect(restored.downloadedQuality, 'original');
      expect(restored.metadataLocked, isTrue);
    },
  );

  test(
    'playNext with missing tracks aborts cleanly if queue is cleared mid-lookup',
    () async {
      final lookupCompleter = Completer<String?>();
      final loadedTracks = <String>[];
      final container = ProviderContainer();
      addTearDown(container.dispose);

      late final AudioPlayerService service;
      service = AudioPlayerService(
        container.read(Provider((ref) => ref)),
        tokenReader: () async => null,
        tokenRefresher: () async => null,
        localTrackPathResolver: (id) =>
            id == 'missing-1' ? lookupCompleter.future : Future.value(null),
        sourceLoader: (track, _) async {
          loadedTracks.add(track.id);
        },
        playbackStarter: () async {},
        seeker: (_) async {},
        stopper: () async {},
        playerDisposer: () async {},
        historyWriter: (_) async {},
      );
      addTearDown(service.dispose);

      const first = Track(id: 'ok-1', title: 'First');
      final missing = Track(
        id: 'missing-1',
        title: 'Missing',
        missingSince: DateTime.utc(2026, 1, 1),
      );
      const third = Track(id: 'ok-3', title: 'Third');
      container.read(playQueueProvider.notifier).setQueue([
        first,
        missing,
        third,
      ]);
      container.read(currentIndexProvider.notifier).setIndex(0);
      container.read(currentTrackProvider.notifier).setTrack(first);

      final pendingNext = service.playNext();
      await service.clearQueue();
      lookupCompleter.complete(null);
      await pendingNext;
      await _flush();

      expect(loadedTracks, isEmpty);
      expect(container.read(playQueueProvider), isEmpty);
      expect(container.read(currentTrackProvider), isNull);
    },
  );

  test(
    'mid-playback 401 recovery works again after cooldown on long playback',
    () async {
      final errorController = StreamController<PlayerException>.broadcast();
      addTearDown(errorController.close);

      var now = DateTime.utc(2026, 1, 1, 12, 0, 0);
      var refreshCount = 0;
      var currentToken = 'token-1';
      final loadedTokens = <String?>[];

      final container = ProviderContainer();
      addTearDown(container.dispose);

      final service = AudioPlayerService(
        container.read(Provider((ref) => ref)),
        tokenReader: () async => AuthTokenPair(
          accessToken: currentToken,
          refreshToken: 'refresh-1',
        ),
        tokenRefresher: () async {
          refreshCount++;
          currentToken = 'token-${refreshCount + 1}';
          return AuthTokenPair(
            accessToken: currentToken,
            refreshToken: 'refresh-${refreshCount + 1}',
          );
        },
        localTrackPathResolver: (_) async => null,
        remoteSourceSetter: (_, tokens, __) async {
          loadedTokens.add(tokens?.accessToken);
        },
        playbackStarter: () async {},
        seeker: (_) async {},
        stopper: () async {},
        playerDisposer: () async {},
        historyWriter: (_) async {},
        playerErrorStream: errorController.stream,
        playingReader: () => true,
        positionReader: () => const Duration(minutes: 5),
        clock: () => now,
      );
      addTearDown(service.dispose);

      const track = Track(id: 'long-mix', title: 'Long Mix');
      await service.playTrack(track);
      await _flush();
      expect(loadedTokens, ['token-1']);

      // First token expiry at t=60m -> recovers to token-2.
      now = now.add(const Duration(minutes: 60));
      errorController.add(
        PlayerException(401, '401 Unauthorized', null),
      );
      await _flush();
      expect(refreshCount, 1);
      expect(loadedTokens, ['token-1', 'token-2']);

      // Second token expiry at t=120m -> recovers to token-3 after cooldown.
      now = now.add(const Duration(minutes: 60));
      errorController.add(
        PlayerException(401, '401 Unauthorized', null),
      );
      await _flush();
      expect(refreshCount, 2);
      expect(loadedTokens, ['token-1', 'token-2', 'token-3']);
      expect(container.read(playbackFailureProvider), isNull);
    },
  );

  for (final serverSaysOffline in [true, false]) {
    test('a failed original-quality load reports offline library: '
        '$serverSaysOffline', () async {
      final api = _OfflineCheckApiService(serverSaysOffline);
      const track = Track(id: 'track-1', title: 'One', durationSeconds: 60);
      late final Provider<AudioPlayerService> provider;
      provider = Provider<AudioPlayerService>((ref) {
        final service = AudioPlayerService(
          ref,
          tokenReader: () async => null,
          tokenRefresher: () async => null,
          localTrackPathResolver: (_) async => null,
          remoteSourceSetter: (url, tokens, mediaItem) async =>
              throw Exception('source error'),
          stopper: () async {},
          playerDisposer: () async {},
          historyWriter: (_) async {},
        );
        ref.onDispose(service.dispose);
        return service;
      });
      final container = ProviderContainer(
        overrides: [
          apiServiceProvider.overrideWithValue(api),
          streamingAudioQualityProvider.overrideWith(
            () => _FixedStreamingQuality(AudioQuality.original),
          ),
        ],
      );
      addTearDown(container.dispose);

      await container.read(provider).playTrack(track);
      expect(api.checks, 1);
      expect(
        container.read(playbackFailureProvider),
        serverSaysOffline ? contains('音乐硬盘未连接') : contains('请检查网络'),
      );
    });
  }
}

class _OfflineCheckApiService extends ApiService {
  _OfflineCheckApiService(this.offline)
    : super(dio: Dio(BaseOptions(baseUrl: 'https://music.home')));

  final bool offline;
  int checks = 0;

  @override
  Future<bool> isLibraryOffline(String trackId) async {
    checks++;
    return offline;
  }
}
