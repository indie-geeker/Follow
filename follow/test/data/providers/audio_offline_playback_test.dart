import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:follow/core/cache/cache_settings_provider.dart';
import 'package:follow/core/cache/disk_cache.dart';
import 'package:follow/core/network/audio_quality.dart';
import 'package:follow/data/models/track.dart';
import 'package:follow/data/providers/api_provider.dart';
import 'package:follow/data/providers/audio_provider.dart';
import 'package:follow/data/providers/audio_quality_provider.dart';
import 'package:follow/data/providers/history_provider.dart';
import 'package:follow/data/services/api/api_service.dart';
import 'package:follow/data/services/auth/secure_token_store.dart';
import 'package:just_audio/just_audio.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _a = Track(id: 'a', title: 'A', durationSeconds: 200);
const _b = Track(id: 'b', title: 'B', durationSeconds: 200);
const _c = Track(id: 'c', title: 'C', durationSeconds: 200);
const _d = Track(id: 'd', title: 'D', durationSeconds: 200);

class _Api extends ApiService {
  _Api() : super(dio: Dio(BaseOptions(baseUrl: 'https://music.home')));

  final preloads = <String>[];
  final tokens = <CancelToken>[];
  final prepared = <String>[];
  Object? prepareError;
  Completer<void>? gate;

  @override
  Future<void> prepareTracks(
    List<String> trackIds,
    AudioQuality quality,
  ) async {
    prepared.add('${quality.name}:${trackIds.join(',')}');
    if (prepareError case final error?) throw error;
  }

  @override
  Future<({AudioQuality quality, String? contentType})> getAudioRepresentation(
    String trackId,
    AudioQuality requested, {
    CancelToken? cancelToken,
  }) async => (quality: requested, contentType: 'audio/mp4');

  @override
  Future<bool> isLibraryOffline(String trackId) async => false;

  @override
  Future<({AudioQuality quality, String? contentType})> downloadAudio(
    Track track,
    AudioQuality quality,
    String path, {
    required int maxBytes,
    required CancelToken cancelToken,
  }) async {
    preloads.add(track.id);
    tokens.add(cancelToken);
    if (gate case final gate?) {
      await Future.any([
        gate.future,
        cancelToken.whenCancel.then((error) => throw error),
      ]);
    }
    await File(path).writeAsBytes([1, 2, 3]);
    return (quality: quality, contentType: 'audio/mpeg');
  }
}

class _FixedQuality extends AudioQualityPreference {
  _FixedQuality(this.quality) : super(false);
  final AudioQuality quality;

  @override
  Future<AudioQuality> build() async => quality;
}

class _Harness {
  _Harness(this.root, {AudioQuality quality = AudioQuality.original}) {
    container = ProviderContainer(
      overrides: [
        apiServiceProvider.overrideWithValue(api),
        diskCacheProvider.overrideWithValue(DiskCache(root: () async => root)),
        streamingAudioQualityProvider.overrideWith(
          () => _FixedQuality(quality),
        ),
        historyProvider.overrideWith((ref) async => const <Track>[]),
      ],
    );
    service = AudioPlayerService(
      container.read(Provider((ref) => ref)),
      tokenReader: () async =>
          const AuthTokenPair(accessToken: 'access', refreshToken: 'refresh'),
      tokenRefresher: () async => null,
      localTrackPathResolver: (id) async => downloads[id],
      remoteSourceSetter: (url, _, _) async {
        loads.add('remote:${Uri.parse(url).pathSegments[2]}');
        if (remoteFailures > 0) {
          remoteFailures--;
          throw const SocketException('Connection reset');
        }
      },
      localSourceSetter: (path, _) async {
        final name = path.split('/').last;
        loads.add('local:$name');
        if (brokenFiles.contains(name)) throw PlayerException(1, 'bad', null);
      },
      playbackStarter: () async => plays++,
      seeker: (position) async => seeks.add(position),
      stopper: () async {},
      playerDisposer: () async {},
      historyWriter: (_) async {},
      playingReader: () => playing,
      positionReader: () => position,
      playerStateStream: states.stream,
      playerErrorStream: errors.stream,
      bufferedPositionStream: buffered.stream,
      serverOffline: () => offline,
      stallTimeout: const Duration(milliseconds: 150),
      playbackPauser: () async => playing = false,
      retryDelayMapper: (_) => retryDelay,
      clock: () => now,
    );
  }

