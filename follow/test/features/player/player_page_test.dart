import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:follow/core/l10n/l10n.dart';
import 'package:follow/core/theme/app_theme.dart';
import 'package:follow/data/models/lyric_line.dart';
import 'package:follow/data/models/track.dart';
import 'package:follow/data/providers/audio_provider.dart';
import 'package:follow/data/providers/download_provider.dart';
import 'package:follow/data/providers/lyrics_provider.dart';
import 'package:follow/data/providers/playlist_provider.dart';
import 'package:follow/features/player/player_page.dart';
import 'package:follow/shared/widgets/lyrics/arc_lyrics_view.dart';
import 'package:follow/shared/widgets/orbit/now_playing_ring.dart';
import 'package:follow/shared/widgets/orbit/queue_page.dart';
import 'package:follow/shared/widgets/player/arc_progress_ring.dart';
import 'package:follow/shared/widgets/player/arc_track_switcher.dart';
import 'package:follow/shared/widgets/player/orbit_player_controls.dart';
import 'package:follow/shared/widgets/player/player_volume_control.dart';
import 'package:follow/shared/widgets/player/playlist_gallery_drawer.dart';
import 'package:follow/shared/widgets/player/tonearm.dart';
import 'package:follow/shared/widgets/states/app_state_view.dart';

final _queue = [
  for (var i = 0; i < 5; i++)
    Track(
      id: 't$i',
      title: 'Song $i',
      durationSeconds: 180,
      artist: Artist(id: 'a$i', name: 'Artist $i'),
    ),
];

final _lyrics = [
  for (var i = 0; i < 12; i++)
    LyricLine(
      timestamp: Duration(seconds: i * 5),
      text: 'Line $i',
    ),
];

const _playlist = Playlist(id: 'p1', name: 'Driving Mix', trackCount: 5);

class _FakeAudio extends Fake implements AudioPlayerService {
  final calls = <String>[];
  ValueChanged<int>? onSelect;

  @override
  Future<void> seek(Duration position) async =>
      calls.add('seek ${position.inSeconds}');
  @override
  Future<void> play() async => calls.add('play');
  @override
  Future<void> pause() async => calls.add('pause');
  @override
  Future<void> playNext() async => calls.add('next');
  @override
  Future<void> playPrevious() async => calls.add('previous');
  @override
  Future<void> playTrack(Track track) async => calls.add('track ${track.id}');
  @override
  Future<void> playQueueItemAt(int index) async {
    calls.add('item $index');
    onSelect?.call(index);
  }

  @override
  Future<void> playPlaylist(
    String playlistId,
    List<Track> tracks, {
    int startIndex = 0,
  }) async => calls.add('playlist $playlistId');
}

class _Favorite extends IsFavorite {
  @override
  Future<bool> build(String? trackId) async => false;
  @override
  Future<void> toggle() async => state = AsyncData(!state.value!);
}

class _Playlists extends Playlists {
  @override
  Future<List<Playlist>> build() async => const [_playlist];
}

typedef _Harness = ({ProviderContainer container, _FakeAudio audio});

