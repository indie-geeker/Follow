import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:follow/core/l10n/l10n.dart';
import 'package:follow/core/theme/app_theme.dart';
import 'package:follow/data/models/track.dart';
import 'package:follow/data/providers/audio_provider.dart';
import 'package:follow/shared/widgets/orbit/now_playing_ring.dart';

void main() {
  for (final (playing, reduceMotion, turning) in const [
    (true, false, true),
    (false, false, false),
    (true, true, false),
  ]) {
    testWidgets('the record ${turning ? 'turns' : 'rests'} when '
        '${playing ? 'playing' : 'paused'}'
        '${reduceMotion ? ' with reduced motion' : ''}', (tester) async {
      final container = ProviderContainer(
        overrides: [
          isPlayingProvider.overrideWithValue(AsyncData(playing)),
          playerPositionProvider.overrideWithValue(
            const AsyncData(Duration(seconds: 30)),
          ),
          playerDurationProvider.overrideWithValue(
            const AsyncData(Duration(seconds: 180)),
          ),
        ],
      );
      addTearDown(container.dispose);
      container
          .read(currentTrackProvider.notifier)
          .setTrack(const Track(id: 'a', title: 'Song', durationSeconds: 180));
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: AppTheme.light,
            locale: const Locale('en', 'US'),
            supportedLocales: AppLocalizations.supportedLocales,
            localizationsDelegates: const [
              AppLocalizations.delegate,
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            home: MediaQuery(
              data: MediaQueryData(disableAnimations: reduceMotion),
              child: Scaffold(body: NowPlayingRing(onTap: () {})),
            ),
          ),
        ),
      );
      await tester.pump();
      double turns() => tester
          .widget<RotationTransition>(
            find.descendant(
              of: find.byType(NowPlayingRing),
              matching: find.byType(RotationTransition),
            ),
          )
          .turns
          .value;
      final before = turns();
      await tester.pump(const Duration(seconds: 1));
      expect(turns(), turning ? greaterThan(before) : before);
    });
  }
}
