import 'dart:async';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:follow/data/models/lyric_line.dart';
import 'package:follow/data/models/track.dart';
import 'package:follow/data/providers/audio_provider.dart';
import 'package:follow/data/providers/lyrics_provider.dart';
import 'package:follow/core/theme/follow_theme_tokens.dart';
import 'package:follow/core/theme/player_palette.dart';
import 'package:follow/features/player/lyrics_overlay.dart';
import 'package:follow/shared/widgets/lyrics/interactive_lyrics_view.dart';
import 'package:follow/shared/widgets/lyrics/lyrics_failure_view.dart';
import 'package:follow/shared/widgets/loading/app_content_skeleton.dart';
import 'package:follow/shared/widgets/player_progress_bar.dart';
import 'package:follow/shared/widgets/player/player_aurora_background.dart';
import 'package:follow/shared/widgets/track_cover_image.dart';
import 'package:follow/shared/widgets/states/app_state_kind.dart';
import 'package:follow/shared/widgets/states/app_state_view.dart';
import 'package:follow/shared/widgets/surfaces/glass_panel.dart';

const _firstTrack = Track(
  id: 'track-1',
  title: 'First',
  durationSeconds: 180,
  artist: Artist(id: 'artist-1', name: 'Artist'),
);

const _secondTrack = Track(
  id: 'track-2',
  title: 'Second track',
  durationSeconds: 180,
  artist: Artist(id: 'artist-1', name: 'Artist'),
);

final _lyrics = List.generate(
  12,
  (index) => LyricLine(
    timestamp: Duration(seconds: index * 5),
    text: 'Player lyric $index',
  ),
);

class _FakeAudioPlayerService extends Fake implements AudioPlayerService {
  final seekCalls = <Duration>[];
  final selectedQueueIndices = <int>[];
  int nextCalls = 0;
  int previousCalls = 0;
  int playCalls = 0;
  int pauseCalls = 0;
  int? selectedQueueIndex;
  Completer<void>? pendingSelection;
  ValueChanged<int>? onQueueSelection;
  String? selectedPlaylistId;
  List<Track>? selectedPlaylistTracks;

  @override
  Future<void> seek(Duration position) async => seekCalls.add(position);

  @override
  Future<void> playNext() async => nextCalls++;

  @override
  Future<void> playPrevious() async => previousCalls++;

  @override
  Future<void> play() async => playCalls++;

  @override
  Future<void> pause() async => pauseCalls++;

  @override
  Future<void> setVolume(double volume) async {}

  @override
  Future<void> applyPlayMode(PlayMode mode) async {}

  @override
  Future<void> playQueueItemAt(int index) async {
    selectedQueueIndex = index;
    selectedQueueIndices.add(index);
    onQueueSelection?.call(index);
    await pendingSelection?.future;
  }

  @override
  Future<void> playPlaylist(
    String playlistId,
    List<Track> tracks, {
    int startIndex = 0,
  }) async {
    selectedPlaylistId = playlistId;
    selectedPlaylistTracks = tracks;
  }
}

class _FakeIsFavorite extends IsFavorite {
  @override
  Future<bool> build(String? trackId) async => false;
}

