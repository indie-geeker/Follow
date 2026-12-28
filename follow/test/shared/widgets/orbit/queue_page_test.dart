import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:follow/core/l10n/l10n.dart';
import 'package:follow/core/theme/app_theme.dart';
import 'package:follow/core/theme/follow_theme_tokens.dart';
import 'package:follow/data/models/track.dart';
import 'package:follow/data/providers/audio_provider.dart';
import 'package:follow/data/providers/download_provider.dart';
import 'package:follow/shared/widgets/orbit/queue_page.dart';
import 'package:follow/shared/widgets/orbit/song_row.dart';
import 'package:follow/shared/widgets/play_queue_sheet.dart';

final _songs = [
  for (var i = 0; i < 30; i++)
    Track(
      id: 's$i',
      title: 'Song $i',
      durationSeconds: 180,
      artist: const Artist(id: 'ines', name: 'Ines Varga'),
    ),
];

class _Audio extends Fake implements AudioPlayerService {
  _Audio(this.container);
  final ProviderContainer container;
  final calls = <String>[];

  @override
  Future<void> play() async => calls.add('play');
  @override
  Future<void> pause() async => calls.add('pause');
  @override
  Future<void> applyPlayMode(PlayMode mode) async {}
  @override
  Future<void> playQueueItemAt(int index) async => calls.add('item $index');
  @override
  Future<void> removeQueueItemAt(int index) async {
    calls.add('remove $index');
    container.read(playQueueProvider.notifier).removeFromQueue(index);
  }

  @override
  Future<void> clearQueue() async {
    calls.add('clear');
    container.read(playQueueProvider.notifier).clearQueue();
    container.read(currentTrackProvider.notifier).setTrack(null);
  }
}

class _Favorite extends IsFavorite {
  @override
  Future<bool> build(String? trackId) async => false;
}

class _Mode extends PlayerMode {
  @override
  Future<void> setMode(PlayMode mode) async => state = mode;
  @override
  Future<void> nextMode() async {
    state = PlayMode.values[(state.index + 1) % PlayMode.values.length];
    if (state == PlayMode.shuffle) {
      ref.read(shuffledIndicesProvider.notifier).state = [
        for (var i = ref.read(playQueueProvider).length - 1; i >= 0; i--) i,
      ];
    }
  }
}

