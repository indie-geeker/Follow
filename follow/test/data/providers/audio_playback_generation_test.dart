import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:follow/data/models/track.dart';
import 'package:follow/data/providers/audio_provider.dart';
import 'package:follow/data/providers/history_provider.dart';
import 'package:follow/data/services/auth/secure_token_store.dart';

const _trackA = Track(id: 'track-a', title: 'Track A');
const _trackB = Track(id: 'track-b', title: 'Track B');
const _trackC = Track(id: 'track-c', title: 'Track C');

class _PlaybackHarness {
  _PlaybackHarness({
    Future<AuthTokenPair?> Function(int call)? readTokens,
    Future<void> Function(Track track, AuthTokenPair? tokens)? loadSource,
    Future<void> Function(int call, String? sourceId)? startPlayback,
    Future<void> Function(Duration position)? seek,
    Future<void> Function()? stop,
    Future<void> Function()? disposePlayer,
    Future<void> Function(String trackId)? writeHistory,
    Stream<PlayerState>? playerStateStream,
    PlayMode? playMode,
  }) {
    late final Provider<AudioPlayerService> serviceProvider;
    serviceProvider = Provider<AudioPlayerService>((ref) {
      late final AudioPlayerService service;
      service = AudioPlayerService(
        ref,
        tokenReader: () {
          tokenReadCount++;
          return readTokens?.call(tokenReadCount) ??
              Future<AuthTokenPair?>.value();
        },
        sourceLoader: (track, tokens) async {
          sourceEvents.add('start:${track.id}');
          await loadSource?.call(track, tokens);
          loadedSourceId = track.id;
          sourceEvents.add('end:${track.id}');
        },
        playbackStarter: () {
          playbackStartCount++;
          playbackSources.add(loadedSourceId);
          return startPlayback?.call(playbackStartCount, loadedSourceId) ??
              Future<void>.value();
        },
        seeker: (position) {
          seekPositions.add(position);
          return seek?.call(position) ?? Future<void>.value();
        },
        stopper: () async {
          stopCount++;
          await stop?.call();
          loadedSourceId = null;
          sourceEvents.add('stop');
        },
        playerDisposer: () async {
          disposeCount++;
          sourceEvents.add('dispose');
          try {
            await disposePlayer?.call();
          } finally {
            await service.player.dispose();
          }
        },
        historyWriter: (trackId) async {
          historyWrites.add(trackId);
          await writeHistory?.call(trackId);
        },
        errorObserver: (error, _) => reportedErrors.add(error),
        playerStateStream: playerStateStream ?? playerStates.stream,
      );
      ref.onDispose(service.dispose);
      return service;
    });

    container = ProviderContainer(
      overrides: [
        if (playMode != null) playerModeProvider.overrideWithValue(playMode),
        historyProvider.overrideWith((ref) async {
          historyBuildCount++;
          return const <Track>[];
        }),
      ],
    );
    historySubscription = container.listen(
      historyProvider,
      (_, _) {},
      fireImmediately: true,
    );
    service = container.read(serviceProvider);
  }

  late final ProviderContainer container;
  late final AudioPlayerService service;
  late final ProviderSubscription<AsyncValue<List<Track>>> historySubscription;
  final playerStates = StreamController<PlayerState>.broadcast(sync: true);
  final sourceEvents = <String>[];
  final playbackSources = <String?>[];
  final seekPositions = <Duration>[];
  final historyWrites = <String>[];
  final reportedErrors = <Object>[];
  int tokenReadCount = 0;
  int playbackStartCount = 0;
  int stopCount = 0;
  int disposeCount = 0;
  int historyBuildCount = 0;
  String? loadedSourceId;

  Future<void> dispose() async {
    historySubscription.close();
    container.dispose();
    await _flushAsync();
    await playerStates.close();
  }
}

