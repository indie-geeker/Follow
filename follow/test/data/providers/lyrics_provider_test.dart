import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:follow/core/network/audio_quality.dart';
import 'package:follow/data/models/track.dart';
import 'package:follow/data/models/lyric_line.dart';
import 'package:follow/data/providers/audio_provider.dart';
import 'package:follow/data/providers/lyrics_provider.dart';
import 'package:follow/data/services/lyrics_service.dart';

class _CountingLyricsService extends LyricsService {
  _CountingLyricsService({this.lines = const [], this.shouldThrow = false});

  final List<LyricLine> lines;
  final bool shouldThrow;
  int fetchCalls = 0;

  @override
  Future<List<LyricLine>> fetchLyrics(String trackId) async {
    fetchCalls++;
    if (shouldThrow) throw StateError('offline');
    return lines;
  }
}

const _lyrics = [
  LyricLine(timestamp: Duration(seconds: 5), text: 'first'),
  LyricLine(timestamp: Duration(seconds: 10), text: 'duplicate-first'),
  LyricLine(timestamp: Duration(seconds: 10), text: 'duplicate-second'),
  LyricLine(timestamp: Duration(seconds: 10), text: 'duplicate-third'),
  LyricLine(timestamp: Duration(seconds: 20), text: 'later-first'),
  LyricLine(timestamp: Duration(seconds: 20), text: 'later-second'),
];

int _currentIndexAt(Duration position) {
  final container = ProviderContainer(
    overrides: [
      currentTrackLyricsProvider.overrideWithValue(const AsyncData(_lyrics)),
      playerPositionProvider.overrideWithValue(AsyncData(position)),
    ],
  );
  addTearDown(container.dispose);
  return container.read(currentLyricIndexProvider);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'parses saved timed lyrics for a downloaded track without a server request',
    () async {
      SharedPreferences.setMockInitialValues({
        'downloaded_tracks_metadata': jsonEncode({
          'cached': {
            'lyrics': {'format': 'synced', 'text': '[00:02.00]Offline line'},
          },
        }),
      });
      final container = ProviderContainer(
        overrides: [
          currentTrackProvider.overrideWithValue(
            const Track(id: 'cached', title: 'Offline', isDownloaded: true),
          ),
        ],
      );
      addTearDown(container.dispose);
      final lyrics = await container.read(currentTrackLyricsProvider.future);
      expect(lyrics.single.text, 'Offline line');
      expect(lyrics.single.timestamp, const Duration(seconds: 2));
    },
  );

  test(
    'does not double-fetch when audioRepresentation changes streaming quality, only on offline transition',
    () async {
      SharedPreferences.setMockInitialValues({});
      final lyricsService = _CountingLyricsService(
        lines: const [
          LyricLine(timestamp: Duration(seconds: 1), text: 'Online line'),
        ],
      );
      late AudioPlayerService audioService;
      final container = ProviderContainer(
        overrides: [
          lyricsServiceProvider.overrideWithValue(lyricsService),
          audioPlayerServiceProvider.overrideWith((ref) {
            audioService = AudioPlayerService(
              ref,
              sourceLoader: (_, _) async {},
              playbackStarter: () async {},
              seeker: (_) async {},
              stopper: () async {},
              playerDisposer: () async {},
              historyWriter: (_) async {},
            );
            ref.onDispose(audioService.dispose);
            return audioService;
          }),
          currentTrackProvider.overrideWithValue(
            const Track(
              id: 'stream-1',
              title: 'Stream Song',
              externalLyrics: true,
            ),
          ),
        ],
      );
      addTearDown(container.dispose);

      final sub = container.listen(currentTrackLyricsProvider, (_, _) {});
      addTearDown(sub.close);

      final initial = await container.read(currentTrackLyricsProvider.future);
      expect(initial.single.text, 'Online line');
      expect(lyricsService.fetchCalls, 1);

      // Track finishes loading as online stream (offline stays false) -> NO refetch!
      audioService.audioRepresentation.value = (
        trackId: 'stream-1',
        quality: AudioQuality.high,
        offline: false,
      );
      await Future<void>.delayed(Duration.zero);
      expect(lyricsService.fetchCalls, 1);

      // Switching streaming quality (high -> medium) -> NO refetch!
      audioService.audioRepresentation.value = (
        trackId: 'stream-1',
        quality: AudioQuality.medium,
        offline: false,
      );
      await Future<void>.delayed(Duration.zero);
      expect(lyricsService.fetchCalls, 1);

      // Transitioning to offline playback DOES invalidate and recompute.
      audioService.audioRepresentation.value = (
        trackId: 'stream-1',
        quality: AudioQuality.original,
        offline: true,
      );
      await container.read(currentTrackLyricsProvider.future);
      expect(lyricsService.fetchCalls, 2);
    },
  );

  test(
    'cached format=none does not permanently block fetching newly added sidecar lyrics when online',
    () async {
      SharedPreferences.setMockInitialValues({
        'downloaded_tracks_metadata': jsonEncode({
          'sidecar-track': {
            'lyrics': {'format': 'none', 'text': ''},
          },
        }),
      });
      final onlineService = _CountingLyricsService(
        lines: const [
          LyricLine(timestamp: Duration(seconds: 3), text: 'New sidecar'),
        ],
      );
      final container = ProviderContainer(
        overrides: [
          lyricsServiceProvider.overrideWithValue(onlineService),
          currentTrackProvider.overrideWithValue(
            const Track(
              id: 'sidecar-track',
              title: 'Downloaded Without Old Lyrics',
              isDownloaded: true,
            ),
          ),
        ],
      );
      addTearDown(container.dispose);

      final lyrics = await container.read(currentTrackLyricsProvider.future);
      expect(onlineService.fetchCalls, 1);
      expect(lyrics.single.text, 'New sidecar');

      // When offline, falls back cleanly to cached empty lyrics without throwing.
      final offlineContainer = ProviderContainer(
        overrides: [
          lyricsServiceProvider.overrideWithValue(
            _CountingLyricsService(shouldThrow: true),
          ),
          currentTrackProvider.overrideWithValue(
            const Track(
              id: 'sidecar-track',
              title: 'Downloaded Without Old Lyrics',
              isDownloaded: true,
            ),
          ),
        ],
      );
      addTearDown(offlineContainer.dispose);
      expect(
        await offlineContainer.read(currentTrackLyricsProvider.future),
        isEmpty,
      );
    },
  );

  test('uses the first lyric in the active duplicate timestamp group', () {
    expect(_currentIndexAt(const Duration(seconds: 10)), 1);
    expect(_currentIndexAt(const Duration(seconds: 15)), 1);
    expect(_currentIndexAt(const Duration(seconds: 20)), 4);
    expect(_currentIndexAt(const Duration(seconds: 25)), 4);
  });

  test('returns -1 during intro before the first lyric timestamp', () {
    expect(_currentIndexAt(Duration.zero), -1);
    expect(_currentIndexAt(const Duration(seconds: 2)), -1);
    expect(_currentIndexAt(const Duration(seconds: 5)), 0);
  });
}