Future<_Audio> _pump(
  WidgetTester tester, {
  List<Track>? queue,
  Track? current,
  int index = 1,
  bool playing = true,
  Size size = const Size(390, 844),
  double textScale = 1,
  ThemeData? theme,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  tester.view.padding = const FakeViewPadding(top: 47, bottom: 34);
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearAllTestValues);
  late final _Audio audio;
  final container = ProviderContainer(
    overrides: [
      audioPlayerServiceProvider.overrideWith((ref) => audio),
      isPlayingProvider.overrideWithValue(AsyncData(playing)),
      isTrackDownloadedProvider.overrideWith((ref, id) async => false),
      isFavoriteProvider.overrideWith2((_) => _Favorite()),
      playerModeProvider.overrideWith(_Mode.new),
    ],
  );
  addTearDown(container.dispose);
  audio = _Audio(container);
  final tracks = queue ?? _songs;
  container.read(playQueueProvider.notifier).setQueue(tracks);
  container.read(currentIndexProvider.notifier).setIndex(index);
  container
      .read(currentTrackProvider.notifier)
      .setTrack(current ?? (tracks.isEmpty ? null : tracks[index]));
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: theme ?? AppTheme.dark,
        locale: const Locale('en', 'US'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showPlayQueue(context),
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Open'));
  // The record may turn forever, so this never settles.
  await _wait(tester);
  return audio;
}

Future<void> _wait(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _loadFont() async {
  final loader = FontLoader(AppTheme.fontFamily)
    ..addFont(rootBundle.load('assets/fonts/Jost.ttf'));
  await loader.load();
}

List<String> _titles(WidgetTester tester) => [
  for (final row in tester.widgetList<QueueSongRow>(find.byType(QueueSongRow)))
    row.track.title,
];

void main() {
  setUpAll(_loadFont);

  testWidgets(
    'covers the screen below the status bar, with the songs in order',
    (tester) async {
      await _pump(tester);
      expect(tester.getSize(find.byType(QueuePage)), const Size(390, 844));
      expect(tester.getTopLeft(find.byTooltip('Close')).dy, 47);
      expect(find.text('Queue 30'), findsOneWidget);
      expect(_titles(tester).take(3), ['Song 0', 'Song 1', 'Song 2']);
      // The lower half of the record is behind the songs.
      final record = tester.getRect(find.byKey(queueRecordKey));
      expect(
        tester.getTopLeft(find.text('Queue 30')).dy,
        lessThan(record.bottom),
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('opens at the song that is playing', (tester) async {
    await _pump(tester, index: 20);
    expect(_titles(tester), contains('Song 20'));
    final row = tester.getRect(find.widgetWithText(QueueSongRow, 'Song 20'));
    expect(row.top, lessThan(500));
    final title = tester.widget<Text>(find.text('Song 20'));
    expect(title.style?.color, FollowThemeTokens.dark.brandPrimary);
  });

  testWidgets('a tap plays that song, and does not restart the current one', (
    tester,
  ) async {
    final audio = await _pump(tester);
    await tester.tap(find.text('Song 1'));
    expect(audio.calls, isEmpty);
    await tester.tap(find.text('Song 3'));
    expect(audio.calls, ['item 3']);
  });

  testWidgets('the current song goes on from its row or its record', (
    tester,
  ) async {
    final audio = await _pump(tester, playing: false);
    await tester.tap(find.text('Song 1'));
    await tester.tapAt(
      tester.getRect(find.byKey(queueRecordKey)).topCenter +
          const Offset(0, 40),
    );
    expect(audio.calls, ['play', 'play']);
  });

  testWidgets('shuffle lists the songs in the order they will play', (
    tester,
  ) async {
    final audio = await _pump(tester, index: 25);
    await tester.tap(find.text('Sequential'));
    await _wait(tester);
    expect(find.text('Shuffle'), findsOneWidget);
    // Song 25 is the fifth from the end, so now the fifth from the start.
    expect(_titles(tester).take(4), [
      'Song 26',
      'Song 25',
      'Song 24',
      'Song 23',
    ]);
    await tester.tap(find.text('Song 23'));
    expect(audio.calls, ['item 23']);
  });

  testWidgets('swiping removes the right one of two equal songs', (
    tester,
  ) async {
    final audio = await _pump(
      tester,
      queue: [_songs[0], _songs[1], _songs[1], _songs[2]],
    );
    await tester.drag(find.text('Song 1').first, const Offset(-300, 0));
    await _wait(tester);
    expect(audio.calls, ['remove 1']);
    expect(_titles(tester), ['Song 0', 'Song 1', 'Song 2']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a long press offers to remove the song', (tester) async {
    final audio = await _pump(tester);
    await tester.longPress(find.text('Song 4'));
    await _wait(tester);
    await tester.tap(find.text('Remove from Queue'));
    await _wait(tester);
    expect(audio.calls, ['remove 4']);
    expect(find.text('Queue 29'), findsOneWidget);
  });

  testWidgets('clearing asks first, then closes the page', (tester) async {
    final audio = await _pump(tester);
    await tester.tap(find.text('Clear'));
    await _wait(tester);
    await tester.tap(find.text('Cancel'));
    await _wait(tester);
    expect(audio.calls, isEmpty);
    expect(find.byType(QueuePage), findsOneWidget);
    await tester.tap(find.text('Clear'));
    await _wait(tester);
    await tester.tap(find.widgetWithText(FilledButton, 'Clear'));
    await _wait(tester);
    expect(audio.calls, ['clear']);
    expect(find.byType(QueuePage), findsNothing);
  });

  testWidgets('a song without a queue stands alone', (tester) async {
    final audio = await _pump(tester, queue: const [], current: _songs[5]);
    expect(_titles(tester), ['Song 5']);
    await tester.drag(find.text('Song 5'), const Offset(-300, 0));
    await _wait(tester);
    expect(audio.calls, ['clear']);
    expect(find.text('Play Queue is Empty'), findsOneWidget);
  });

  testWidgets('pulling the page down closes it', (tester) async {
    await _pump(tester);
    await tester.fling(
      find.byKey(queueRecordKey),
      const Offset(0, 400),
      1500,
      warnIfMissed: false,
    );
    await _wait(tester);
    expect(find.byType(QueuePage), findsNothing);
  });

  testWidgets('a short pull lets the sheet rise again', (tester) async {
    await _pump(tester);
    final heading = find.text('Queue 30');
    final top = tester.getTopLeft(heading).dy;
    final gesture = await tester.startGesture(tester.getCenter(heading));
    await gesture.moveBy(const Offset(0, 30));
    await gesture.moveBy(const Offset(0, 50));
    await tester.pump(const Duration(seconds: 1));
    expect(tester.getTopLeft(heading).dy, greaterThan(top + 40));
    await gesture.up();
    await _wait(tester);
    expect(tester.getTopLeft(heading).dy, moreOrLessEquals(top));
  });

  testWidgets('a tap beside the record closes it, one on the sheet does not', (
    tester,
  ) async {
    await _pump(tester);
    await tester.tapAt(const Offset(195, 268));
    await _wait(tester);
    expect(find.byType(QueuePage), findsOneWidget);
    await tester.tapAt(const Offset(370, 130));
    await _wait(tester);
    expect(find.byType(QueuePage), findsNothing);
  });

  testWidgets('reads the page as buttons with their songs', (tester) async {
    final handle = tester.ensureSemantics();
    await _pump(tester);
    final labels = [
      for (final node in tester.semantics.simulatedAccessibilityTraversal())
        node.label,
    ];
    expect(
      labels,
      containsAllInOrder([
        'Queue 30',
        'Play Mode: Sequential',
        'Clear',
        'Play Song 0, Ines Varga, 3:00',
        'Playing: Song 1, Ines Varga, 3:00',
      ]),
    );
    expect(labels, contains('Pause'));
    handle.dispose();
  });

  testWidgets('wide screens keep the sheet', (tester) async {
    await _pump(tester, size: const Size(900, 700));
    expect(find.byType(PlayQueueSheet), findsOneWidget);
    expect(find.byType(QueuePage), findsNothing);
  });

  for (final (name, size, scale) in const [
    ('a small phone', Size(320, 568), 1.0),
    ('a phone on its side', Size(667, 375), 1.0),
    ('large text', Size(390, 844), 2.0),
  ]) {
    testWidgets('fits $name', (tester) async {
      await _pump(tester, size: size, textScale: scale, theme: AppTheme.light);
      expect(tester.takeException(), isNull);
      expect(_titles(tester), contains('Song 1'));
      expect(find.byKey(queueRecordKey), findsNothing);
    });
  }
}
