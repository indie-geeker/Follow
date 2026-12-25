import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:follow/core/theme/app_theme.dart';
import 'package:follow/data/models/track.dart';
import 'package:follow/data/providers/api_provider.dart';
import 'package:follow/data/providers/audio_provider.dart';
import 'package:follow/data/providers/download_provider.dart';
import 'package:follow/data/providers/history_provider.dart';
import 'package:follow/data/providers/track_provider.dart';
import 'package:follow/data/services/api/api_service.dart';
import 'package:follow/features/home/home_list_pages.dart';
import 'package:follow/shared/widgets/orbit/now_playing_ring.dart';
import 'package:follow/shared/widgets/orbit/shelf_page.dart';
import 'package:follow/shared/widgets/orbit/song_row.dart';
import 'package:follow/shared/widgets/smart_track_tile.dart';

final _tracks = [
  for (var i = 0; i < 30; i++)
    Track(id: 'track-$i', title: 'Song $i', durationSeconds: 180),
];

class _Audio extends Fake implements AudioPlayerService {
  final started = <int>[];

  @override
  Future<void> playAll(List<Track> tracks, {int startIndex = 0}) async =>
      started.add(startIndex);
}

class _Api extends Fake implements ApiService {
  final removed = <String>[];

  @override
  Future<void> removeFromFavorites(String trackId) async =>
      removed.add(trackId);

  @override
  Future<void> removeFromHistory(String trackId) async => removed.add(trackId);
}

class _NotFavorite extends IsFavorite {
  @override
  Future<bool> build(String? trackId) async => false;
}

Future<void> _pump(
  WidgetTester tester,
  Widget page, {
  Track? playing,
  _Audio? audio,
  _Api? api,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(390, 844);
  tester.view.padding = const FakeViewPadding(top: 47, bottom: 34);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      key: UniqueKey(),
      overrides: [
        currentTrackProvider.overrideWithValue(playing),
        audioPlayerServiceProvider.overrideWithValue(audio ?? _Audio()),
        apiServiceProvider.overrideWithValue(api ?? _Api()),
        isTrackDownloadedProvider.overrideWith((ref, id) async => false),
        isFavoriteProvider.overrideWith2((_) => _NotFavorite()),
        playerPositionProvider.overrideWithValue(
          const AsyncData(Duration(seconds: 90)),
        ),
        playerDurationProvider.overrideWithValue(
          const AsyncData(Duration(seconds: 180)),
        ),
        favoritesProvider.overrideWith((ref) async => _tracks),
        historyProvider.overrideWith((ref) async => _tracks),
      ],
      child: MaterialApp(theme: AppTheme.dark, home: page),
    ),
  );
  await tester.pump();
}

void main() {
  for (final (name, page, removeLabel) in [
    ('favorites', const FavoritesPage(), '移出收藏'),
    ('recently played', const RecentlyPlayedPage(), '移出播放记录'),
  ]) {
    testWidgets('$name lists plain rows, with removal in the options', (
      tester,
    ) async {
      final audio = _Audio();
      final api = _Api();
      await _pump(tester, page, audio: audio, api: api);
      expect(find.byType(AppBar), findsNothing);
      expect(find.byType(SmartTrackTile), findsNothing);
      expect(find.byType(SongRow), findsWidgets);

      await tester.tap(find.byType(PlayAllButton));
      expect(audio.started, [0]);

      await tester.longPress(find.text('Song 2'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text(removeLabel));
      await tester.tap(find.text(removeLabel));
      await tester.pumpAndSettle();
      expect(api.removed, ['track-2']);
    });

    testWidgets('$name shows the player as a ring in the header', (
      tester,
    ) async {
      await _pump(tester, page, playing: _tracks.first);
      final ring = tester.getRect(find.byType(NowPlayingRing));
      expect(ring.size, const Size.square(48));
      expect(ring.right, 390 - 12);
      expect(ring.bottom, lessThanOrEqualTo(47 + 56));
      expect(find.byIcon(Icons.skip_next_rounded), findsNothing);

      await _pump(tester, page);
      expect(tester.getSize(find.byType(NowPlayingRing)), Size.zero);
    });

    testWidgets('$name ends above the home indicator', (tester) async {
      await _pump(tester, page);
      final position = tester
          .state<ScrollableState>(find.byType(Scrollable).first)
          .position;
      // The list only estimates its length until the last song is built.
      while (position.pixels != position.maxScrollExtent) {
        position.jumpTo(position.maxScrollExtent);
        await tester.pump();
      }
      expect(
        tester.getRect(find.widgetWithText(SongRow, 'Song 29')).bottom,
        closeTo(844 - 34 - 24, 0.5),
      );
    });
  }
}
