import 'dart:async';

import 'package:auto_route/auto_route.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:follow/core/l10n/l10n.dart';
import 'package:follow/core/theme/app_theme.dart';
import 'package:follow/core/theme/follow_theme_tokens.dart';
import 'package:follow/data/models/track.dart';
import 'package:follow/data/providers/album_provider.dart';
import 'package:follow/data/providers/api_provider.dart';
import 'package:follow/data/providers/artist_provider.dart';
import 'package:follow/data/providers/audio_provider.dart';
import 'package:follow/data/providers/download_provider.dart';
import 'package:follow/data/providers/track_provider.dart';
import 'package:follow/data/services/api/api_service.dart';
import 'package:follow/features/library/album_detail_page.dart';
import 'package:follow/features/library/artist_detail_page.dart';
import 'package:follow/router/app_router.dart';
import 'package:follow/shared/widgets/orbit/album_stage.dart';
import 'package:follow/shared/widgets/orbit/now_playing_ring.dart';
import 'package:follow/shared/widgets/orbit/record_rack.dart';
import 'package:follow/shared/widgets/orbit/record_shelf.dart';
import 'package:follow/shared/widgets/orbit/shelf_page.dart';
import 'package:follow/shared/widgets/orbit/sleeve.dart';
import 'package:follow/shared/widgets/orbit/song_row.dart';
import 'package:follow/shared/widgets/states/app_state_kind.dart';
import 'package:follow/shared/widgets/states/app_state_view.dart';

const _ines = Artist(
  id: 'ines',
  name: 'Ines Varga',
  bio: 'Sings about harbours, small radios and the people who wait up.',
);
const _album = Album(id: 'tide', title: 'Low Tide Radio', artist: _ines);
final _songs = [
  for (var i = 0; i < 20; i++)
    Track(
      id: 's$i',
      title: 'Song $i',
      durationSeconds: 180 + i,
      artist: i == 3 ? const Artist(id: 'guest', name: 'Tomo Arai') : _ines,
      album: _album,
    ),
];

class _Api extends ApiService {
  _Api(this.detail);

  PlaylistDetail detail;
  bool fails = false;
  String? deleted;

  @override
  Future<PlaylistDetail> getPlaylistById(String id) async => detail;
  @override
  Future<List<Playlist>> getPlaylists() async => const [];
  @override
  Future<void> removeTrackFromPlaylist(String id, String trackId) async {
    if (fails) throw StateError('offline');
    detail = detail.copyWith(
      tracks: detail.tracks.where((t) => t.id != trackId).toList(),
    );
  }

  @override
  Future<void> updatePlaylist(
    String id, {
    required String name,
    required String description,
    required bool isPublic,
  }) async => detail = detail.copyWith(
    name: name,
    description: description,
    isPublic: isPublic,
  );
  @override
  Future<void> deletePlaylist(String id) async => deleted = id;
  @override
  Future<void> reorderPlaylist(String id, List<String> trackIds) async {
    if (fails) throw StateError('offline');
    detail = detail.copyWith(
      tracks: [
        for (final id in trackIds) detail.tracks.firstWhere((t) => t.id == id),
      ],
    );
  }
}

class _Router extends RootStackRouter {
  _Router(this.home);
  final Widget home;
  int leaves = 0;
  @override
  List<AutoRoute> get routes => [
    NamedRouteDef(name: 'Test', initial: true, builder: (_, _) => home),
  ];
  @override
  Future<bool> maybePop<T extends Object?>([T? result]) async {
    leaves++;
    return true;
  }
}

Future<_Router> _pump(
  WidgetTester tester,
  Widget page, {
  FutureOr<List<Track>> Function()? songs,
  FutureOr<Album> Function()? album,
  _Api? api,
  Track? current,
  bool playing = false,
  bool settle = true,
  bool reduceMotion = false,
  Size size = const Size(390, 844),
  double textScale = 1,
  ThemeData? theme,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  final router = _Router(
    Builder(
      builder: (context) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          textScaler: TextScaler.linear(textScale),
          disableAnimations: reduceMotion,
        ),
        child: page,
      ),
    ),
  );
  await tester.pumpWidget(
    ProviderScope(
      key: UniqueKey(),
      retry: (_, _) => null,
      overrides: [
        if (api != null) apiServiceProvider.overrideWithValue(api),
        albumProvider.overrideWith(
          (ref, id) async => (album ?? () => _album)(),
        ),
        artistProvider.overrideWith((ref, id) async => _ines),
        albumTracksProvider.overrideWith(
          (ref, id) async => (songs ?? () => _songs)(),
        ),
        artistTracksProvider.overrideWith(
          (ref, id) async => (songs ?? () => _songs)(),
        ),
        favoritesProvider.overrideWith((ref) async => [_songs[1]]),
        currentTrackProvider.overrideWithValue(current),
        isPlayingProvider.overrideWithValue(AsyncData(playing)),
        playerPositionProvider.overrideWithValue(
          const AsyncData(Duration(seconds: 30)),
        ),
        playerDurationProvider.overrideWithValue(
          const AsyncData(Duration(seconds: 120)),
        ),
        isTrackDownloadedProvider.overrideWith((ref, id) async => id == 's2'),
      ],
      child: MaterialApp.router(
        theme: theme ?? AppTheme.dark,
        locale: const Locale('en', 'US'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        routerConfig: router.config(),
      ),
    ),
  );
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }
  return router;
}

