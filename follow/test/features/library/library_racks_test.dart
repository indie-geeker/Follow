import 'package:auto_route/auto_route.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:follow/core/l10n/l10n.dart';
import 'package:follow/core/theme/app_theme.dart';
import 'package:follow/core/theme/follow_theme_tokens.dart';
import 'package:follow/data/models/track.dart';
import 'package:follow/data/models/track_filter.dart';
import 'package:follow/data/providers/album_provider.dart';
import 'package:follow/data/providers/artist_provider.dart';
import 'package:follow/data/providers/audio_provider.dart';
import 'package:follow/data/providers/download_provider.dart';
import 'package:follow/data/providers/track_filter_provider.dart';
import 'package:follow/data/providers/track_provider.dart';
import 'package:follow/features/library/library_page.dart';
import 'package:follow/features/library/widgets/library_racks.dart';
import 'package:follow/router/app_router.dart';
import 'package:follow/shared/widgets/orbit/now_playing_ring.dart';
import 'package:follow/shared/widgets/orbit/record_shelf.dart';
import 'package:follow/shared/widgets/orbit/sleeve.dart';
import 'package:follow/shared/widgets/orbit/song_row.dart';
import 'package:follow/shared/widgets/states/app_state_kind.dart';
import 'package:follow/shared/widgets/states/app_state_view.dart';
import 'package:follow/shared/widgets/track_options_sheet.dart';

const _ines = Artist(id: 'ines', name: 'Ines Varga');
const _tomo = Artist(id: 'tomo', name: 'Tomo Arai');
const _bea = Artist(id: 'bea', name: 'Bea Lindqvist', bio: 'Sings at home');
const _albums = [
  Album(id: 'tide', title: 'Low Tide Radio', artist: _ines),
  Album(id: 'bus', title: 'Night Bus', artist: _tomo),
  Album(id: 'under', title: 'Understory', artist: _tomo),
];
final _tracks = [
  const Track(
    id: 'salt',
    title: 'Salt on the Window',
    durationSeconds: 214,
    artist: _ines,
    album: Album(id: 'tide', title: 'Low Tide Radio'),
  ),
  const Track(id: 'moss', title: 'Moss Garden', durationSeconds: 233),
  Track(id: 'gone', title: 'Lost Song', missingSince: DateTime(2026)),
];

class _Albums extends AlbumsNotifier {
  _Albums(this.load);
  final Future<List<Album>> Function() load;
  @override
  Future<List<Album>> build() => load();
}

class _Artists extends ArtistsNotifier {
  @override
  Future<List<Artist>> build() async => const [_bea, _ines, _tomo];
}

class _Tracks extends TracksNotifier {
  _Tracks(this.tracks, {this.more = false});
  final List<Track> tracks;
  final bool more;
  int loads = 0;
  @override
  Future<List<Track>> build() async => tracks;
  @override
  bool get hasMore => more;
  @override
  Future<void> loadMore({bool retry = false}) async => loads++;
}

/// Records where the page wants to go.
class _Router extends RootStackRouter {
  _Router(this.home);
  final Widget home;
  final opened = <PageRouteInfo>[];
  @override
  List<AutoRoute> get routes => [
    NamedRouteDef(name: 'Test', initial: true, builder: (_, _) => home),
  ];
  @override
  Future<T?> push<T extends Object?>(
    PageRouteInfo route, {
    OnNavigationFailure? onFailure,
  }) async {
    opened.add(route);
    return null;
  }
}