Future<({ProviderContainer container, _FakeAudioPlayerService audioService})>
_pumpLyricsOverlay(
  WidgetTester tester, {
  required AsyncValue<List<LyricLine>> lyrics,
  Size viewportSize = const Size(1280, 800),
  Stream<Duration?>? positionStream,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = viewportSize;
  addTearDown(tester.view.reset);

  final audioService = _FakeAudioPlayerService();
  final container = ProviderContainer(
    overrides: [
      audioPlayerServiceProvider.overrideWithValue(audioService),
      isPlayingProvider.overrideWithValue(const AsyncData(false)),
      if (positionStream == null)
        playerPositionProvider.overrideWithValue(
          const AsyncData(Duration(seconds: 10)),
        )
      else
        playerPositionProvider.overrideWith((ref) => positionStream),
      playerBufferedPositionProvider.overrideWithValue(
        const AsyncData(Duration(seconds: 90)),
      ),
      playerDurationProvider.overrideWithValue(
        const AsyncData(Duration(seconds: 180)),
      ),
      playerVolumeProvider.overrideWithValue(const AsyncData(0.65)),
      isFavoriteProvider.overrideWith2((_) => _FakeIsFavorite()),
      currentTrackLyricsProvider.overrideWithValue(lyrics),
      currentLyricIndexProvider.overrideWithValue(2),
    ],
  );
  addTearDown(container.dispose);
  container.read(currentTrackProvider.notifier).setTrack(_firstTrack);

  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        home: Scaffold(body: LyricsOverlay(onClose: () {})),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
  await tester.pump();
  return (container: container, audioService: audioService);
}

void main() {
  testWidgets('position ticks do not rebuild the complete lyrics overlay', (
    tester,
  ) async {
    final positions = StreamController<Duration?>.broadcast();
    addTearDown(positions.close);
    await _pumpLyricsOverlay(
      tester,
      lyrics: AsyncData(_lyrics),
      positionStream: positions.stream,
    );
    positions.add(const Duration(seconds: 10));
    await tester.pump();

    final rebuiltTypes = <Type>[];
    final previousRebuildCallback = debugOnRebuildDirtyWidget;
    addTearDown(() => debugOnRebuildDirtyWidget = previousRebuildCallback);
    debugOnRebuildDirtyWidget = (element, builtOnce) {
      rebuiltTypes.add(element.widget.runtimeType);
    };

    positions.add(const Duration(seconds: 11));
    await tester.pump();

    expect(rebuiltTypes, isNot(contains(LyricsOverlay)));
    expect(
      tester.widget<PlayerProgressBar>(find.byType(PlayerProgressBar)).position,
      const Duration(seconds: 11),
    );
    final bufferedFill = find.byKey(const ValueKey('player-buffered-fill'));
    expect(tester.widget<FractionallySizedBox>(bufferedFill).widthFactor, 0.5);
  });

  test('desktop overlay uses the shared interactive lyrics view', () {
    final source = File(
      'lib/features/player/lyrics_overlay.dart',
    ).readAsStringSync();

    expect(
      source,
      contains(
        "import 'package:follow/shared/widgets/lyrics/interactive_lyrics_view.dart';",
      ),
    );
    expect(source, contains('InteractiveLyricsView('));
    expect(source, contains('playbackPosition: position'));

    expect(source, isNot(contains('_lyricsScrollController')));
    expect(source, isNot(contains('currentLyricIdx * 48.0')));
  });

  testWidgets('desktop lyrics overlay owns one cover-adaptive glass scene', (
    tester,
  ) async {
    await _pumpLyricsOverlay(tester, lyrics: AsyncData(_lyrics));

    final expectedPalette = PlayerPalette.fallback(
      brightness: Brightness.light,
      tokens: FollowThemeTokens.light,
    );
    final backdrop = tester.widget<PlayerAuroraBackground>(
      find.byType(PlayerAuroraBackground),
    );
    expect(backdrop.track, _firstTrack);
    expect(backdrop.palette, expectedPalette);
    expect(find.byType(BackdropGroup), findsOneWidget);

    final contentGlass = tester.widget<GlassPanel>(
      find.byKey(const ValueKey('desktop-lyrics-content-glass')),
    );
    expect(contentGlass.tier, GlassTier.strong);
  });

  testWidgets('desktop LyricsOverlay renders the wide shared lyrics layout', (
    tester,
  ) async {
    await _pumpLyricsOverlay(tester, lyrics: AsyncData(_lyrics));

    expect(find.byType(InteractiveLyricsView), findsOneWidget);
    expect(
      tester
          .widget<InteractiveLyricsView>(find.byType(InteractiveLyricsView))
          .playbackPosition,
      const Duration(seconds: 10),
    );
    expect(
      find.byKey(const ValueKey('desktop-lyrics-track-1')),
      findsOneWidget,
    );
    expect(find.byType(TrackCoverImage), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('desktop LyricsOverlay renders the narrow shared lyrics layout', (
    tester,
  ) async {
    await _pumpLyricsOverlay(
      tester,
      lyrics: AsyncData(_lyrics),
      viewportSize: const Size(599, 800),
    );

    final cover = find.byType(TrackCoverImage);
    final lyrics = find.byType(InteractiveLyricsView);
    expect(
      tester.widget<InteractiveLyricsView>(lyrics).playbackPosition,
      const Duration(seconds: 10),
    );
    expect(lyrics, findsOneWidget);
    expect(
      find.byKey(const ValueKey('desktop-lyrics-track-1')),
      findsOneWidget,
    );
    expect(
      tester.getTopLeft(lyrics).dy,
      greaterThan(tester.getBottomLeft(cover).dy),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'desktop mouse wheel shows accessible center control and delegates seek',
    (tester) async {
      final harness = await _pumpLyricsOverlay(
        tester,
        lyrics: AsyncData(_lyrics),
      );
      final lyricsScrollable = find.descendant(
        of: find.byType(InteractiveLyricsView),
        matching: find.byType(Scrollable),
      );
      final scrollPosition = tester
          .state<ScrollableState>(lyricsScrollable)
          .position;
      final initialOffset = scrollPosition.pixels;

      await tester.sendEventToBinding(
        PointerScrollEvent(
          position: tester.getCenter(find.byKey(lyricsViewportKey)),
          scrollDelta: const Offset(0, 96),
        ),
      );
      await tester.pump();
      await tester.pump();

      expect(scrollPosition.pixels, greaterThan(initialOffset));
      expect(find.byKey(lyricsCenterPlayKey), findsOneWidget);
      expect(find.byTooltip('从此处播放'), findsOneWidget);
      expect(
        tester.getSize(find.byKey(lyricsCenterPlayKey)).shortestSide,
        greaterThanOrEqualTo(44),
      );

      expect(find.bySemanticsLabel('从此处播放：Player lyric 4'), findsOneWidget);
      expect(find.bySemanticsLabel('从此处播放：Player lyric 2'), findsNothing);

      await tester.tap(find.byKey(lyricsCenterPlayKey));
      await tester.pumpAndSettle();

      expect(harness.audioService.seekCalls, [const Duration(seconds: 20)]);
      expect(find.byKey(lyricsCenterPlayKey), findsNothing);
    },
  );

  testWidgets('desktop LyricsOverlay resets lyric browsing on track change', (
    tester,
  ) async {
    final harness = await _pumpLyricsOverlay(
      tester,
      lyrics: AsyncData(_lyrics),
    );

    await tester.sendEventToBinding(
      PointerScrollEvent(
        position: tester.getCenter(find.byKey(lyricsViewportKey)),
        scrollDelta: const Offset(0, 120),
      ),
    );
    await tester.pump();
    expect(find.byKey(lyricsCenterPlayKey), findsOneWidget);
    expect(
      find.byKey(const ValueKey('desktop-lyrics-track-1')),
      findsOneWidget,
    );

    harness.container
        .read(currentTrackProvider.notifier)
        .setTrack(_secondTrack);
    await tester.pump();
    await tester.pump();

    expect(find.byKey(lyricsCenterPlayKey), findsNothing);
    expect(
      find.byKey(const ValueKey('desktop-lyrics-track-2')),
      findsOneWidget,
    );
  });

  testWidgets('desktop LyricsOverlay renders the shared lyrics loading state', (
    tester,
  ) async {
    await _pumpLyricsOverlay(
      tester,
      lyrics: const AsyncLoading<List<LyricLine>>(),
    );

    expect(find.byType(AppContentSkeleton), findsOneWidget);
    expect(find.byKey(lyricsCenterPlayKey), findsNothing);
  });

  testWidgets('desktop LyricsOverlay renders the shared empty lyrics state', (
    tester,
  ) async {
    await _pumpLyricsOverlay(tester, lyrics: const AsyncData(<LyricLine>[]));

    expect(
      tester.widget<AppStateView>(find.byType(AppStateView)).kind,
      AppStateKind.noLyrics,
    );
    expect(find.byKey(lyricsCenterPlayKey), findsNothing);
  });

  testWidgets('desktop LyricsOverlay renders the shared lyrics error state', (
    tester,
  ) async {
    await _pumpLyricsOverlay(
      tester,
      lyrics: AsyncError<List<LyricLine>>(
        StateError('failed'),
        StackTrace.empty,
      ),
    );

    expect(find.byType(LyricsFailureView), findsOneWidget);
    expect(find.byKey(lyricsCenterPlayKey), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
