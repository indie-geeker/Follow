import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:follow/core/l10n/l10n.dart';
import 'package:follow/core/theme/app_theme.dart';
import 'package:follow/data/models/track.dart';
import 'package:follow/data/providers/download_provider.dart';
import 'package:follow/shared/widgets/orbit/record_rack.dart';
import 'package:follow/shared/widgets/orbit/vertical_title.dart';

List<Track> _tracks(int count) => [
  for (var i = 0; i < count; i++) Track(id: 'track-$i', title: 'Song $i'),
];

Future<void> _pump(
  WidgetTester tester,
  List<Track> tracks, {
  List<int>? played,
  List<int>? options,
  int initial = 0,
  bool reduceMotion = false,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(390, 844);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        isTrackDownloadedProvider.overrideWith((ref, id) async => false),
      ],
      child: MaterialApp(
        theme: AppTheme.dark,
        locale: const Locale('en', 'US'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(disableAnimations: reduceMotion),
          child: child!,
        ),
        home: Scaffold(
          body: RecordRack(
            tracks: tracks,
            initialOpenIndex: initial,
            onPlay: (index) => played?.add(index),
            onOptions: (index) => options?.add(index),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}

Finder _spine(int index) => find.bySemanticsLabel('Pull out Song $index');
Finder _cover(int index) => find.bySemanticsLabel('Play Song $index');

void main() {
  testWidgets('a spine pulls out its cover, and the cover plays', (
    tester,
  ) async {
    final played = <int>[];
    await _pump(tester, _tracks(6), played: played);
    expect(_cover(0), findsOneWidget);

    await tester.tap(_spine(3));
    await tester.pumpAndSettle();
    expect(played, isEmpty);
    expect(_cover(3), findsOneWidget);
    expect(_cover(0), findsNothing);
    expect(_spine(0), findsOneWidget);
    expect(tester.getSize(find.byType(RecordCover)), const Size.square(118));

    await tester.tap(_cover(3));
    expect(played, [3]);
  });

  testWidgets('records that stay in the row are not built again', (
    tester,
  ) async {
    await _pump(tester, _tracks(6));
    Widget title() => tester.widget(
      find.byWidgetPredicate(
        (widget) => widget is VerticalTitle && widget.title == 'Song 5',
      ),
    );
    final before = title();
    await tester.tap(_spine(2));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    expect(tester.hasRunningAnimations, isTrue);
    expect(title(), same(before));
    await tester.pumpAndSettle();
    expect(title(), same(before));
  });

  testWidgets('a changed song shows its new title', (tester) async {
    await _pump(tester, _tracks(3));
    await _pump(tester, [
      ..._tracks(2),
      const Track(id: 'track-2', title: 'Renamed'),
    ]);
    expect(_spine(2), findsNothing);
    expect(find.bySemanticsLabel('Pull out Renamed'), findsOneWidget);
  });

  testWidgets('a long press opens the options of a spine or a cover', (
    tester,
  ) async {
    final options = <int>[];
    await _pump(tester, _tracks(4), options: options);
    await tester.longPress(_spine(2));
    await tester.longPress(_cover(0));
    expect(options, [2, 0]);
  });

  testWidgets('a cover pulled out at the edge scrolls fully into view', (
    tester,
  ) async {
    for (final reduceMotion in [false, true]) {
      await _pump(tester, _tracks(40), reduceMotion: reduceMotion);
      await tester.tap(_spine(5));
      await tester.pumpAndSettle();
      expect(
        tester.getTopRight(find.byType(RecordCover)).dx,
        lessThanOrEqualTo(390 - 24),
      );
      // Only the edge of the next spine shows now.
      await tester.tapAt(const Offset(385, 100));
      await tester.pumpAndSettle();
      expect(_cover(6), findsOneWidget);
      expect(tester.getTopRight(find.byType(RecordCover)).dx, 390 - 24);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('reduced motion opens the cover at once', (tester) async {
    await _pump(tester, _tracks(4), reduceMotion: true);
    await tester.tap(_spine(1));
    await tester.pump();
    expect(tester.getSize(find.byType(RecordCover)), const Size.square(118));
    expect(tester.hasRunningAnimations, isFalse);
  });

  testWidgets('the open record is followed when the list changes', (
    tester,
  ) async {
    final tracks = _tracks(5);
    await _pump(tester, tracks, initial: 2);
    expect(_cover(2), findsOneWidget);
    await _pump(tester, [tracks[4], ...tracks.take(4)], initial: 2);
    await tester.pumpAndSettle();
    expect(_cover(2), findsOneWidget);
    // The open record was removed and the list is now shorter.
    await _pump(tester, tracks.take(1).toList(), initial: 2);
    await tester.pumpAndSettle();
    expect(_cover(0), findsOneWidget);
  });

  testWidgets('a long list builds only the records near the screen', (
    tester,
  ) async {
    await _pump(tester, _tracks(2000));
    expect(find.byType(VerticalTitle).evaluate().length, lessThan(30));
  });

  testWidgets('a song that is gone from the server does not play', (
    tester,
  ) async {
    final played = <int>[];
    await _pump(tester, [
      Track(id: 'gone', title: 'Song 0', missingSince: DateTime(2026)),
    ], played: played);
    await tester.tap(_cover(0), warnIfMissed: false);
    expect(played, isEmpty);
  });

  test('Chinese characters stand upright, Latin runs are turned', () {
    expect(splitVerticalTitle('窗台 Love 猫'), [
      (text: '窗', upright: true),
      (text: '台', upright: true),
      (text: 'Love', upright: false),
      (text: '猫', upright: true),
    ]);
    expect(splitVerticalTitle('Kite Weather'), [
      (text: 'Kite Weather', upright: false),
    ]);
  });

  testWidgets('long titles of any script fit the spine', (tester) async {
    await _pump(tester, [
      const Track(id: '0', title: 'Song 0'),
      const Track(id: '1', title: '夜晚的灯塔忘记了我们所有人的名字和故事'),
      const Track(id: '2', title: '窗台上的猫 (Live at the Old Lighthouse)'),
      const Track(id: '3', title: 'The Night the Lighthouse Forgot Our Names'),
      const Track(id: '4', title: ''),
    ]);
    expect(tester.takeException(), isNull);
    // Seven or so characters fit; the rest is cut with a mark.
    expect(find.text('…'), findsWidgets);
    expect(find.text('事'), findsNothing);
  });
}