Future<_Router> _pump(
  WidgetTester tester, {
  Future<List<Album>> Function()? albums,
  _Tracks? tracks,
  Track? current,
  Size size = const Size(390, 844),
  double textScale = 1,
  double dock = 0,
  bool filters = false,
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
          padding: EdgeInsets.only(bottom: dock),
        ),
        child: const LibraryPage(),
      ),
    ),
  );
  await tester.pumpWidget(
    ProviderScope(
      key: UniqueKey(),
      retry: (_, _) => null,
      overrides: [
        albumsProvider.overrideWith(
          () => _Albums(albums ?? () async => _albums),
        ),
        artistsProvider.overrideWith(_Artists.new),
        tracksProvider.overrideWith(() => tracks ?? _Tracks(_tracks)),
        trackFiltersSupportedProvider.overrideWith((ref) async => filters),
        trackTagsProvider.overrideWith((ref) async => const <TrackTag>[]),
        currentTrackProvider.overrideWithValue(current),
        playerPositionProvider.overrideWithValue(
          const AsyncData(Duration(seconds: 30)),
        ),
        playerDurationProvider.overrideWithValue(
          const AsyncData(Duration(seconds: 120)),
        ),
        isTrackDownloadedProvider.overrideWith((ref, id) async => id == 'moss'),
        isFavoriteProvider.overrideWith2((_) => _NotFavorite()),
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
  await tester.pumpAndSettle();
  return router;
}

class _NotFavorite extends IsFavorite {
  @override
  Future<bool> build(String? trackId) async => false;
}

Future<void> _openTab(WidgetTester tester, String label) async {
  await tester.tap(find.widgetWithText(Tab, label));
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(() async {
    await (FontLoader(
      AppTheme.fontFamily,
    )..addFont(rootBundle.load('assets/fonts/Jost.ttf'))).load();
  });

  testWidgets('phones get the shelves and wide screens keep their layout', (
    tester,
  ) async {
    await _pump(tester);
    expect(find.byType(LibraryRacks), findsOneWidget);
    expect(find.byType(NowPlayingRing), findsOneWidget);

    await _pump(tester, size: const Size(1000, 800));
    expect(find.byType(LibraryRacks), findsNothing);
  });

  testWidgets('albums stand two to a shelf and open their page', (
    tester,
  ) async {
    final router = await _pump(tester);
    expect(find.byType(AlbumSleeve), findsNWidgets(3));
    expect(find.byType(ShelfPlank), findsNWidgets(2));
    // The record shows past its 118 wide sleeve.
    expect(tester.getSize(find.byType(AlbumSleeve).first).width, 161);
    // Every sleeve stands on its board.
    expect(
      tester.getBottomLeft(find.byType(AlbumSleeve).first).dy,
      tester.getTopLeft(find.byType(ShelfPlank).first).dy,
    );

    await tester.tap(find.byType(AlbumSleeve).at(1));
    expect(router.opened, [AlbumDetailRoute(id: 'bus')]);
  });

  testWidgets('artists show their albums, or their bio without any', (
    tester,
  ) async {
    final router = await _pump(tester);
    await _openTab(tester, 'Artists');
    expect(find.byType(ArtistDisc), findsNWidgets(3));
    expect(find.text('Night Bus, Understory'), findsOneWidget);
    expect(find.text('Sings at home'), findsOneWidget);

    // Picture and name share the middle of their column, and the columns
    // leave the same room at both sides.
    final discs = find.byType(ArtistDisc);
    final left = tester.getCenter(discs.first).dx;
    expect(
      tester.getCenter(find.text('Tomo Arai')).dx,
      anyOf([
        moreOrLessEquals(left),
        moreOrLessEquals(tester.getCenter(discs.at(1)).dx),
      ]),
    );
    final width = tester.view.physicalSize.width / tester.view.devicePixelRatio;
    expect(left + tester.getCenter(discs.at(1)).dx, moreOrLessEquals(width));

    await tester.tap(find.text('Tomo Arai'));
    expect(router.opened, [ArtistDetailRoute(id: 'tomo')]);
  });

  testWidgets('the album, artist and song that are playing are marked', (
    tester,
  ) async {
    await _pump(tester, current: _tracks.first);
    final accent = FollowThemeTokens.dark.brandPrimary;
    // A sleeve without a cover shows the title as well, above the name.
    Color? colorOf(String text) =>
        tester.widget<Text>(find.text(text).last).style?.color;

    expect(colorOf('Low Tide Radio'), accent);
    expect(colorOf('Night Bus'), isNot(accent));
    await _openTab(tester, 'Artists');
    expect(colorOf('Ines Varga'), accent);
    await _openTab(tester, 'Tracks');
    expect(colorOf('Salt on the Window'), accent);
    expect(colorOf('Moss Garden'), isNot(accent));
  });

  testWidgets('songs tell their state and open options on a long press', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await _pump(tester);
    await _openTab(tester, 'Tracks');
    expect(find.byType(SongRow), findsNWidgets(3));
    expect(
      find.bySemanticsLabel('Play Salt on the Window, Ines Varga, 3:34'),
      findsOneWidget,
    );
    expect(
      find.bySemanticsLabel(RegExp('Play Moss Garden, .*Downloaded')),
      findsOneWidget,
    );
    // The file is gone, so it cannot play, but its options still open.
    expect(find.text('Source file missing'), findsOneWidget);
    final gone = find.widgetWithText(SongRow, 'Lost Song');
    expect(
      tester
          .widget<InkWell>(
            find.descendant(of: gone, matching: find.byType(InkWell)),
          )
          .onTap,
      isNull,
    );

    await tester.longPress(gone);
    await tester.pumpAndSettle();
    expect(find.byType(TrackOptionsSheet), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('the title, the ring and each album are read on their own', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await _pump(tester, current: _tracks.first);
    expect(find.bySemanticsLabel('Library'), findsOneWidget);
    expect(
      find.bySemanticsLabel(RegExp('^Open player.*Salt on the Window')),
      findsOneWidget,
    );
    expect(find.bySemanticsLabel('Night Bus, Tomo Arai'), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('sorting and filters stay above the songs', (tester) async {
    await _pump(tester, filters: true);
    await _openTab(tester, 'Tracks');
    expect(find.byType(ActionChip), findsOneWidget);
    expect(find.byType(FilterChip), findsNWidgets(2));
    expect(
      tester.getTopLeft(find.byType(ActionChip)).dx,
      greaterThanOrEqualTo(recordShelfPadding),
    );
  });

  testWidgets('the next page loads near the end of the songs', (tester) async {
    final tracks = _Tracks([
      for (var i = 0; i < 40; i++) Track(id: '$i', title: 'Song $i'),
    ], more: true);
    await _pump(tester, tracks: tracks);
    await _openTab(tester, 'Tracks');
    expect(tracks.loads, 0);
    for (var i = 0; i < 5; i++) {
      await tester.dragFrom(const Offset(195, 600), const Offset(0, -500));
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(tracks.loads, greaterThan(0));
  });

  testWidgets('empty and failed albums show their message above the dock', (
    tester,
  ) async {
    await _pump(tester, albums: () async => const [], dock: 112);
    var state = find.byType(AppStateView);
    expect(tester.widget<AppStateView>(state).kind, AppStateKind.emptyLibrary);
    expect(tester.getBottomLeft(state).dy, lessThanOrEqualTo(844 - 112));

    var attempts = 0;
    await _pump(
      tester,
      dock: 112,
      albums: () async {
        attempts++;
        throw StateError('offline');
      },
    );
    state = find.byType(AppStateView);
    expect(tester.widget<AppStateView>(state).kind, AppStateKind.failure);
    final retry = find.widgetWithText(FilledButton, 'Retry');
    expect(tester.getBottomLeft(retry).dy, lessThanOrEqualTo(844 - 112));
    expect(attempts, 1);
  });

  testWidgets('the last shelf scrolls clear of the dock', (tester) async {
    await _pump(
      tester,
      dock: 112,
      albums: () async => [
        for (var i = 0; i < 20; i++) Album(id: '$i', title: 'Album $i'),
      ],
    );
    await tester.fling(find.byType(ListView), const Offset(0, -2000), 3000);
    await tester.pumpAndSettle();
    expect(
      tester.getBottomLeft(find.text('Album 19').last).dy,
      lessThanOrEqualTo(844 - 112),
    );
  });

  for (final (name, size, scale) in [
    ('a small phone', const Size(320, 568), 1.0),
    ('large text', const Size(320, 568), 2.0),
    ('landscape', const Size(780, 360), 1.0),
  ]) {
    for (final theme in [AppTheme.dark, AppTheme.light]) {
      testWidgets('everything fits: $name, ${theme.brightness.name}', (
        tester,
      ) async {
        await _pump(
          tester,
          size: size,
          textScale: scale,
          filters: true,
          theme: theme,
          current: _tracks.first,
        );
        expect(tester.takeException(), isNull);
        // The whole record stays inside its own column.
        final first = tester.getRect(find.byType(AlbumSleeve).first);
        final second = tester.getRect(find.byType(AlbumSleeve).at(1));
        expect(first.width, greaterThan(125));
        expect(first.right, lessThan(second.left));
        for (final tab in ['Artists', 'Tracks']) {
          await tester.ensureVisible(find.widgetWithText(Tab, tab));
          await _openTab(tester, tab);
          expect(tester.takeException(), isNull);
        }
      });
    }
  }
}