  final Directory root;
  final api = _Api();
  final downloads = <String, String>{};
  final brokenFiles = <String>{};
  final loads = <String>[];
  final seeks = <Duration>[];
  final states = StreamController<PlayerState>.broadcast();
  final errors = StreamController<PlayerException>.broadcast();
  final buffered = StreamController<Duration>.broadcast();
  var now = DateTime(2026);
  var retryDelay = Duration.zero;
  var position = Duration.zero;
  var plays = 0;
  var remoteFailures = 0;
  var playing = true;
  var offline = false;
  late final ProviderContainer container;
  late final AudioPlayerService service;

  String? get failure => container.read(playbackFailureProvider);
  String? get current => container.read(currentTrackProvider)?.id;

  Future<void> dispose() async {
    service.dispose();
    await Future<void>.delayed(Duration.zero);
    container.dispose();
  }

  void drop() => errors.add(PlayerException(0, 'Connection reset', null));

  /// Real files are involved, so wait for the outcome itself.
  Future<void> until(bool Function() done) async {
    for (var i = 0; i < 400 && !done(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(done(), isTrue, reason: 'loads: $loads, failure: $failure');
  }

  Future<void> settle() =>
      Future<void>.delayed(const Duration(milliseconds: 60));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  late _Harness h;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    root = await Directory.systemTemp.createTemp('follow_offline_playback_');
    h = _Harness(root);
  });
  tearDown(() async {
    await h.dispose();
    await root.delete(recursive: true);
  });

  group('removing the current song', () {
    Future<void> shuffleFrom(int index) async {
      await h.service.playAll([_a, _b, _c, _d], startIndex: index);
      h.container
          .read(playerModeProvider.notifier)
          .restoreMode(PlayMode.shuffle);
      h.container.read(shuffledIndicesProvider.notifier)
        ..reshuffle(0)
        ..insertIndex(0)
        ..insertIndex(0)
        ..insertIndex(2, afterIndex: 1)
        ..insertIndex(2);
      // The songs b, d, a, c.
      expect(h.container.read(shuffledIndicesProvider), [1, 3, 0, 2]);
    }

    test('plays the next song of the shuffled order', () async {
      await shuffleFrom(1);

      await h.service.removeQueueItemAt(1);

      expect(h.current, 'd');
      expect(h.container.read(currentIndexProvider), 2);
      expect(h.plays, 2);

      // Then a, and after it c, as before the removal.
      await h.service.playNext();
      expect(h.current, 'a');
      await h.service.playNext();
      expect(h.current, 'c');
    });

    test('continues at the front after the last shuffled song', () async {
      await shuffleFrom(2);

      await h.service.removeQueueItemAt(2);

      expect(h.current, 'b');
      expect(h.container.read(currentIndexProvider), 1);
    });

    test('stays paused and starts the shown song on play', () async {
      await h.service.playAll([_a, _b, _c], startIndex: 1);
      await h.service.pause();
      h.loads.clear();

      await h.service.removeQueueItemAt(1);
      await h.settle();

      expect(h.current, 'c');
      expect(h.plays, 1);
      expect(h.loads, isEmpty);
      // The position shown is no longer that of the removed song.
      expect(h.seeks.last, Duration.zero);

      // Removing the shown song again still does not start anything.
      await h.service.removeQueueItemAt(1);
      expect(h.current, 'a');
      expect(h.plays, 1);

      await h.service.play();
      expect(h.loads, ['remote:a']);
      expect(h.plays, 2);
    });

    test('stays stopped after a stop', () async {
      await h.service.playAll([_a, _b]);
      await h.service.stop();
      h.playing = false;

      await h.service.removeQueueItemAt(0);

      expect(h.current, 'b');
      expect(h.plays, 1);
    });

    test('plays on when it was still loading', () async {
      h.playing = false;
      final loading = h.service.playAll([_a, _b]);

      await h.service.removeQueueItemAt(0);
      await loading;

      expect(h.current, 'b');
      expect(h.plays, 1);
    });
  });

