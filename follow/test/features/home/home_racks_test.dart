import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:follow/core/l10n/l10n.dart';
import 'package:follow/core/theme/app_theme.dart';
import 'package:follow/data/models/track.dart';
import 'package:follow/data/models/user.dart';
import 'package:follow/data/providers/audio_provider.dart';
import 'package:follow/data/providers/auth_provider.dart';
import 'package:follow/data/providers/download_provider.dart';
import 'package:follow/data/providers/history_provider.dart';
import 'package:follow/data/providers/playlist_provider.dart';
import 'package:follow/data/providers/track_provider.dart';
import 'package:follow/features/home/widgets/home_racks.dart';
import 'package:follow/features/home/widgets/listening_shelf.dart';
import 'package:follow/shared/widgets/create_playlist_dialog.dart';
import 'package:follow/shared/widgets/orbit/now_playing_ring.dart';
import 'package:follow/shared/widgets/orbit/record_rack.dart';
import 'package:follow/shared/widgets/orbit/record_shelf.dart';

const _songs = [
  Track(id: 'a', title: 'Salt on the Window'),
  Track(id: 'b', title: 'Kite Weather'),
  Track(id: 'c', title: 'Every Lamp On'),
];

class _Playlists extends Playlists {
  _Playlists(this.load);

  final Future<List<Playlist>> Function() load;

  @override
  Future<List<Playlist>> build() => load();
}

