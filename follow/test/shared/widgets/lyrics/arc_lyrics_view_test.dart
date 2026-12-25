import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:follow/core/l10n/l10n.dart';
import 'package:follow/core/theme/app_theme.dart';
import 'package:follow/data/models/lyric_line.dart';
import 'package:follow/shared/widgets/lyrics/arc_lyrics_view.dart';
import 'package:follow/shared/widgets/lyrics/lyrics_failure_view.dart';
import 'package:follow/shared/widgets/states/app_state_view.dart';

final _lines = [
  for (var i = 0; i < 12; i++)
    LyricLine(
      timestamp: Duration(seconds: 5 * i),
      text: 'Line $i',
    ),
];

Future<List<Duration>> _pump(
  WidgetTester tester, {
  AsyncValue<List<LyricLine>>? lyrics,
  int current = 4,
  double textScale = 1,
  bool failSeek = false,
  List<Duration>? seeks,
}) async {
  final log = seeks ?? <Duration>[];
  await tester.pumpWidget(
    ProviderScope(
      child: MaterialApp(
        theme: AppTheme.dark,
        locale: const Locale('en', 'US'),
        supportedLocales: const [Locale('en', 'US')],
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
        ],
        home: MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(textScale)),
          child: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: 390,
                height: 524,
                child: ArcLyricsView(
                  lyrics: lyrics ?? AsyncData(_lines),
                  currentIndex: current,
                  playbackPosition: Duration.zero,
                  onRefresh: () {},
                  onSeek: (position) async {
                    log.add(position);
                    if (failSeek) throw StateError('no');
                  },
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  return log;
}

double _middleOf(WidgetTester tester, int index) =>
    tester.getCenter(find.text('Line $index')).dy;

void main() {
  testWidgets('the sung line sits in the middle and follows the song', (
    tester,
  ) async {
    final seeks = await _pump(tester);
    expect(_middleOf(tester, 4), moreOrLessEquals(262, epsilon: 1));
    // Neighbours bend away to the right.
    expect(
      tester.getTopLeft(find.byKey(const ValueKey('arc-lyric-7'))).dx,
      greaterThan(
        tester.getTopLeft(find.byKey(const ValueKey('arc-lyric-4'))).dx,
      ),
    );
    await _pump(tester, current: 5, seeks: seeks);
    await tester.pumpAndSettle();
    expect(_middleOf(tester, 5), moreOrLessEquals(262, epsilon: 1));
    expect(seeks, isEmpty);
  });

  testWidgets('tapping a line jumps to it', (tester) async {
    final seeks = await _pump(tester);
    await tester.tap(find.text('Line 6'));
    await tester.pump();
    expect(seeks, [const Duration(seconds: 30)]);
    await _pump(tester, current: 6, seeks: seeks);
    await tester.pumpAndSettle();
    expect(_middleOf(tester, 6), moreOrLessEquals(262, epsilon: 1));
  });

  testWidgets('dragging browses and letting go jumps to the nearest line', (
    tester,
  ) async {
    final seeks = await _pump(tester);
    await tester.timedDragFrom(
      const Offset(200, 262),
      const Offset(0, -140),
      const Duration(seconds: 3),
    );
    await tester.pump();
    expect(seeks, [const Duration(seconds: 30)]);
    await tester.pumpAndSettle();
  });

  testWidgets('a failed jump says so and returns to the sung line', (
    tester,
  ) async {
    await _pump(tester, failSeek: true);
    await tester.tap(find.text('Line 6'));
    await tester.pumpAndSettle();
    expect(find.byType(SnackBar), findsOneWidget);
    expect(_middleOf(tester, 4), moreOrLessEquals(262, epsilon: 1));
  });

  testWidgets('long lines wrap without touching their neighbours', (
    tester,
  ) async {
    final long = [
      for (var i = 0; i < 6; i++)
        LyricLine(
          timestamp: Duration(seconds: i),
          text: 'Number $i goes on for rather longer than one line can hold',
        ),
    ];
    for (final scale in [1.0, 2.0]) {
      await _pump(
        tester,
        lyrics: AsyncData(long),
        current: 2,
        textScale: scale,
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      Rect rect(int i) => tester.getRect(find.text(long[i].text));
      expect(rect(1).bottom, lessThanOrEqualTo(rect(2).top));
      expect(rect(2).bottom, lessThanOrEqualTo(rect(3).top));
      expect(rect(2).right, lessThanOrEqualTo(390));
    }
  });

  testWidgets('other kinds of lyrics and missing ones have their own view', (
    tester,
  ) async {
    await _pump(
      tester,
      lyrics: const AsyncData([
        LyricLine(timestamp: Duration.zero, text: 'All of it', plainText: true),
      ]),
    );
    expect(find.text('All of it'), findsOneWidget);
    expect(find.byType(SingleChildScrollView), findsOneWidget);

    await _pump(tester, lyrics: const AsyncData([]));
    expect(find.byType(AppStateView), findsOneWidget);

    await _pump(tester, lyrics: AsyncError('no', StackTrace.empty));
    expect(find.byType(LyricsFailureView), findsOneWidget);
  });
}