  group('a dropped stream', () {
    test('continues at the position where it broke', () async {
      await h.service.playTrack(_a);
      h.position = const Duration(seconds: 90);
      h.remoteFailures = 2;
      h.drop();
      await h.until(() => h.seeks.isNotEmpty);
      await h.settle();
      expect(h.loads, List.filled(4, 'remote:a'));
      expect(h.seeks, [const Duration(seconds: 90)]);
      expect(h.failure, isNull);
    });

    test('gives up in the end, and playing again resumes there', () async {
      await h.service.playTrack(_a);
      h.position = const Duration(seconds: 90);
      h.remoteFailures = 100;
      h.drop();
      await h.until(() => h.failure != null);
      expect(h.loads, hasLength(5), reason: 'one load and four retries');

      // Trying too early must not lose the position.
      h.position = Duration.zero;
      await h.service.play();
      expect(h.failure, isNotNull);

      h.remoteFailures = 0;
      await h.service.play();
      expect(h.failure, isNull);
      expect(h.seeks, [const Duration(seconds: 90)]);
    });

    test('stays paused when paused meanwhile, and follows a seek', () async {
      await h.service.playTrack(_a);
      final plays = h.plays;
      h.position = const Duration(seconds: 90);
      h.retryDelay = const Duration(milliseconds: 100);
      h.drop();
      h.playing = false;
      await Future<void>.delayed(Duration.zero);
      await h.service.seek(const Duration(seconds: 30));
      await h.until(() => h.seeks.isNotEmpty);
      await h.settle();
      expect(h.seeks, [const Duration(seconds: 30)]);
      expect(h.plays, plays);
    });

    test('may drop many times as long as the music moves on', () async {
      await h.service.playTrack(_a);
      for (var drop = 1; drop <= 7; drop++) {
        h.position += const Duration(seconds: 25);
        h.now = h.now.add(const Duration(seconds: 40));
        h.drop();
        await h.until(() => h.seeks.length == drop);
        await h.settle();
        expect(h.failure, isNull, reason: 'drop $drop');
      }
    });

    test('is noticed when the player only reports buffering', () async {
      await h.service.playTrack(_a);
      h.position = const Duration(seconds: 11);
      h.states.add(PlayerState(true, ProcessingState.buffering));
      // Audio that still trickles in is slow, not gone.
      for (var second = 12; second < 17; second++) {
        await h.settle();
        h.buffered.add(Duration(seconds: second));
      }
      expect(h.loads, hasLength(1));

      await h.until(() => h.seeks.isNotEmpty);
      expect(h.loads, hasLength(2));
      expect(h.seeks, [const Duration(seconds: 11)]);
    });

    test('is left alone while paused', () async {
      await h.service.playTrack(_a);
      h.playing = false;
      h.states.add(PlayerState(false, ProcessingState.buffering));
      await Future<void>.delayed(const Duration(milliseconds: 250));
      expect(h.loads, hasLength(1));
    });

    test('is dropped once another song is chosen', () async {
      await h.service.playTrack(_a);
      h.position = const Duration(seconds: 90);
      h.remoteFailures = 1;
      h.drop();
      await h.service.playTrack(_b);
      await h.settle();
      expect(h.current, 'b');
      expect(h.seeks, isEmpty);
    });

    test('uses a download that finished in the meantime', () async {
      await h.service.playTrack(_a);
      final file = File('${root.path}/a.mp3')..writeAsBytesSync([1]);
      h.downloads['a'] = file.path;
      h.position = const Duration(seconds: 12);
      h.drop();
      await h.until(() => h.seeks.isNotEmpty);
      expect(h.loads.last, 'local:a.mp3');
    });
  });