Future<void> _pump(
  WidgetTester tester, {
  FutureOr<List<Track>> Function()? history,
  FutureOr<List<Track>> Function()? favorites,
  Future<List<Playlist>> Function()? playlists,
  FutureOr<PlaylistDetail> Function(String id)? detail,
  Track? current,
  String username = 'Jo',
  Size size = const Size(390, 844),
  double textScale = 1,
  ThemeData? theme,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      key: UniqueKey(),
      retry: (_, _) => null,
      overrides: [
        currentUserProvider.overrideWithValue(
          User(
            id: 'u',
            username: username,
            email: 'jo@example.test',
            role: 'User',
          ),
        ),
        currentTrackProvider.overrideWithValue(current),
        playerPositionProvider.overrideWithValue(
          const AsyncData(Duration(seconds: 30)),
        ),
        playerDurationProvider.overrideWithValue(
          const AsyncData(Duration(seconds: 120)),
        ),
        isTrackDownloadedProvider.overrideWith((ref, id) async => false),
        historyProvider.overrideWith(
          (ref) async => (history ?? () => _songs)(),
        ),
        favoritesProvider.overrideWith(
          (ref) async => (favorites ?? () => _songs)(),
        ),
        playlistsProvider.overrideWith(
          () => _Playlists(playlists ?? () async => const []),
        ),
        playlistDetailProvider.overrideWith(
          (ref, id) async =>
              (detail ??
              (id) => PlaylistDetail(id: id, name: id, tracks: _songs))(id),
        ),
      ],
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
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: const HomeRacks(),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  test('the greeting follows the time of day', () {
    expect(greetingKeyForHour(4), 'goodEvening');
    expect(greetingKeyForHour(5), 'goodMorning');
    expect(greetingKeyForHour(12), 'goodAfternoon');
    expect(greetingKeyForHour(18), 'goodEvening');
  });

  testWidgets('shows recent covers and a rack per playlist', (tester) async {
    await _pump(
      tester,
      size: const Size(390, 1600),
      playlists: () async => const [
        Playlist(id: 'p1', name: 'Sunday Kitchen'),
        Playlist(id: 'p2', name: 'Long Drive'),
      ],
    );
    expect(find.byType(RecordRack), findsNWidgets(3));
    expect(find.text('Recently Played'), findsOneWidget);
    expect(find.bySemanticsLabel('Open Favorites'), findsOneWidget);
    expect(find.bySemanticsLabel('Open Sunday Kitchen'), findsOneWidget);
    expect(find.bySemanticsLabel('Open Long Drive'), findsOneWidget);
    expect(find.textContaining('Jo'), findsOneWidget);
  });

  testWidgets('a playlist heading is announced apart from its records', (
    tester,
  ) async {
    await _pump(
      tester,
      size: const Size(390, 1600),
      playlists: () async => const [Playlist(id: 'p1', name: 'Kitchen')],
    );
    final heading = tester.getSemantics(
      find.bySemanticsLabel('Open Kitchen').last,
    );
    expect(heading.rect.height, 48);
  });

  testWidgets('one failed shelf keeps the others and can be retried', (
    tester,
  ) async {
    var attempts = 0;
    await _pump(
      tester,
      favorites: () {
        attempts++;
        if (attempts == 1) throw StateError('offline');
        return _songs;
      },
    );
    expect(find.text('Failed to Load Favorites'), findsOneWidget);
    expect(find.bySemanticsLabel('Play Kite Weather'), findsOneWidget);
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(attempts, 2);
    expect(find.byType(RecordRack), findsOneWidget);
  });

  testWidgets('empty shelves explain themselves and offer the library', (
    tester,
  ) async {
    await _pump(
      tester,
      size: const Size(390, 1000),
      history: () => const [],
      favorites: () => const [],
    );
    expect(
      find.text('Pick a song from your library to start playing'),
      findsOneWidget,
    );
    expect(find.text('Browse Library'), findsOneWidget);
    expect(
      find.text('Browse your library and add songs you love'),
      findsOneWidget,
    );
    expect(find.text('Search Songs'), findsOneWidget);
    // The bookshelf stays, with a box in the middle of every shelf.
    expect(find.byType(RecordShelf), findsNWidgets(3));
    expect(find.byType(ListeningShelf), findsNWidgets(3));
    for (final text in [
      'Pick a song from your library to start playing',
      'Browse Library',
      'Put songs together in a list of your own',
    ]) {
      expect(tester.getCenter(find.text(text)).dx, moreOrLessEquals(195));
    }
    await tester.tap(find.text('New Playlist'));
    await tester.pumpAndSettle();
    expect(find.byType(CreatePlaylistDialog), findsOneWidget);
  });

  testWidgets('an empty shelf is as tall as one with records', (tester) async {
    // The letters of the test font are about twice as wide as real ones.
    await _pump(tester, textScale: 0.6);
    final loaded = tester.getTopLeft(find.text('Playlists')).dy;
    await _pump(tester, textScale: 0.6, favorites: () => const []);
    expect(
      tester.getTopLeft(find.text('Playlists')).dy,
      moreOrLessEquals(loaded, epsilon: 4),
    );
  });

  testWidgets('an empty playlist only offers songs to those who may add them', (
    tester,
  ) async {
    await _pump(
      tester,
      size: const Size(390, 1200),
      playlists: () async => const [
        Playlist(id: 'p1', name: 'Mine', canEdit: true),
        Playlist(id: 'p2', name: 'Theirs', canEdit: false, ownerName: 'Ada'),
      ],
      detail: (id) => PlaylistDetail(id: id, name: id),
    );
    expect(find.byType(ListeningShelf), findsNWidgets(2));
    expect(find.text('Browse Library'), findsOneWidget);
    expect(find.textContaining('Ada'), findsOneWidget);
  });

  testWidgets('a long name moves below the greeting', (tester) async {
    const name = 'someone_with_a_long_name';
    await _pump(tester, size: const Size(320, 700), username: name);
    expect(find.text(name), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp(', $name\$')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('loading shelves are as tall as loaded ones', (tester) async {
    final pending = Completer<List<Track>>();
    await _pump(tester, history: () => pending.future);
    final loading = tester.getTopLeft(find.text('Favorites')).dy;
    pending.complete(_songs);
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.text('Favorites')).dy, loading);
  });

  testWidgets('a new playlist can be made, also when the list failed', (
    tester,
  ) async {
    await _pump(
      tester,
      size: const Size(390, 1200),
      playlists: () async => throw StateError('offline'),
    );
    expect(
      find.text('Failed to load playlists. Please try again.'),
      findsOneWidget,
    );
    expect(find.text('Retry'), findsOneWidget);
    await tester.tap(find.text('New Playlist'));
    await tester.pumpAndSettle();
    expect(find.byType(CreatePlaylistDialog), findsOneWidget);
  });

  testWidgets('the ring shows only while a song is loaded', (tester) async {
    await _pump(tester);
    expect(find.bySemanticsLabel(RegExp('^Open player')), findsNothing);
    await _pump(tester, current: _songs.first);
    expect(
      find.bySemanticsLabel('Open player: Salt on the Window'),
      findsOneWidget,
    );
    expect(tester.getSize(find.byType(NowPlayingRing)), const Size.square(48));
  });

  testWidgets('fits small phones, large text and the light theme', (
    tester,
  ) async {
    for (final theme in [AppTheme.dark, AppTheme.light]) {
      for (final (size, scale) in [
        (const Size(320, 568), 1.0),
        (const Size(320, 568), 2.0),
        (const Size(390, 844), 3.0),
      ]) {
        await _pump(
          tester,
          size: size,
          textScale: scale,
          theme: theme,
          current: _songs.first,
          history: () => const [],
          favorites: () => throw StateError('offline'),
          playlists: () async => const [Playlist(id: 'p1', name: 'Kitchen')],
        );
        expect(tester.takeException(), isNull, reason: '$size at $scale');
      }
    }
  });
}