Future<void> _flushAsync([int turns = 4]) async {
  for (var i = 0; i < turns; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'rapid requests commit source, playback, and history only for latest',
    () async {
      final tokenGates = <Completer<AuthTokenPair?>>[];
      final harness = _PlaybackHarness(
        readTokens: (_) {
          final gate = Completer<AuthTokenPair?>();
          tokenGates.add(gate);
          return gate.future;
        },
      );
      addTearDown(harness.dispose);
      await _flushAsync();
      final initialHistoryBuilds = harness.historyBuildCount;

      final stale = harness.service.playTrack(_trackB);
      final latest = harness.service.playTrack(_trackC);

      expect(harness.container.read(currentTrackProvider), _trackC);
      tokenGates[1].complete(null);
      await latest;
      tokenGates[0].complete(null);
      await stale;
      await _flushAsync();

      expect(harness.loadedSourceId, _trackC.id);
      expect(harness.sourceEvents, ['start:track-c', 'end:track-c']);
      expect(harness.playbackSources, [_trackC.id]);
      expect(harness.historyWrites, [_trackC.id]);
      expect(harness.historyBuildCount, initialHistoryBuilds + 1);
      expect(harness.container.read(currentTrackProvider), _trackC);
      expect(harness.container.read(playbackFailureProvider), isNull);
    },
  );

  test(
    'new source waits for stale source mutation and finishes last',
    () async {
      final staleLoad = Completer<void>();
      final latestLoad = Completer<void>();
      final staleStarted = Completer<void>();
      final latestStarted = Completer<void>();
      final harness = _PlaybackHarness(
        loadSource: (track, _) async {
          if (track == _trackB) {
            staleStarted.complete();
            await staleLoad.future;
          } else {
            latestStarted.complete();
            await latestLoad.future;
          }
        },
      );
      addTearDown(harness.dispose);

      final stale = harness.service.playTrack(_trackB);
      await staleStarted.future;
      final latest = harness.service.playTrack(_trackC);
      await _flushAsync();

      expect(harness.container.read(currentTrackProvider), _trackC);
      expect(latestStarted.isCompleted, isFalse);
      expect(harness.sourceEvents, ['start:track-b']);

      staleLoad.complete();
      await latestStarted.future;
      expect(harness.sourceEvents, [
        'start:track-b',
        'end:track-b',
        'start:track-c',
      ]);

      latestLoad.complete();
      await Future.wait([stale, latest]);
      await _flushAsync();

      expect(harness.loadedSourceId, _trackC.id);
      expect(harness.playbackSources, [_trackC.id]);
      expect(harness.historyWrites, [_trackC.id]);
    },
  );

  test(
    'stale token failure cannot clear or report over latest intent',
    () async {
      final staleToken = Completer<AuthTokenPair?>();
      final harness = _PlaybackHarness(
        readTokens: (call) =>
            call == 1 ? staleToken.future : Future<AuthTokenPair?>.value(),
      );
      addTearDown(harness.dispose);

      final stale = harness.service.playTrack(_trackB);
      await harness.service.playTrack(_trackC);
      staleToken.completeError(StateError('stale token'));
      await stale;
      await _flushAsync();

      expect(harness.container.read(currentTrackProvider), _trackC);
      expect(harness.container.read(playbackFailureProvider), isNull);
      expect(harness.reportedErrors, isEmpty);
      expect(harness.loadedSourceId, _trackC.id);
      expect(harness.historyWrites, [_trackC.id]);
    },
  );

  test('stale source failure does not poison the serial source lane', () async {
    final staleLoad = Completer<void>();
    final staleStarted = Completer<void>();
    final harness = _PlaybackHarness(
      loadSource: (track, _) async {
        if (track == _trackB) {
          staleStarted.complete();
          await staleLoad.future;
        }
      },
    );
    addTearDown(harness.dispose);

    final stale = harness.service.playTrack(_trackB);
    await staleStarted.future;
    final latest = harness.service.playTrack(_trackC);
    staleLoad.completeError(StateError('stale source'));
    await Future.wait([stale, latest]);
    await _flushAsync();

    expect(harness.container.read(currentTrackProvider), _trackC);
    expect(harness.container.read(playbackFailureProvider), isNull);
    expect(harness.reportedErrors, isEmpty);
    expect(harness.loadedSourceId, _trackC.id);
    expect(harness.playbackSources, [_trackC.id]);
    expect(harness.historyWrites, [_trackC.id]);
  });

  test('deferred stale play failure cannot clear the newer track', () async {
    final stalePlayback = Completer<void>();
    final harness = _PlaybackHarness(
      startPlayback: (call, _) =>
          call == 1 ? stalePlayback.future : Future<void>.value(),
    );
    addTearDown(harness.dispose);

    await harness.service.playTrack(_trackB);
    await harness.service.playTrack(_trackC);
    stalePlayback.completeError(StateError('stale playback'));
    await _flushAsync();

    expect(harness.container.read(currentTrackProvider), _trackC);
    expect(harness.container.read(playbackFailureProvider), isNull);
    expect(harness.reportedErrors, isEmpty);
    expect(harness.loadedSourceId, _trackC.id);
  });

  test(
    'history starts only after the latest source reaches play commit',
    () async {
      final staleLoad = Completer<void>();
      final latestLoad = Completer<void>();
      final staleStarted = Completer<void>();
      final latestStarted = Completer<void>();
      final harness = _PlaybackHarness(
        loadSource: (track, _) async {
          if (track == _trackB) {
            staleStarted.complete();
            await staleLoad.future;
          } else {
            latestStarted.complete();
            await latestLoad.future;
          }
        },
      );
      addTearDown(harness.dispose);

      final stale = harness.service.playTrack(_trackB);
      await staleStarted.future;
      final latest = harness.service.playTrack(_trackC);
      staleLoad.complete();
      await latestStarted.future;

      expect(harness.historyWrites, isEmpty);
      expect(harness.playbackSources, isEmpty);

      latestLoad.complete();
      await Future.wait([stale, latest]);
      await _flushAsync();

      expect(harness.playbackSources, [_trackC.id]);
      expect(harness.historyWrites, [_trackC.id]);
    },
  );

  test('single-mode natural completion restart can be superseded after seek', () async {
    final seekGate = Completer<void>();
    final seekStarted = Completer<void>();
    final harness = _PlaybackHarness(
      playMode: PlayMode.single,
      seek: (_) {
        seekStarted.complete();
        return seekGate.future;
      },
    );
    addTearDown(harness.dispose);
    harness.container.read(playQueueProvider.notifier).setQueue(const [
      _trackA,
      _trackB,
    ]);
    harness.container.read(currentIndexProvider.notifier).setIndex(0);
    await harness.service.playTrack(_trackA);

    harness.playerStates.add(PlayerState(false, ProcessingState.completed));
    await seekStarted.future;
    final latest = harness.service.playTrack(_trackB);
    seekGate.complete();
    await latest;
    await _flushAsync();

    expect(harness.seekPositions, [Duration.zero]);
    expect(harness.loadedSourceId, _trackB.id);
    expect(harness.playbackSources, [_trackA.id, _trackB.id]);
    expect(harness.historyWrites, [_trackA.id, _trackB.id]);
    expect(harness.container.read(currentTrackProvider), _trackB);
  });

  test('single-mode manual next and previous skip to adjacent tracks while natural completion loops', () async {
    final harness = _PlaybackHarness(playMode: PlayMode.single);
    addTearDown(harness.dispose);
    harness.container.read(playQueueProvider.notifier).setQueue(const [
      _trackA,
      _trackB,
      _trackC,
    ]);
    harness.container.read(currentIndexProvider.notifier).setIndex(0);
    await harness.service.playTrack(_trackA);

    // Natural completion in PlayMode.single loops the current track.
    harness.playerStates.add(PlayerState(false, ProcessingState.completed));
    await _flushAsync();
    expect(harness.seekPositions, [Duration.zero]);
    expect(harness.container.read(currentIndexProvider), 0);
    expect(harness.container.read(currentTrackProvider), _trackA);

    // Manual playNext skips to track B.
    await harness.service.playNext();
    expect(harness.container.read(currentIndexProvider), 1);
    expect(harness.container.read(currentTrackProvider), _trackB);

    // Manual playPrevious skips back to track A.
    await harness.service.playPrevious();
    expect(harness.container.read(currentIndexProvider), 0);
    expect(harness.container.read(currentTrackProvider), _trackA);
  });

  test('playback failure preserves currentTrack so player can offer retry', () async {
    final harness = _PlaybackHarness(
      loadSource: (_, _) async {
        throw StateError('network dropped');
      },
    );
    addTearDown(harness.dispose);

    await harness.service.playTrack(_trackA);
    await _flushAsync();

    expect(harness.container.read(currentTrackProvider), _trackA);
    expect(harness.container.read(playbackFailureProvider), isNotNull);
    expect(harness.reportedErrors, hasLength(1));
  });

  test(
    'clearQueue invalidates pending playback and stops after its source',
    () async {
      final sourceGate = Completer<void>();
      final sourceStarted = Completer<void>();
      final harness = _PlaybackHarness(
        loadSource: (track, _) async {
          sourceStarted.complete();
          await sourceGate.future;
        },
      );
      addTearDown(harness.dispose);
      harness.container.read(playQueueProvider.notifier).setQueue(const [
        _trackB,
      ]);

      final pending = harness.service.playTrack(_trackB);
      await sourceStarted.future;
      final clearing = harness.service.clearQueue();
      await _flushAsync();
      expect(harness.stopCount, 0);

      sourceGate.complete();
      await Future.wait([pending, clearing]);
      await _flushAsync();

      expect(harness.sourceEvents, ['start:track-b', 'end:track-b', 'stop']);
      expect(harness.loadedSourceId, isNull);
      expect(harness.playbackSources, isEmpty);
      expect(harness.historyWrites, isEmpty);
      expect(harness.container.read(playQueueProvider), isEmpty);
      expect(harness.container.read(currentTrackProvider), isNull);
      expect(harness.container.read(playbackFailureProvider), isNull);
    },
  );

  test(
    'old completion event cannot navigate after a newer source intent',
    () async {
      final latestToken = Completer<AuthTokenPair?>();
      final harness = _PlaybackHarness(
        readTokens: (call) =>
            call == 2 ? latestToken.future : Future<AuthTokenPair?>.value(),
      );
      addTearDown(harness.dispose);
      harness.container.read(playQueueProvider.notifier).setQueue(const [
        _trackA,
        _trackB,
      ]);
      harness.container.read(currentIndexProvider.notifier).setIndex(0);

      await harness.service.playTrack(_trackA);
      final latest = harness.service.playQueueItemAt(1);
      expect(harness.container.read(currentTrackProvider), _trackB);
      expect(harness.container.read(currentIndexProvider), 1);

      harness.playerStates.add(PlayerState(false, ProcessingState.completed));
      await _flushAsync();

      expect(harness.tokenReadCount, 2);
      expect(harness.container.read(currentTrackProvider), _trackB);
      expect(harness.container.read(currentIndexProvider), 1);

      latestToken.complete(null);
      await latest;
      await _flushAsync();

      expect(harness.loadedSourceId, _trackB.id);
      expect(harness.playbackSources, [_trackA.id, _trackB.id]);
      expect(harness.historyWrites, [_trackA.id, _trackB.id]);
    },
  );

  test(
    'dispose waits for a pending source and invalidates its callbacks',
    () async {
      final sourceGate = Completer<void>();
      final sourceStarted = Completer<void>();
      final disposeStarted = Completer<void>();
      final harness = _PlaybackHarness(
        loadSource: (_, _) async {
          sourceStarted.complete();
          await sourceGate.future;
        },
        disposePlayer: () async {
          disposeStarted.complete();
        },
      );
      addTearDown(harness.dispose);

      final pending = harness.service.playTrack(_trackB);
      await sourceStarted.future;

      harness.service.dispose();
      harness.container.read(currentTrackProvider.notifier).setTrack(_trackC);
      await _flushAsync();

      expect(disposeStarted.isCompleted, isFalse);
      expect(harness.sourceEvents, ['start:track-b']);

      sourceGate.complete();
      await pending;
      await disposeStarted.future;
      await _flushAsync();

      expect(harness.sourceEvents, ['start:track-b', 'end:track-b', 'dispose']);
      expect(harness.disposeCount, 1);
      expect(harness.playbackSources, isEmpty);
      expect(harness.historyWrites, isEmpty);
      expect(harness.container.read(currentTrackProvider), _trackC);
      expect(harness.container.read(playbackFailureProvider), isNull);
    },
  );

  test('a failed pending source cannot prevent queued disposal', () async {
    final sourceGate = Completer<void>();
    final sourceStarted = Completer<void>();
    final disposeStarted = Completer<void>();
    final harness = _PlaybackHarness(
      loadSource: (_, _) async {
        sourceStarted.complete();
        await sourceGate.future;
      },
      disposePlayer: () async {
        disposeStarted.complete();
      },
    );
    addTearDown(harness.dispose);

    final pending = harness.service.playTrack(_trackB);
    await sourceStarted.future;

    harness.service.dispose();
    harness.container.read(currentTrackProvider.notifier).setTrack(_trackC);
    sourceGate.completeError(StateError('source failed during dispose'));

    await pending;
    await disposeStarted.future;
    await _flushAsync();

    expect(harness.sourceEvents, ['start:track-b', 'dispose']);
    expect(harness.disposeCount, 1);
    expect(harness.playbackSources, isEmpty);
    expect(harness.historyWrites, isEmpty);
    expect(harness.reportedErrors, isEmpty);
    expect(harness.container.read(currentTrackProvider), _trackC);
    expect(harness.container.read(playbackFailureProvider), isNull);
  });

  test(
    'dispose observes state subscription cancellation failure without blocking',
    () async {
      final cancelGate = Completer<void>();
      var cancelCalls = 0;
      final stateController = StreamController<PlayerState>(
        onCancel: () {
          cancelCalls++;
          return cancelGate.future;
        },
      );
      addTearDown(stateController.close);
      final disposeStarted = Completer<void>();
      final harness = _PlaybackHarness(
        playerStateStream: stateController.stream,
        disposePlayer: () async {
          disposeStarted.complete();
        },
      );
      addTearDown(harness.dispose);
      harness.container.read(currentTrackProvider.notifier).setTrack(_trackB);

      harness.service.dispose();
      harness.service.dispose();
      await disposeStarted.future;

      expect(cancelCalls, 1);
      expect(harness.disposeCount, 1);
      expect(cancelGate.isCompleted, isFalse);

      final cancelError = StateError('player state cancellation failed');
      cancelGate.completeError(cancelError, StackTrace.current);
      await _flushAsync();

      expect(harness.reportedErrors, [same(cancelError)]);
      expect(harness.container.read(currentTrackProvider), _trackB);
      expect(harness.container.read(playbackFailureProvider), isNull);
      expect(harness.disposeCount, 1);
    },
  );

  test(
    'load failure stops previously loaded track and subsequent play retries current track',
    () async {
      var failTrackB = true;
      final harness = _PlaybackHarness(
        loadSource: (track, _) async {
          if (track == _trackB && failTrackB) {
            throw StateError('track-b load failed');
          }
        },
      );
      addTearDown(harness.dispose);

      await harness.service.playTrack(_trackA);
      await _flushAsync();
      expect(harness.loadedSourceId, _trackA.id);
      expect(harness.stopCount, 0);

      // Switching to Track B fails -> stops stale Track A instead of letting it keep playing.
      await harness.service.playTrack(_trackB);
      await _flushAsync();
      expect(harness.stopCount, 1);
      expect(harness.loadedSourceId, isNull);
      expect(harness.container.read(currentTrackProvider), _trackB);
      expect(harness.container.read(playbackFailureProvider), isNotNull);

      // Pressing play now retries loading Track B instead of resuming stale Track A.
      failTrackB = false;
      await harness.service.play();
      await _flushAsync();
      expect(harness.loadedSourceId, _trackB.id);
      expect(harness.playbackSources.last, _trackB.id);
      expect(harness.container.read(playbackFailureProvider), isNull);
    },
  );

  test(
    'all-missing playPlaylist preserves currentPlaylistId and reports missing-source error',
    () async {
      final harness = _PlaybackHarness();
      addTearDown(harness.dispose);
      harness.container
          .read(currentPlaylistIdProvider.notifier)
          .setPlaylistId('existing-playlist');

      final missingTracks = [
        Track(
          id: 'm1',
          title: 'Missing 1',
          missingSince: DateTime.utc(2026, 1, 1),
        ),
        Track(
          id: 'm2',
          title: 'Missing 2',
          missingSince: DateTime.utc(2026, 1, 1),
        ),
      ];
      await harness.service.playPlaylist('missing-playlist', missingTracks);

      expect(
        harness.container.read(currentPlaylistIdProvider),
        'existing-playlist',
      );
      expect(
        harness.container.read(playbackFailureProvider),
        '此歌曲源文件已缺失，无法播放',
      );
    },
  );

  test(
    'natural completion auto-skips a runtime 404 track to the next playable track',
    () async {
      final harness = _PlaybackHarness(
        loadSource: (track, _) async {
          if (track == _trackB) {
            throw PlayerException(404, 'Not Found', null);
          }
        },
      );
      addTearDown(harness.dispose);
      harness.container.read(playQueueProvider.notifier).setQueue(const [
        _trackA,
        _trackB,
        _trackC,
      ]);
      harness.container.read(currentIndexProvider.notifier).setIndex(0);
      await harness.service.playTrack(_trackA);
      await _flushAsync();

      harness.playerStates.add(PlayerState(false, ProcessingState.completed));
      await _flushAsync(10);

      expect(harness.container.read(currentTrackProvider), _trackC);
      expect(harness.container.read(currentIndexProvider), 2);
      expect(harness.loadedSourceId, _trackC.id);
      expect(harness.container.read(playbackFailureProvider), isNull);
    },
  );
}