  group('the buffered part of the progress bar', () {
    late List<Duration> shown;
    setUp(() {
      shown = [];
      final subscription = h.service.bufferedPositionStream.listen(shown.add);
      addTearDown(subscription.cancel);
    });

    test('follows the stream and starts over with the next song', () async {
      await h.service.playTrack(_a);
      h.buffered.add(const Duration(seconds: 40));
      await h.settle();
      expect(shown.last, const Duration(seconds: 40));

      await h.service.playTrack(_b);
      await h.settle();
      expect(shown.last, Duration.zero);
    });

    test('covers a stored song as a whole', () async {
      final file = File('${root.path}/a.mp3')..writeAsBytesSync([1]);
      h.downloads['a'] = file.path;
      await h.service.playTrack(_a);
      h.buffered.add(const Duration(seconds: 40));
      await h.settle();
      expect(h.loads, ['local:a.mp3']);
      expect(shown.last, Duration(seconds: _a.durationSeconds));

      await h.service.playTrack(_b);
      h.buffered.add(const Duration(seconds: 5));
      await h.settle();
      expect(shown.last, const Duration(seconds: 5));
    });
  });

  group('a song that an outage stopped', () {
    Future<void> outage() async {
      await h.service.playTrack(_a);
      h.position = const Duration(seconds: 90);
      h.remoteFailures = 100;
      h.offline = true;
      h.drop();
      await h.until(() => h.failure != null);
      h.position = Duration.zero;
    }

    void serverReturns() {
      h.remoteFailures = 0;
      h.offline = false;
      h.service.handleServerReachability(offline: false);
    }

    test('continues once the server is back', () async {
      final buffering = <bool>[];
      final states = h.service.bufferingStream.listen(buffering.add);
      addTearDown(states.cancel);
      await outage();
      await h.settle();
      expect(h.failure, contains('自动继续'));
      expect(buffering.last, isTrue, reason: 'shows that it is waiting');
      final plays = h.plays;

      serverReturns();
      await h.until(() => h.plays > plays);
      expect(h.seeks, [const Duration(seconds: 90)]);
      expect(h.failure, isNull);
    });

    test('keeps waiting when playing again came too early', () async {
      await outage();
      await h.service.play();
      expect(h.failure, isNotNull);
      final plays = h.plays;
      serverReturns();
      await h.until(() => h.plays > plays);
      expect(h.seeks, [const Duration(seconds: 90)]);
    });

    test('stays silent after a pause', () async {
      await outage();
      await h.service.pause();
      expect(h.failure, isNull, reason: 'it no longer continues by itself');
      final loads = h.loads.length;
      serverReturns();
      await h.settle();
      expect(h.loads, hasLength(loads));
    });

    test('stays silent when paused before the retries ended', () async {
      await h.service.playTrack(_a);
      h.remoteFailures = 100;
      h.retryDelay = const Duration(milliseconds: 20);
      h.offline = true;
      h.drop();
      await h.service.pause();
      await h.until(() => h.failure != null);
      final loads = h.loads.length;
      serverReturns();
      await h.settle();
      expect(h.loads, hasLength(loads));
    });

    test('gives way to a song chosen since', () async {
      h.downloads['b'] = (File(
        '${root.path}/b.mp3',
      )..writeAsBytesSync([1])).path;
      await outage();
      await h.service.playTrack(_b);
      final loads = h.loads.length;
      serverReturns();
      await h.settle();
      expect(h.current, 'b');
      expect(h.loads.skip(loads).where((load) => load == 'remote:a'), isEmpty);
    });

    test('follows a seek made while waiting', () async {
      await outage();
      await h.service.seek(const Duration(seconds: 30));
      final plays = h.plays;
      serverReturns();
      await h.until(() => h.plays > plays);
      expect(h.seeks, [const Duration(seconds: 30)]);
    });

    test('is remembered when the outage is noticed late', () async {
      h.remoteFailures = 100;
      await h.service.playTrack(_a);
      expect(h.failure, isNot(contains('自动继续')));
      h.offline = true;
      h.service.handleServerReachability(offline: true);
      expect(h.failure, contains('自动继续'));
      serverReturns();
      await h.until(() => h.plays == 1);
    });

    test('is forgotten when the outage comes much later', () async {
      h.remoteFailures = 100;
      await h.service.playTrack(_a);
      final loads = h.loads.length;
      h.now = h.now.add(const Duration(hours: 3));
      h.offline = true;
      h.service.handleServerReachability(offline: true);
      serverReturns();
      await h.settle();
      expect(h.loads, hasLength(loads));
    });
  });