Future<_Harness> _pump(
  WidgetTester tester, {
  Size size = const Size(390, 844),
  EdgeInsets insets = const EdgeInsets.only(top: 47, bottom: 34),
  double textScale = 1,
  int index = 2,
  bool playing = false,
  bool hasTrack = true,
  List<Track>? queue,
  PlayMode mode = PlayMode.sequence,
  List<int> shuffled = const [],
  ThemeData? theme,
  Stream<Duration?>? positions,
  String? failure,
  List<LyricLine>? lyrics,
  int lyricIndex = 3,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  tester.view.padding = FakeViewPadding(
    top: insets.top,
    bottom: insets.bottom,
    left: insets.left,
    right: insets.right,
  );
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearAllTestValues);

  final audio = _FakeAudio();
  final container = ProviderContainer(
    overrides: [
      audioPlayerServiceProvider.overrideWithValue(audio),
      isPlayingProvider.overrideWithValue(AsyncData(playing)),
      isBufferingProvider.overrideWithValue(const AsyncData(false)),
      if (positions == null)
        playerPositionProvider.overrideWithValue(
          const AsyncData(Duration(seconds: 65)),
        )
      else
        playerPositionProvider.overrideWith((ref) => positions),
      playerBufferedPositionProvider.overrideWithValue(
        const AsyncData(Duration(seconds: 90)),
      ),
      playerDurationProvider.overrideWithValue(
        const AsyncData(Duration(seconds: 180)),
      ),
      playerVolumeProvider.overrideWithValue(const AsyncData(0.65)),
      isFavoriteProvider.overrideWith2((_) => _Favorite()),
      isTrackDownloadedProvider.overrideWith((ref, id) async => false),
      currentTrackLyricsProvider.overrideWithValue(
        AsyncData(lyrics ?? _lyrics),
      ),
      currentLyricIndexProvider.overrideWithValue(lyricIndex),
      playerModeProvider.overrideWithValue(mode),
      shuffledIndicesProvider.overrideWithValue(shuffled),
      playlistsProvider.overrideWith(_Playlists.new),
      playlistDetailProvider('p1').overrideWith(
        (ref) async =>
            PlaylistDetail(id: 'p1', name: 'Driving Mix', tracks: _queue),
      ),
      if (failure != null) playbackFailureProvider.overrideWithValue(failure),
    ],
  );
  addTearDown(container.dispose);
  final tracks = queue ?? _queue;
  void select(int i) {
    container.read(currentIndexProvider.notifier).setIndex(i);
    container.read(currentTrackProvider.notifier).setTrack(_queue[i]);
  }

  audio.onSelect = select;
  if (hasTrack) {
    container.read(playQueueProvider.notifier).setQueue(tracks);
    select(index);
  }

  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: theme ?? AppTheme.dark,
        locale: const Locale('en', 'US'),
        supportedLocales: const [Locale('en', 'US')],
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
        ],
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => Navigator.of(
              context,
            ).push(MaterialPageRoute<void>(builder: (_) => const PlayerPage())),
            child: const Text('Open'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Open'));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 500));
  return (container: container, audio: audio);
}

Future<void> _loadFont() async {
  final loader = FontLoader(AppTheme.fontFamily)
    ..addFont(rootBundle.load('assets/fonts/Jost.ttf'));
  await loader.load();
}

Future<void> _openLyrics(WidgetTester tester) async {
  await tester.tap(find.byKey(playerLyricsToggleKey));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
  expect(find.byType(ArcLyricsView), findsOneWidget);
  expect(find.byType(ArcTrackSwitcher), findsNothing);
}

