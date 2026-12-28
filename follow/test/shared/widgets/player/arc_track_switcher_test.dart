import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:follow/core/l10n/l10n.dart';
import 'package:follow/core/theme/app_theme.dart';
import 'package:follow/data/models/track.dart';
import 'package:follow/data/providers/audio_provider.dart';
import 'package:follow/shared/widgets/player/arc_progress_ring.dart';
import 'package:follow/shared/widgets/player/arc_track_switcher.dart';

final _tracks = [
  for (var i = 0; i < 8; i++)
    Track(id: 't$i', title: 'Song $i', durationSeconds: 180),
];

class _Log {
  final selected = <int>[];
  final previewed = <int>[];
  int toggles = 0;
}

Future<_Log> _pump(
  WidgetTester tester, {
  int current = 3,
  List<Track>? tracks,
  Size size = const Size(390, 500),
  bool reduceMotion = false,
  bool shown = true,
  _Log? log,
}) async {
  final result = log ?? _Log();
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.dark,
      locale: const Locale('en', 'US'),
      supportedLocales: const [Locale('en', 'US')],
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
      ],
      home: MediaQuery(
        data: MediaQueryData(disableAnimations: reduceMotion),
        child: Align(
          alignment: Alignment.topLeft,
          child: SizedBox.fromSize(
            size: size,
            child: shown
                ? ArcTrackSwitcher(
                    tracks: tracks ?? _tracks,
                    current: current,
                    isPlaying: false,
                    turns: kAlwaysDismissedAnimation,
                    onSelect: result.selected.add,
                    onPreview: result.previewed.add,
                    onTogglePlay: () => result.toggles++,
                  )
                : null,
          ),
        ),
      ),
    ),
  );
  return result;
}

/// A slow drag, so that letting go adds no flick.
Future<TestGesture> _slowDrag(WidgetTester tester, double dy) async {
  final gesture = await tester.startGesture(const Offset(30, 60));
  final step = dy / 20;
  // The first move only gets past the touch slop.
  await gesture.moveBy(Offset(0, dy.sign * 20));
  for (var i = 0; i < 20; i++) {
    await gesture.moveBy(
      Offset(0, step),
      timeStamp: Duration(milliseconds: 50 * (i + 1)),
    );
    await tester.pump(const Duration(milliseconds: 50));
  }
  await gesture.moveBy(
    Offset.zero,
    timeStamp: const Duration(milliseconds: 2000),
  );
  return gesture;
}