  group('converting the next songs ahead of time', () {
    late _Harness h;

    setUp(() async {
      h = _Harness(root, quality: AudioQuality.medium);
      await h.container.read(streamingAudioQualityProvider.future);
      await h.container.read(preloadNextSongProvider.notifier).set(false);
      h.retryDelay = const Duration(milliseconds: 40);
    });
    tearDown(() => h.dispose());

    Future<void> settle() =>
        Future<void>.delayed(const Duration(milliseconds: 150));

    Future<void> start(List<Track> tracks) async {
      await h.service.playAll(tracks);
      h.states.add(PlayerState(true, ProcessingState.ready));
      await settle();
    }

    test('asks once, before the current song is buffered', () async {
      await start(const [_a, _b, _c, _d]);
      expect(h.api.prepared, ['medium:b,c']);

      h.buffered.add(const Duration(seconds: 5));
      h.buffered.add(const Duration(seconds: 6));
      await settle();
      expect(h.api.prepared, hasLength(1));
      expect(h.api.preloads, isEmpty);
    });

    test('skipping quickly asks only for where it ends', () async {
      await h.service.playAll(const [_a, _b, _c, _d]);
      h.states.add(PlayerState(true, ProcessingState.ready));
      await Future<void>.delayed(Duration.zero);
      await h.service.playNext();
      h.states.add(PlayerState(true, ProcessingState.ready));
      await settle();
      expect(h.api.prepared, ['medium:c,d']);
    });

    test('follows changes to the queue', () async {
      await start(const [_a, _b, _c]);
      await h.service.playNextInQueue(_d);
      await settle();
      expect(h.api.prepared, ['medium:b,c', 'medium:d,b']);
    });

    test('leaves out songs that are already on the device', () async {
      h.downloads['b'] = '/music/b.mp3';
      await start(const [_a, _b, _c]);
      expect(h.api.prepared, ['medium:c']);
    });

    test('never asks for the current song in a short queue', () async {
      await start(const [_a, _b]);
      expect(h.api.prepared, ['medium:b']);
    });

    test('stays quiet while one song repeats or the server is gone', () async {
      h.container
          .read(playerModeProvider.notifier)
          .restoreMode(PlayMode.single);
      await start(const [_a, _b, _c]);
      expect(h.api.prepared, isEmpty);

      h.container
          .read(playerModeProvider.notifier)
          .restoreMode(PlayMode.sequence);
      h.offline = true;
      h.buffered.add(const Duration(seconds: 5));
      await settle();
      expect(h.api.prepared, isEmpty);

      h.offline = false;
      h.service.handleServerReachability(offline: false);
      await settle();
      expect(h.api.prepared, ['medium:b,c']);
    });

    test('a server that cannot do it does not disturb playback', () async {
      h.api.prepareError = DioException(requestOptions: RequestOptions());
      await start(const [_a, _b, _c]);
      h.buffered.add(const Duration(seconds: 5));
      await settle();
      expect(h.api.prepared, hasLength(1));
      expect(h.failure, isNull);
    });
  });

