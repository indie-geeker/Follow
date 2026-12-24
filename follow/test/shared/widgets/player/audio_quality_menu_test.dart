import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:follow/core/network/audio_quality.dart';
import 'package:follow/core/theme/app_theme.dart';
import 'package:follow/data/models/track.dart';
import 'package:follow/data/providers/audio_provider.dart';
import 'package:follow/data/providers/audio_quality_provider.dart';
import 'package:follow/shared/widgets/player/audio_quality_menu.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeAudioService extends Fake implements AudioPlayerService {
  @override
  final audioRepresentation =
      ValueNotifier<({String trackId, AudioQuality quality, bool offline})?>(
        null,
      );

  @override
  Future<bool> switchAudioQuality(AudioQuality quality) async => false;
}

void main() {
  testWidgets('the pill shows a switch in progress and reports a failed one', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final container = ProviderContainer(
      overrides: [
        audioPlayerServiceProvider.overrideWithValue(_FakeAudioService()),
        availableAudioQualitiesProvider.overrideWith(
          (ref) async => AudioQuality.values,
        ),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.dark,
          home: const Scaffold(
            body: AudioQualityMenu(
              track: Track(id: 't', title: 'T', format: 'flac'),
              showLabel: true,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('FLAC'), findsOneWidget);

    container
        .read(pendingAudioQualityProvider.notifier)
        .set(AudioQuality.medium);
    await tester.pump();
    expect(find.text('正在准备 AAC 192 kbps…'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    container.read(pendingAudioQualityProvider.notifier).set(null);
    await tester.pump();
    expect(find.text('FLAC'), findsOneWidget);

    await tester.tap(find.byKey(audioQualityTriggerKey));
    await tester.pumpAndSettle();
    await tester.tap(find.text('192 kbps'));
    await tester.pumpAndSettle();
    expect(find.text('音质切换失败，继续以当前音质播放'), findsOneWidget);
  });

  for (final theme in [AppTheme.light, AppTheme.dark]) {
    for (final size in const [
      Size(390, 844),
      Size(844, 390),
      Size(1280, 800),
    ]) {
      testWidgets(
        '${theme.brightness.name} picker marks and returns a quality at $size',
        (tester) async {
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = size;
          addTearDown(tester.view.reset);
          AudioQuality? selected;
          await tester.pumpWidget(
            MaterialApp(
              theme: theme,
              home: Builder(
                builder: (context) => TextButton(
                  onPressed: () async =>
                      selected = await showAudioQualityPicker(
                        context,
                        title: '音质',
                        profiles: AudioQuality.values,
                        current: AudioQuality.original,
                      ),
                  child: const Text('open'),
                ),
              ),
            ),
          );
          await tester.tap(find.text('open'));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 80));
          final tiles = find.byType(AudioQualityOptionTile);
          final risingTop = tester.getTopLeft(tiles.first).dy;
          await tester.pumpAndSettle();
          expect(tester.getTopLeft(tiles.first).dy, lessThan(risingTop));

          expect(tiles, findsNWidgets(4));
          expect(find.byIcon(Icons.check_circle_rounded), findsOneWidget);
          final row = [
            for (var i = 0; i < 4; i++) tester.getRect(tiles.at(i)),
          ].reduce((a, b) => a.expandToInclude(b));
          expect(row.center.dx, closeTo(size.width / 2, 1));
          expect(row.height, tester.getSize(tiles.first).height);
          expect(size.height - row.bottom, lessThan(24));

          await tester.tap(find.text('192 kbps'));
          await tester.pumpAndSettle();
          expect(selected, AudioQuality.medium);
          expect(tiles, findsNothing);
        },
      );
    }
  }

  testWidgets('large text wraps the qualities into two centered rows', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 640);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: const TextScaler.linear(1.6)),
          child: child!,
        ),
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => showAudioQualityPicker(
              context,
              title: '音质',
              profiles: AudioQuality.values,
              current: AudioQuality.low,
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    final tiles = find.byType(AudioQualityOptionTile);
    final rows = {
      for (var i = 0; i < 4; i++) tester.getTopLeft(tiles.at(i)).dy,
    };
    expect(rows, hasLength(2));
    expect(tester.takeException(), isNull);
  });
}