_Api _playlist({int songs = 4, bool canEdit = true}) => _Api(
  PlaylistDetail(
    id: 'p',
    name: 'Sunday Kitchen',
    canEdit: canEdit,
    ownerName: 'Bea',
    tracks: _songs.take(songs).toList(),
  ),
);

const _playlistPage = PlaylistDetailPage(id: 'p');

Future<void> _choose(WidgetTester tester, String option) async {
  await tester.tap(find.byTooltip('Manage playlist'));
  await tester.pumpAndSettle();
  await tester.tap(find.text(option));
  await tester.pumpAndSettle();
}

List<String> _rowTitles(WidgetTester tester) => [
  for (final row in tester.widgetList<CollectionSongRow>(
    find.byType(CollectionSongRow),
  ))
    row.track.title,
];

void main() {
  setUpAll(() async {
    await (FontLoader(
      AppTheme.fontFamily,
    )..addFont(rootBundle.load('assets/fonts/Jost.ttf'))).load();
  });

  testWidgets('wide screens keep their own pages', (tester) async {
    for (final page in [
      const AlbumDetailPage(id: 'tide'),
      const ArtistDetailPage(id: 'ines'),
      _playlistPage,
    ]) {
      await _pump(tester, page, api: _playlist(), size: const Size(1000, 800));
      expect(find.byType(ShelfPage), findsNothing);
      await _pump(tester, page, api: _playlist());
      expect(find.byType(ShelfPage), findsOneWidget);
    }
  });

  group('album', () {
    testWidgets('stands on the shelf above its numbered songs', (tester) async {
      await _pump(tester, const AlbumDetailPage(id: 'tide'));
      expect(find.text('Low Tide Radio'), findsNWidgets(2)); // Sleeve and name.
      expect(find.text('Ines Varga'), findsOneWidget);
      expect(find.text('20 songs'), findsOneWidget);
      expect(find.text('1'), findsOneWidget);
      // Only a guest is named in the list.
      expect(find.text('Tomo Arai'), findsOneWidget);
      expect(
        tester.getBottomLeft(find.byType(SleeveCover)).dy,
        tester.getTopLeft(find.byType(ShelfPlank)).dy,
      );

      final shelf = tester.getTopLeft(find.byType(ShelfPlank));
      await tester.drag(find.text('Song 4'), const Offset(0, -200));
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(find.byType(ShelfPlank)), shelf);
      expect(find.text('Song 0'), findsNothing);
    });

    testWidgets('turns only while one of its songs plays', (tester) async {
      double turns() => tester
          .widget<RotationTransition>(
            find.descendant(
              of: find.byType(AlbumStage),
              matching: find.byType(RotationTransition),
            ),
          )
          .turns
          .value;
      Future<bool> turning({
        required Track current,
        bool playing = true,
        bool reduceMotion = false,
      }) async {
        await _pump(
          tester,
          const AlbumDetailPage(id: 'tide'),
          current: current,
          playing: playing,
          reduceMotion: reduceMotion,
          settle: false,
        );
        final before = turns();
        await tester.pump(const Duration(milliseconds: 500));
        return turns() != before;
      }

      const other = Track(id: 'other', title: 'Other');
      expect(await turning(current: _songs.first), isTrue);
      expect(await turning(current: _songs.first, playing: false), isFalse);
      expect(await turning(current: other), isFalse);
      expect(await turning(current: _songs.first, reduceMotion: true), isFalse);
      expect(find.byType(NowPlayingRing), findsOneWidget);
    });

    testWidgets('says when its songs are missing or do not load', (
      tester,
    ) async {
      await _pump(tester, const AlbumDetailPage(id: 'tide'), songs: () => []);
      expect(
        tester.widget<AppStateView>(find.byType(AppStateView)).kind,
        AppStateKind.emptyLibrary,
      );
      expect(find.byTooltip('Play All'), findsNothing);

      var attempts = 0;
      await _pump(
        tester,
        const AlbumDetailPage(id: 'tide'),
        songs: () {
          attempts++;
          throw StateError('offline');
        },
      );
      await tester.ensureVisible(find.text('Retry'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();
      expect(attempts, 2);
    });

    testWidgets('keeps its name when only its details do not load', (
      tester,
    ) async {
      await _pump(
        tester,
        const AlbumDetailPage(id: 'tide'),
        album: () => throw StateError('offline'),
      );
      expect(find.text('Low Tide Radio'), findsWidgets);
      expect(find.text('Song 0'), findsOneWidget);
    });
  });

  testWidgets('pulling out a record marks its row and brings it into view', (
    tester,
  ) async {
    await _pump(tester, const ArtistDetailPage(id: 'ines'));
    expect(find.byType(ArtistDisc), findsOneWidget);
    expect(find.text(_ines.bio!), findsOneWidget);
    CollectionSongRow marked() => tester
        .widgetList<CollectionSongRow>(find.byType(CollectionSongRow))
        .singleWhere((row) => row.highlighted);
    expect(marked().track.id, 's0');

    await tester.drag(find.byType(RecordRack), const Offset(-350, 0));
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('Pull out Song 9'));
    await tester.pumpAndSettle();
    expect(marked().track.id, 's9');
    final row = find.byWidgetPredicate(
      (widget) => widget is CollectionSongRow && widget.highlighted,
    );
    expect(tester.getRect(row).bottom, lessThan(844));
    // The whole cover is on screen, not only part of it.
    final cover = tester.getRect(find.byType(RecordCover));
    expect(cover.left, greaterThanOrEqualTo(0));
    expect(cover.right, lessThanOrEqualTo(390));
    expect(cover.width, 140);
  });

  testWidgets('rows tell their state and have their own options button', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await _pump(
      tester,
      const ArtistDetailPage(id: 'ines'),
      current: _songs.first,
    );
    expect(
      find.bySemanticsLabel('Playing: Song 0, Low Tide Radio, 3:00'),
      findsOneWidget,
    );
    expect(
      find.bySemanticsLabel('Play Song 1, Low Tide Radio, 3:01, Favorite'),
      findsOneWidget,
    );
    expect(
      find.bySemanticsLabel('Play Song 2, Low Tide Radio, 3:02, Downloaded'),
      findsOneWidget,
    );
    expect(
      tester
          .widget<Text>(
            find.descendant(
              of: find.byType(CollectionSongRow).first,
              matching: find.text('Song 0'),
            ),
          )
          .style
          ?.color,
      FollowThemeTokens.dark.brandPrimary,
    );
    await tester.tap(find.byTooltip('More options for Song 1'));
    await tester.pumpAndSettle();
    expect(find.text('Play Next'), findsOneWidget);
    expect(find.text('Remove from Playlist'), findsNothing);
    semantics.dispose();
  });

  testWidgets('the name is read before the lines under it', (tester) async {
    final semantics = tester.ensureSemantics();
    await _pump(tester, const ArtistDetailPage(id: 'ines'));
    final labels = tester.semantics
        .simulatedAccessibilityTraversal()
        .map((node) => node.label)
        .toList();
    final name = labels.indexOf('Ines Varga');
    expect(labels.sublist(name, name + 3), [
      'Ines Varga',
      _ines.bio,
      '20 songs',
    ]);
    semantics.dispose();
  });

  group('playlist', () {
    testWidgets('removes a song, or says that it could not', (tester) async {
      final api = _playlist();
      await _pump(tester, _playlistPage, api: api);
      Future<void> remove(String title) async {
        await tester.tap(find.byTooltip('More options for $title'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Remove from Playlist'));
        await tester.pumpAndSettle();
      }

      await remove('Song 0');
      expect(_rowTitles(tester), ['Song 1', 'Song 2', 'Song 3']);
      expect(find.text('3 songs'), findsOneWidget);
      // The next record is out now, in the rack and in the list.
      expect(
        tester
            .widget<CollectionSongRow>(find.byType(CollectionSongRow).first)
            .highlighted,
        isTrue,
      );

      api.fails = true;
      await remove('Song 1');
      expect(_rowTitles(tester), hasLength(3));
      expect(tester.takeException(), isNull);
    });

    testWidgets('is renamed and shared in a sheet', (tester) async {
      final api = _playlist();
      await _pump(tester, _playlistPage, api: api);
      await _choose(tester, 'Edit playlist');
      await tester.enterText(find.byType(TextField).first, '  ');
      await tester.pump();
      expect(
        tester
            .widget<FilledButton>(find.widgetWithText(FilledButton, 'Save'))
            .onPressed,
        isNull,
      );
      await tester.enterText(find.byType(TextField).first, 'Monday Kitchen');
      await tester.tap(find.byType(Switch));
      await tester.pump();
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(api.detail.isPublic, isTrue);
      expect(find.text('Monday Kitchen'), findsOneWidget);
    });

    testWidgets('is sorted by dragging and saved', (tester) async {
      final api = _playlist();
      await _pump(tester, _playlistPage, api: api);
      await _choose(tester, 'Reorder tracks');
      expect(find.byType(SortableSongRow), findsNWidgets(4));

      final grip = await tester.startGesture(
        tester.getCenter(find.byIcon(Icons.drag_handle_rounded).first),
      );
      await tester.pump(const Duration(milliseconds: 100));
      for (var i = 0; i < 7; i++) {
        await grip.moveBy(const Offset(0, 20));
        await tester.pump(const Duration(milliseconds: 50));
      }
      await grip.up();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(api.detail.tracks.map((track) => track.id), [
        's1',
        's2',
        's0',
        's3',
      ]);
      expect(_rowTitles(tester), ['Song 1', 'Song 2', 'Song 0', 'Song 3']);
    });

    testWidgets('can be sorted without dragging, and cancelled', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      final api = _playlist();
      await _pump(tester, _playlistPage, api: api);
      await _choose(tester, 'Reorder tracks');
      final node = tester.getSemantics(find.bySemanticsLabel('Move Song 0'));
      final down = CustomSemanticsAction.getIdentifier(
        const CustomSemanticsAction(label: 'Move down'),
      );
      expect(node.getSemanticsData().customSemanticsActionIds, contains(down));
      tester
          .widget<SortableSongRow>(find.byType(SortableSongRow).first)
          .onMove(1);
      await tester.pumpAndSettle();
      expect(
        tester
            .widgetList<SortableSongRow>(find.byType(SortableSongRow))
            .map((row) => row.track.title),
        ['Song 1', 'Song 0', 'Song 2', 'Song 3'],
      );

      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(_rowTitles(tester).first, 'Song 0');
      expect(api.detail.tracks.first.id, 's0');
      semantics.dispose();
    });

    testWidgets('going back while sorting only leaves the sorting', (
      tester,
    ) async {
      await _pump(tester, _playlistPage, api: _playlist());
      await _choose(tester, 'Reorder tracks');
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(find.byType(SortableSongRow), findsNothing);
      expect(find.byType(CollectionSongRow), findsNWidgets(4));
    });

    testWidgets('keeps the new order on screen when saving fails', (
      tester,
    ) async {
      final api = _playlist()..fails = true;
      await _pump(tester, _playlistPage, api: api);
      await _choose(tester, 'Reorder tracks');
      tester
          .widget<SortableSongRow>(find.byType(SortableSongRow).first)
          .onMove(1);
      await tester.pump();
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(find.byType(SortableSongRow), findsNWidgets(4));
      expect(
        tester
            .widget<SortableSongRow>(find.byType(SortableSongRow).first)
            .track
            .title,
        'Song 1',
      );
    });

    testWidgets('is deleted only after a yes', (tester) async {
      final api = _playlist();
      final router = await _pump(tester, _playlistPage, api: api);
      await _choose(tester, 'Delete playlist');
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(api.deleted, isNull);

      await _choose(tester, 'Delete playlist');
      await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
      await tester.pumpAndSettle();
      expect(api.deleted, 'p');
      expect(router.leaves, 1);
    });

    testWidgets('of someone else can only be played', (tester) async {
      await _pump(tester, _playlistPage, api: _playlist(canEdit: false));
      expect(find.byTooltip('Manage playlist'), findsNothing);
      await tester.tap(find.byTooltip('More options for Song 0'));
      await tester.pumpAndSettle();
      expect(find.text('Remove from Playlist'), findsNothing);

      await _pump(
        tester,
        _playlistPage,
        api: _playlist(songs: 0, canEdit: false),
      );
      expect(find.text('Empty Playlist'), findsOneWidget);
      expect(find.textContaining('Bea'), findsOneWidget);
    });
  });

  for (final (name, size, scale) in [
    ('a small phone', const Size(320, 568), 1.0),
    ('large text', const Size(375, 667), 2.0),
    ('landscape', const Size(780, 360), 1.0),
  ]) {
    for (final theme in [AppTheme.dark, AppTheme.light]) {
      testWidgets('everything fits: $name, ${theme.brightness.name}', (
        tester,
      ) async {
        for (final page in [
          const AlbumDetailPage(id: 'tide'),
          const ArtistDetailPage(id: 'ines'),
          _playlistPage,
        ]) {
          for (final songs in [_songs, <Track>[]]) {
            await _pump(
              tester,
              page,
              songs: () => songs,
              api: _playlist(songs: songs.length),
              size: size,
              textScale: scale,
              theme: theme,
              current: _songs.first,
            );
            expect(tester.takeException(), isNull);
            // The songs can be reached: shelf and list scroll together.
            await tester.dragFrom(
              Offset(size.width / 2, size.height - 40),
              const Offset(0, -250),
            );
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull);
          }
        }
      });
    }
  }
}