void main() {
  test('play order follows the shuffled order only while shuffling', () {
    List<int> order(PlayMode mode, List<int> shuffled) =>
        playOrderOf(queueLength: 3, mode: mode, shuffledIndices: shuffled);
    expect(order(PlayMode.shuffle, [2, 0, 1]), [2, 0, 1]);
    expect(order(PlayMode.sequence, [2, 0, 1]), [0, 1, 2]);
    expect(order(PlayMode.shuffle, [2, 0]), [0, 1, 2]);
    expect(order(PlayMode.shuffle, [2, 0, 7]), [0, 1, 2]);
  });

  test('covers sit on the curve and shrink away from the middle', () {
    final geometry = RecordStageGeometry(const Size(390, 500));
    expect(geometry.trackCenter(0), const Offset(110, 290));
    for (final distance in [-2.0, -0.5, 1.0, 2.5]) {
      expect(
        (geometry.trackCenter(distance) - geometry.center).distance,
        moreOrLessEquals(262),
      );
    }
    expect(geometry.trackSize(0), 84);
    expect(geometry.trackSize(1), 58);
    expect(geometry.trackSize(-2), 46);
  });

  test('a point on the progress curve maps back to its place in the song', () {
    final geometry = RecordStageGeometry(const Size(390, 500));
    for (final fraction in [0.0, 0.2, 0.5, 0.9, 1.0]) {
      expect(
        progressFractionAt(geometry, progressPoint(geometry, fraction)),
        moreOrLessEquals(fraction),
      );
    }
    expect(
      progressPoint(geometry, 0).dy,
      lessThan(progressPoint(geometry, 1).dy),
    );
  });

  testWidgets('dragging previews, and letting go plays the nearest track', (
    tester,
  ) async {
    final log = await _pump(tester);
    final gesture = await _slowDrag(tester, -84 * 1.8);
    expect(log.previewed.last, 5);
    expect(log.selected, isEmpty, reason: 'nothing plays before the release');

    await gesture.up(timeStamp: const Duration(milliseconds: 2100));
    await tester.pumpAndSettle();
    expect(log.selected, [5]);
    expect(
      tester.getCenter(find.byKey(const ValueKey('arc-track-5'))),
      const Offset(110, 290),
    );
  });

  testWidgets('dragging down goes back, and the ends hold', (tester) async {
    final log = await _pump(tester, current: 1);
    final gesture = await _slowDrag(tester, 84 * 5);
    await gesture.up(timeStamp: const Duration(milliseconds: 2100));
    await tester.pumpAndSettle();
    expect(log.selected, [0]);
  });

  testWidgets('a short drag returns to the playing track', (tester) async {
    final log = await _pump(tester);
    final gesture = await _slowDrag(tester, -15);
    await gesture.up(timeStamp: const Duration(milliseconds: 2100));
    await tester.pumpAndSettle();
    expect(log.selected, isEmpty);
    expect(
      tester.getCenter(find.byKey(const ValueKey('arc-track-3'))),
      const Offset(110, 290),
    );
  });

  testWidgets('a quick flick moves on by one', (tester) async {
    final log = await _pump(tester);
    final gesture = await tester.startGesture(const Offset(30, 200));
    for (var i = 1; i <= 4; i++) {
      await gesture.moveBy(
        const Offset(0, -9),
        timeStamp: Duration(milliseconds: 10 * i),
      );
    }
    await gesture.up(timeStamp: const Duration(milliseconds: 42));
    await tester.pumpAndSettle();
    expect(log.selected, [4]);
  });

  testWidgets('tapping a cover plays it once, even when tapped twice', (
    tester,
  ) async {
    final log = await _pump(tester);
    final cover = find.byKey(const ValueKey('arc-track-4'));
    await tester.tap(cover);
    await tester.pump(const Duration(milliseconds: 60));
    await tester.tap(cover);
    await tester.pump(const Duration(milliseconds: 60));
    expect(log.selected, isEmpty);
    await tester.pumpAndSettle();
    expect(log.selected, [4]);
  });

  testWidgets('a new pick replaces one that is still moving', (tester) async {
    final log = await _pump(tester);
    await tester.tap(find.byKey(const ValueKey('arc-track-4')));
    await tester.pump(const Duration(milliseconds: 60));
    await tester.tap(find.byKey(const ValueKey('arc-track-2')));
    await tester.pumpAndSettle();
    expect(log.selected, [2]);
  });

  testWidgets('a song chosen elsewhere overrules a pending pick', (
    tester,
  ) async {
    final log = await _pump(tester);
    await tester.tap(find.byKey(const ValueKey('arc-track-4')));
    await tester.pump(const Duration(milliseconds: 60));
    await _pump(tester, current: 2, log: log);
    await tester.pumpAndSettle();
    expect(log.selected, isEmpty);
    expect(
      tester.getCenter(find.byKey(const ValueKey('arc-track-2'))),
      const Offset(110, 290),
    );
  });

  testWidgets('leaving mid-move still plays the pick', (tester) async {
    final log = await _pump(tester);
    await tester.tap(find.byKey(const ValueKey('arc-track-4')));
    await tester.pump(const Duration(milliseconds: 60));
    await _pump(tester, shown: false, log: log);
    await tester.pump();
    expect(log.selected, [4]);
  });

  testWidgets('a changed queue resets the arc to the playing track', (
    tester,
  ) async {
    final log = await _pump(tester, current: 6);
    await _pump(tester, current: 1, tracks: _tracks.sublist(0, 2), log: log);
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(log.previewed.last, 1);
    expect(find.byKey(const ValueKey('arc-track-6')), findsNothing);
  });

  testWidgets('reduced motion jumps straight to the pick', (tester) async {
    final log = await _pump(tester, reduceMotion: true);
    await tester.tap(find.byKey(const ValueKey('arc-track-2')));
    await tester.pump();
    expect(log.selected, [2]);
    expect(tester.hasRunningAnimations, isFalse);
  });

  testWidgets('the record toggles playback', (tester) async {
    final log = await _pump(tester);
    await tester.tapAt(const Offset(340, 290));
    expect(log.toggles, 1);
  });

  testWidgets('covers have names and touch targets on a small stage', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await _pump(tester, size: const Size(320, 240));
    for (final (index, label) in [
      (3, 'Playing: Song 3'),
      (2, 'Play Song 2'),
      (4, 'Play Song 4'),
    ]) {
      final cover = find.byKey(ValueKey('arc-track-$index'));
      expect(tester.getSize(cover).shortestSide, greaterThanOrEqualTo(44));
      expect(find.bySemanticsLabel(label), findsOneWidget);
    }
    semantics.dispose();
  });
}