  test('original quality needs no conversion', () async {
    await h.container.read(streamingAudioQualityProvider.future);
    await h.service.playAll(const [_a, _b, _c]);
    h.buffered.add(const Duration(seconds: 5));
    await h.settle();
    expect(h.api.prepared, isEmpty);
  });

  group('the next song', () {
    test('is stored once enough is buffered, then plays from disk', () async {
      await h.service.playAll(const [_a, _b]);
      h.buffered.add(const Duration(seconds: 10));
      await h.settle();
      expect(h.api.preloads, isEmpty);

      h.buffered.add(const Duration(seconds: 45));
      h.buffered.add(const Duration(seconds: 50));
      await h.until(() => h.api.preloads.isNotEmpty);
      await h.settle();
      expect(h.api.preloads, ['b']);

      await h.service.playNext();
      expect(h.current, 'b');
      expect(h.loads.last, startsWith('local:b~original~original~'));
      expect(h.service.audioRepresentation.value?.offline, isFalse);
    });

    test('makes way when the current song runs dry', () async {
      h.api.gate = Completer();
      await h.service.playAll(const [_a, _b]);
      h.buffered.add(const Duration(seconds: 45));
      await h.until(() => h.api.tokens.isNotEmpty);
      h.position = const Duration(seconds: 44);
      h.states.add(PlayerState(true, ProcessingState.buffering));
      await h.until(() => h.api.tokens.single.isCancelled);

      h.buffered.add(const Duration(seconds: 80));
      await h.settle();
      expect(h.api.preloads, hasLength(1));
      h.buffered.add(const Duration(seconds: 200));
      await h.until(() => h.api.preloads.length == 2);
      h.api.gate!.complete();
    });

    test('survives the buffering that every song starts with', () async {
      h.api.gate = Completer();
      await h.service.playAll(const [_a, _b]);
      h.buffered.add(const Duration(seconds: 200));
      await h.until(() => h.api.tokens.isNotEmpty);
      h.states.add(PlayerState(true, ProcessingState.buffering));
      h.states.add(PlayerState(true, ProcessingState.ready));
      await h.settle();
      expect(h.api.tokens.single.isCancelled, isFalse);
      h.api.gate!.complete();
    });

    test('is not stored when the user turned that off', () async {
      await h.container.read(preloadNextSongProvider.notifier).set(false);
      await h.service.playAll(const [_a, _b]);
      h.buffered.add(const Duration(seconds: 200));
      await h.settle();
      expect(h.api.preloads, isEmpty);
    });

    test('streams instead when the stored file is damaged', () async {
      await h.service.playAll(const [_a, _b]);
      h.buffered.add(const Duration(seconds: 200));
      await h.until(() => h.api.preloads.isNotEmpty);
      await h.settle();
      h.brokenFiles.add('b~original~original~unknown.mp3');
      await h.service.playNext();
      expect(h.loads.last, 'remote:b');
      expect(h.failure, isNull);
    });
  });

  test('without a server the queue moves on to a stored song', () async {
    final file = File('${root.path}/c.mp3')..writeAsBytesSync([1]);
    h.downloads['c'] = file.path;
    await h.service.playAll(const [_a, _b, _c]);
    h.offline = true;
    h.remoteFailures = 100;
    h.states.add(PlayerState(true, ProcessingState.completed));
    await h.until(() => h.loads.last == 'local:c.mp3');
    await h.settle();
    expect(h.current, 'c');
    expect(h.failure, isNull);
  });

  test('a position set for one song is not applied to another', () async {
    await h.service.playTrack(_a);
    h.position = const Duration(seconds: 90);
    h.remoteFailures = 100;
    h.drop();
    await h.until(() => h.failure != null);
    h.remoteFailures = 0;
    await h.service.playTrack(_b);
    expect(h.current, 'b');
    expect(h.seeks, isEmpty);
  });
}