void main() {
  // Real letter widths; the default test font is far wider.
  setUpAll(_loadFont);

  testWidgets('shows the song, its time and its neighbours on the arc', (
    tester,
  ) async {
    await _pump(tester);
    expect(find.text('Song 2'), findsOneWidget);
    expect(find.text('Artist 2'), findsOneWidget);
    expect(find.text('1:05 / 3:00'), findsOneWidget);
    for (var i = 0; i < 5; i++) {
      expect(find.byKey(ValueKey('arc-track-$i')), findsOneWidget);
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('dragging the arc renames the title and plays on release', (
    tester,
  ) async {
    final harness = await _pump(tester);
    final start = tester.getCenter(find.byKey(const ValueKey('arc-track-2')));
    final gesture = await tester.startGesture(start);
    for (var i = 0; i < 6; i++) {
      await gesture.moveBy(const Offset(0, -20));
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('Song 3'), findsOneWidget);
    expect(find.text('Artist 3'), findsOneWidget);
    expect(harness.audio.calls, isEmpty);
    await gesture.up();
    await tester.pumpAndSettle();
    expect(harness.audio.calls, ['item 3']);
    expect(find.text('Song 3'), findsOneWidget);
    expect(find.byType(PlayerPage), findsOneWidget);
  });

  testWidgets('shuffle puts the arc in shuffled order', (tester) async {
    final harness = await _pump(
      tester,
      mode: PlayMode.shuffle,
      shuffled: [4, 2, 0, 3, 1],
    );
    await tester.tap(find.byKey(const ValueKey('arc-track-2')));
    await tester.pumpAndSettle();
    expect(harness.audio.calls, ['item 0']);
    expect(find.text('Song 0'), findsOneWidget);
  });

  testWidgets('a track outside the queue stands alone', (tester) async {
    await _pump(tester, queue: const []);
    expect(find.text('Song 2'), findsOneWidget);
    expect(find.byKey(const ValueKey('arc-track-0')), findsOneWidget);
    expect(find.byKey(const ValueKey('arc-track-1')), findsNothing);
  });

  testWidgets('touching the progress curve seeks, not switches', (
    tester,
  ) async {
    final harness = await _pump(tester);
    final box = tester.getRect(find.byType(ArcProgressRing));
    final geometry = RecordStageGeometry(box.size);
    final gesture = await tester.startGesture(
      box.topLeft + progressPoint(geometry, 0.25),
    );
    await tester.pump();
    expect(find.text('0:45 / 3:00'), findsOneWidget);
    await gesture.moveTo(box.topLeft + progressPoint(geometry, 0.5));
    await tester.pump();
    expect(find.text('1:30 / 3:00'), findsOneWidget);
    expect(harness.audio.calls, isEmpty);
    await gesture.up();
    await tester.pumpAndSettle();
    expect(harness.audio.calls, ['seek 90']);
  });

  testWidgets('buttons drive playback', (tester) async {
    final harness = await _pump(tester);
    await tester.tap(find.byKey(playerPlayButtonKey));
    await tester.tap(find.byTooltip('Previous'));
    await tester.tap(find.byTooltip('Next'));
    expect(harness.audio.calls, ['play', 'previous', 'next']);
  });

  testWidgets('screen readers hear each button once', (tester) async {
    final semantics = tester.ensureSemantics();
    await _pump(tester);
    for (final label in [
      'Close',
      'More options',
      'Switch track',
      'Playback position',
      'Playing: Song 2',
      'Previous',
      'Next',
      'Current Play Queue',
      'Lyrics',
      'Song 2\nArtist 2\n1:05 / 3:00',
    ]) {
      expect(
        find.semantics.byPredicate(
          (node) => node.label == label || node.tooltip == label,
        ),
        findsOne,
        reason: label,
      );
    }
    for (final label in ['Previous', 'Next', 'Current Play Queue']) {
      expect(
        tester.getSemantics(find.bySemanticsLabel(label)).tooltip,
        isEmpty,
      );
    }
    semantics.dispose();
  });

  testWidgets('play button and record pause while playing', (tester) async {
    final harness = await _pump(tester, playing: true);
    await tester.tap(find.byKey(playerPlayButtonKey));
    final box = tester.getRect(find.byType(ArcTrackSwitcher));
    await tester.tapAt(
      box.topLeft + RecordStageGeometry(box.size).center - const Offset(40, 0),
    );
    expect(harness.audio.calls, ['pause', 'pause']);
  });

  testWidgets('lyrics open from the button and leave with system back', (
    tester,
  ) async {
    final harness = await _pump(tester);
    await _openLyrics(tester);
    await tester.tap(find.text('Line 4'));
    await tester.pumpAndSettle();
    expect(harness.audio.calls, ['seek 20']);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(ArcTrackSwitcher), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(PlayerPage), findsNothing);
  });

  testWidgets('the lyrics button shows the line being sung and the next', (
    tester,
  ) async {
    await _pump(tester);
    final button = find.byKey(playerLyricsToggleKey);
    Finder inButton(String text) =>
        find.descendant(of: button, matching: find.text(text));
    expect(inButton('Line 3'), findsOneWidget);
    expect(inButton('Line 4'), findsOneWidget);
    expect(inButton('Lyrics'), findsNothing);
    await _openLyrics(tester);
    await tester.pumpAndSettle();
    expect(inButton('Lyrics'), findsOneWidget);
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(inButton('Line 3'), findsOneWidget);
  });

  testWidgets('the first line waits in the lyrics button', (tester) async {
    await _pump(tester, lyricIndex: -1);
    expect(find.text('Line 0'), findsOneWidget);
    expect(find.text('Line 1'), findsOneWidget);
  });

  testWidgets('a long line takes both rows of the lyrics button', (
    tester,
  ) async {
    final long = 'All the words of a very long line ' * 4;
    await _pump(
      tester,
      textScale: 3,
      lyricIndex: 0,
      lyrics: [
        LyricLine(timestamp: Duration.zero, text: long),
        const LyricLine(timestamp: Duration(seconds: 5), text: 'Next'),
      ],
    );
    expect(find.text(long), findsOneWidget);
    expect(find.text('Next'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  for (final (name, lyrics, label) in const [
    ('no', <LyricLine>[], 'No lyrics available'),
    (
      'instrumental',
      [LyricLine(timestamp: Duration.zero, text: '', instrumental: true)],
      'Instrumental',
    ),
    (
      'untimed',
      [LyricLine(timestamp: Duration.zero, text: 'Words', plainText: true)],
      'Lyrics',
    ),
  ]) {
    testWidgets('$name lyrics leave a label on the button', (tester) async {
      await _pump(tester, lyrics: lyrics, lyricIndex: 0);
      expect(find.text(label), findsOneWidget);
    });
  }

  testWidgets('sideways swipes reach lyrics, the record and the queue', (
    tester,
  ) async {
    await _pump(tester);
    final title = find.text('Song 2');
    await tester.drag(title, const Offset(-120, 0));
    await tester.pumpAndSettle();
    expect(find.byType(ArcLyricsView), findsOneWidget);
    await tester.drag(find.byType(ArcLyricsView), const Offset(120, 0));
    await tester.pumpAndSettle();
    expect(find.byType(ArcTrackSwitcher), findsOneWidget);
    await tester.drag(find.text('Song 2'), const Offset(120, 0));
    await tester.pumpAndSettle();
    expect(find.byType(QueuePage), findsOneWidget);
  });

  testWidgets('the needle lies on the record only while it plays', (
    tester,
  ) async {
    bool onRecord() => tester.widget<Tonearm>(find.byType(Tonearm)).onRecord;
    await _pump(tester);
    expect(onRecord(), isFalse);
    await tester.pumpWidget(const SizedBox());
    await _pump(tester, playing: true);
    expect(onRecord(), isTrue);
  });

  for (final lyrics in [false, true]) {
    testWidgets(
      'the record goes to the queue and back${lyrics ? ' from the lyrics' : ''}',
      (tester) async {
        await _pump(tester, playing: true);
        if (lyrics) await _openLyrics(tester);
        Rect start() {
          if (lyrics) {
            return Rect.fromCircle(
              center: tester.getCenter(find.byType(NowPlayingRing)),
              radius: 29,
            );
          }
          final box = tester.getRect(find.byType(ArcTrackSwitcher));
          return RecordStageGeometry(box.size).discRect.shift(box.topLeft);
        }

        final from = start();
        await tester.tap(find.byTooltip('Current Play Queue'));
        await tester.pump();
        final record = find.byKey(queueRecordKey);
        expect(tester.getRect(record), rectMoreOrLessEquals(from));
        await tester.pump(const Duration(milliseconds: 60));
        final way = tester.getRect(record);
        expect(way.center.dy, isNot(moreOrLessEquals(from.center.dy)));
        await tester.pump(const Duration(milliseconds: 500));
        expect(
          tester.getRect(record),
          rectMoreOrLessEquals(const Rect.fromLTWH(77, 131, 236, 236)),
        );
        expect(find.byType(PlayerPage), findsOneWidget);

        await tester.binding.handlePopRoute();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 455));
        expect(tester.getRect(record), rectMoreOrLessEquals(from, epsilon: 1));
        await tester.pump(const Duration(milliseconds: 100));
        await tester.pump();
        expect(find.byType(QueuePage), findsNothing);
        expect(start(), from);
        if (!lyrics) {
          expect(tester.widget<Tonearm>(find.byType(Tonearm)).onRecord, isTrue);
        }
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final (size, top) in const [
    (Size(360, 640), 24.0),
    (Size(375, 667), 20.0),
    (Size(390, 844), 47.0),
    (Size(402, 874), 62.0),
    (Size(440, 956), 62.0),
    (Size(360, 880), 24.0),
  ]) {
    for (final lyrics in [false, true]) {
      testWidgets('the arm turns to the queue around the same pivot at '
          '${size.width.toInt()}x${size.height.toInt()}'
          '${lyrics ? ' from the lyrics' : ''}', (tester) async {
        await _pump(
          tester,
          size: size,
          insets: EdgeInsets.only(top: top, bottom: top > 24 ? 34 : 0),
          playing: true,
        );
        final place = tester.getRect(find.byType(Tonearm));
        if (lyrics) await _openLyrics(tester);
        await tester.tap(find.byTooltip('Current Play Queue'));
        await tester.pump();
        final arm = find.descendant(
          of: find.byType(QueuePage),
          matching: find.byType(Tonearm),
        );
        for (var i = 0; i < 6; i++) {
          expect(tester.getRect(arm), rectMoreOrLessEquals(place));
          await tester.pump(const Duration(milliseconds: 100));
        }

        final record = tester.getRect(find.byKey(queueRecordKey));
        final scale = place.width / 96;
        final pivot = place.topLeft + const Offset(72, 22) * scale;
        // One of the rings runs through the pivot, with even room inside it.
        final rings = lyrics
            ? find.byWidgetPredicate(
                (widget) =>
                    widget is CustomPaint &&
                    '${widget.painter.runtimeType}' == '_BackdropPainter',
              )
            : find.byKey(const ValueKey('record'));
        final reach = (pivot - record.center).distance;
        final center = record.center - tester.getTopLeft(rings);
        final drawn = <double>[];
        expect(
          rings,
          paints..everything((method, arguments) {
            if (method == #drawCircle) {
              expect(arguments[0], offsetMoreOrLessEquals(center));
              drawn.add(arguments[1] as double);
            }
            return true;
          }),
        );
        expect(drawn, [
          for (final radius in [
            (reach + 136) / 2,
            reach,
            reach * 330 / 262,
            reach * 410 / 262,
          ])
            moreOrLessEquals(radius, epsilon: 0.1),
        ]);
        final widget = tester.widget<Tonearm>(arm);
        Offset needle(double down) =>
            pivot +
            Offset.fromDirection(
                  Tonearm.needle.direction + widget.turnAt(down),
                  Tonearm.needle.distance,
                ) *
                scale;
        // The top edge of the sheet is an arc, 38 lower at the sides.
        double sheetAt(double x) {
          final side = (x - size.width / 2) / (size.width / 2);
          return top + 48 + 152 + 38 * side * side;
        }

        expect(widget.onRecord, isTrue);
        final onRecord = needle(1);
        expect((onRecord - record.center).distance, lessThan(118 * 0.85));
        expect(onRecord.dy, lessThan(sheetAt(onRecord.dx) - 12));
        final paused = needle(0);
        expect((paused - record.center).distance, greaterThan(136 + 20));
        expect(paused.dy, inExclusiveRange(top + 4, record.top));
        expect(paused.dx, greaterThan(72));
      });
    }
  }

  testWidgets('pulling the title down closes the player, a nudge does not', (
    tester,
  ) async {
    await _pump(tester);
    await tester.timedDrag(
      find.text('Song 2'),
      const Offset(0, 60),
      const Duration(seconds: 1),
    );
    await tester.pumpAndSettle();
    expect(find.byType(PlayerPage), findsOneWidget);
    await tester.drag(find.text('Song 2'), const Offset(0, 220));
    await tester.pumpAndSettle();
    expect(find.byType(PlayerPage), findsNothing);
  });

  testWidgets('volume and playlists stay reachable from the menu', (
    tester,
  ) async {
    final harness = await _pump(tester);
    await tester.tap(find.byKey(playerMoreKey));
    await tester.pumpAndSettle();
    expect(find.byType(PlayerVolumeControl), findsOneWidget);
    expect(find.text('Add to Playlist'), findsOneWidget);
    await tester.tap(find.text('Switch playlist'));
    await tester.pumpAndSettle();
    expect(find.byType(PlaylistGalleryDrawer), findsOneWidget);
    await tester.tap(find.byKey(playlistCenteredCardKey('p1')));
    await tester.pumpAndSettle();
    expect(harness.audio.calls, ['playlist p1']);
    expect(find.byType(PlaylistGalleryDrawer), findsNothing);
  });

  testWidgets('the heart toggles the favourite', (tester) async {
    await _pump(tester);
    expect(find.byIcon(Icons.favorite_border_rounded), findsOneWidget);
    await tester.tap(find.byKey(playerFavoriteKey));
    await tester.pump();
    expect(find.byIcon(Icons.favorite_rounded), findsOneWidget);
  });

  testWidgets('a playback failure offers a retry', (tester) async {
    final harness = await _pump(tester, failure: 'Server unreachable');
    expect(find.text('Server unreachable'), findsOneWidget);
    await tester.tap(find.text('Retry'));
    expect(harness.audio.calls, ['track t2']);
  });

  testWidgets('nothing playing has its own page', (tester) async {
    await _pump(tester, hasTrack: false);
    expect(find.byType(AppStateView), findsOneWidget);
  });

  testWidgets('position ticks leave the page itself alone', (tester) async {
    final positions = StreamController<Duration?>.broadcast();
    addTearDown(positions.close);
    await _pump(tester, positions: positions.stream);
    final rebuilt = <Type>[];
    final previous = debugOnRebuildDirtyWidget;
    debugOnRebuildDirtyWidget = (element, _) =>
        rebuilt.add(element.widget.runtimeType);
    positions.add(const Duration(seconds: 11));
    await tester.pump();
    await tester.pump();
    debugOnRebuildDirtyWidget = previous;
    expect(find.text('0:11 / 3:00'), findsOneWidget);
    expect(rebuilt, isNot(contains(PlayerPage)));
    expect(rebuilt, isNot(contains(ArcTrackSwitcher)));
  });

  for (final (name, size, insets, scale) in const [
    ('small phone', Size(320, 568), EdgeInsets.only(top: 20), 1.0),
    ('small phone, large text', Size(320, 568), EdgeInsets.only(top: 20), 2.0),
    ('phone, large text', Size(390, 844), EdgeInsets.only(top: 47), 3.0),
    (
      'landscape',
      Size(844, 390),
      EdgeInsets.only(left: 47, right: 47, bottom: 21),
      1.0,
    ),
    ('short landscape, large text', Size(568, 320), EdgeInsets.zero, 2.0),
    ('tablet', Size(768, 1024), EdgeInsets.only(top: 24), 1.0),
  ]) {
    testWidgets('fits a $name in both views', (tester) async {
      await _pump(tester, size: size, insets: insets, textScale: scale);
      expect(tester.takeException(), isNull);
      final screen = Offset.zero & size;
      for (final finder in [
        find.byKey(playerPlayButtonKey),
        find.byKey(playerLyricsToggleKey),
        find.byKey(playerMoreKey),
        find.byKey(const ValueKey('arc-track-2')),
        find.byTooltip('Current Play Queue'),
      ]) {
        final rect = tester.getRect(finder);
        expect(screen.contains(rect.topLeft), isTrue, reason: '$finder');
        expect(screen.contains(rect.bottomRight), isTrue, reason: '$finder');
        expect(rect.shortestSide, greaterThanOrEqualTo(44));
      }
      expect(
        tester.getSize(find.byType(ArcTrackSwitcher)).height,
        greaterThan(150),
      );
      await _openLyrics(tester);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('light mode renders both views', (tester) async {
    await _pump(tester, theme: AppTheme.light);
    await _openLyrics(tester);
    expect(tester.takeException(), isNull);
  });
}
