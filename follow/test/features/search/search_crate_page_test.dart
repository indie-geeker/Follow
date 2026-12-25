import 'dart:async';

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
import 'package:follow/data/providers/api_provider.dart';
import 'package:follow/data/providers/audio_provider.dart';
import 'package:follow/data/providers/connectivity_provider.dart';
import 'package:follow/data/providers/download_provider.dart';
import 'package:follow/data/providers/saved_library_provider.dart';
import 'package:follow/data/providers/track_provider.dart';
import 'package:follow/data/services/api/api_service.dart';
import 'package:follow/features/search/providers/search_provider.dart';
import 'package:follow/features/search/search_page.dart';
import 'package:follow/features/search/widgets/search_crate_page.dart';
import 'package:follow/shared/widgets/orbit/album_stage.dart';
import 'package:follow/shared/widgets/orbit/record_crate.dart';
import 'package:follow/shared/widgets/orbit/vertical_title.dart';
import 'package:follow/shared/widgets/orbit/sleeve.dart';

const _ines = Artist(id: 'ines', name: 'Ines Varga');
const _tomo = Artist(id: 'tomo', name: 'Tomo Arai');
final _library = [
  const Track(id: 'salt', title: 'Salt on the Window', artist: _ines),
  const Track(id: 'moss', title: 'Moss Garden', artist: _tomo),
  const Track(id: 'comet', title: 'Slow Comet', artist: _ines),
  const Track(id: 'omen', title: 'Omen', artist: _ines),
  for (var i = 0; i < 116; i++)
    Track(id: 's$i', title: 'Song $i', artist: _tomo),
];

class _Api extends ApiService {
  bool fails = false;
  Completer<void>? gate;
  final searches = <String?>[];

  @override
  Future<TrackListResponse> getTracks({
    int page = 1,
    int pageSize = 20,
    String? search,
    String? artistId,
    String? albumId,
    TrackFilter filter = const TrackFilter(),
  }) async {
    searches.add(search);
    if (search != null) await gate?.future;
    if (fails) throw StateError('offline');
    final wanted = (search ?? '').toLowerCase();
    final all = _library
        .where(
          (track) => '${track.title}\n${track.artist!.name}'
              .toLowerCase()
              .contains(wanted),
        )
        .toList();
    return TrackListResponse(
      tracks: all.skip((page - 1) * pageSize).take(pageSize).toList(),
      totalCount: all.length,
      page: page,
      pageSize: pageSize,
      totalPages: (all.length / pageSize).ceil(),
    );
  }
}

class _Offline extends ServerOffline {
  _Offline(this.offline);
  final bool offline;
  @override
  bool build() => offline;
}

class _Router extends RootStackRouter {
  int leaves = 0;
  @override
  List<AutoRoute> get routes => [
    NamedRouteDef(
      name: 'Test',
      initial: true,
      builder: (_, _) => const SearchPage(),
    ),
  ];
  @override
  Future<bool> maybePop<T extends Object?>([T? result]) async {
    leaves++;
    return true;
  }
}

Future<({_Api api, _Router router})> _pump(
  WidgetTester tester, {
  _Api? api,
  bool reduceMotion = true,
  Size size = const Size(390, 844),
  double textScale = 1,
  ThemeData? theme,
  List<Track>? savedWhileOffline,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  tester.platformDispatcher.accessibilityFeaturesTestValue =
      FakeAccessibilityFeatures(disableAnimations: reduceMotion);
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearAllTestValues);
  final server = api ?? _Api();
  final router = _Router();
  await tester.pumpWidget(
    ProviderScope(
      key: UniqueKey(),
      retry: (_, _) => null,
      overrides: [
        apiServiceProvider.overrideWithValue(server),
        serverOfflineProvider.overrideWith(
          () => _Offline(savedWhileOffline != null),
        ),
        savedLibraryProvider.overrideWith(
          (ref) async => savedWhileOffline ?? const [],
        ),
        favoritesProvider.overrideWith((ref) async => const []),
        currentTrackProvider.overrideWithValue(null),
        isTrackDownloadedProvider.overrideWith((ref, id) async => false),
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
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
  return (api: server, router: router);
}

/// Types [text] and waits for the answer.
Future<void> _type(WidgetTester tester, String text) async {
  await tester.enterText(find.byType(TextField), text);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 350));
  await tester.pump(const Duration(milliseconds: 50));
}

RecordCrate _crate(WidgetTester tester) =>
    tester.widget(find.byType(RecordCrate));

Finder _record(String title) => find.byWidgetPredicate(
  (widget) =>
      widget is Semantics &&
      (widget.properties.label?.startsWith('Play $title,') ?? false),
);

Finder _spine(String title) => find.byWidgetPredicate(
  (widget) =>
      widget is Semantics && widget.properties.label == 'Pull out $title',
);

double _top(WidgetTester tester, String title) =>
    tester.getTopLeft(_spine(title)).dy -
    tester.getTopLeft(find.byType(RecordCrate)).dy;

void main() {
  setUpAll(() async {
    await (FontLoader(
      AppTheme.fontFamily,
    )..addFont(rootBundle.load('assets/fonts/Jost.ttf'))).load();
  });

  testWidgets('wide screens keep their own page', (tester) async {
    await _pump(tester, size: const Size(1000, 800));
    expect(find.byType(SearchCratePage), findsNothing);
    await _pump(tester);
    expect(find.byType(SearchCratePage), findsOneWidget);
  });

  testWidgets('starts with the whole library in the crate', (tester) async {
    final api = (await _pump(tester)).api;
    expect(find.text('120 songs in the crate'), findsOneWidget);
    expect(find.text('Find a song'), findsOneWidget);
    expect(_crate(tester).tracks, hasLength(50));

    for (var i = 0; i < 12; i++) {
      await tester.drag(find.byType(RecordCrate), const Offset(-600, 0));
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(_crate(tester).tracks, hasLength(120));
    expect(api.searches, everyElement(isNull));
  });

  testWidgets('a pulled record shows its cover without typing', (tester) async {
    await _pump(tester);
    await tester.tap(_spine('Moss Garden'));
    await tester.pump();
    expect(_record('Moss Garden'), findsOneWidget);
    expect(find.text('Find a song'), findsNothing);
    expect(_top(tester, 'Moss Garden'), 4);
    expect(
      tester.widget<TextField>(find.byType(TextField)).focusNode?.hasFocus,
      isFalse,
    );
  });

  testWidgets('a record is not built again on each step of its way', (
    tester,
  ) async {
    await _pump(tester, reduceMotion: false);
    await _type(tester, 'slow com');
    Widget title() => tester.widget(
      find.byWidgetPredicate(
        (widget) => widget is VerticalTitle && widget.title == 'Slow Comet',
      ),
    );
    final before = title();
    final top = _top(tester, 'Slow Comet');
    await tester.pump(const Duration(milliseconds: 32));
    expect(_top(tester, 'Slow Comet'), isNot(top));
    expect(title(), same(before));
  });

  testWidgets('matches rise and the best title is pulled out', (tester) async {
    await _pump(tester);
    await _type(tester, 'OM');
    // Tomo Arai has 117 songs, all of them found by the artist's name.
    expect(find.text('119 songs found'), findsOneWidget);
    // "Omen" has it at the start, "Slow Comet" in the middle.
    expect(_record('Omen'), findsOneWidget);
    expect(_crate(tester).selectedId, 'omen');

    await _type(tester, 'slow com');
    expect(find.text('1 song found'), findsOneWidget);
    expect(_record('Slow Comet'), findsOneWidget);
    expect(_top(tester, 'Slow Comet'), 4);
    // The rest of the crate is filled with records that stay down.
    expect(_crate(tester).sunk, isNotEmpty);
    expect(_crate(tester).sunk.any((track) => track.id == 'comet'), isFalse);
    final marked = tester.widgetList<RichText>(find.byType(RichText)).expand((
      text,
    ) {
      final parts = <String>[];
      text.text.visitChildren((span) {
        if (span is TextSpan &&
            span.style?.color == FollowThemeTokens.dark.brandPrimary) {
          parts.add(span.text ?? '');
        }
        return true;
      });
      return parts;
    });
    expect(marked, contains('Slow Com'));
  });

  testWidgets('pulling another match keeps it while more are loaded', (
    tester,
  ) async {
    await _pump(tester);
    await _type(tester, 'song');
    expect(_crate(tester).tracks, hasLength(20));
    expect(_record('Song 0'), findsOneWidget);
    await tester.tap(_spine('Song 2'));
    await tester.pump();
    expect(_record('Song 2'), findsOneWidget);
    await tester.drag(find.byType(RecordCrate), const Offset(-500, 0));
    await tester.pump(const Duration(milliseconds: 100));
    expect(_crate(tester).tracks.length, greaterThan(20));
    expect(_record('Song 2'), findsOneWidget);
  });

  testWidgets('the last result stays until the next one is there', (
    tester,
  ) async {
    final api = (await _pump(tester)).api;
    await _type(tester, 'moss');
    api.gate = Completer();
    await _type(tester, 'omen');
    expect(find.text('Searching…'), findsOneWidget);
    expect(_record('Moss Garden'), findsOneWidget);
    api.gate!.complete();
    await tester.pump();
    await tester.pump();
    expect(_record('Omen'), findsOneWidget);
    expect(find.text('Searching…'), findsNothing);
  });

  testWidgets('nothing found, clearing and leaving', (tester) async {
    final router = (await _pump(tester)).router;
    await _type(tester, 'zzz');
    expect(find.text('No matching songs'), findsOneWidget);
    expect(find.text('Nothing found'), findsOneWidget);
    // Records that are down are not offered to screen readers.
    expect(
      tester.semantics.simulatedAccessibilityTraversal().where(
        (node) => node.label.startsWith('Pull out'),
      ),
      isEmpty,
    );
    expect(find.text('Retry'), findsNothing);

    await tester.tap(find.byTooltip('Clear search'));
    await tester.pump();
    expect(find.text('Find a song'), findsOneWidget);
    expect(find.text('120 songs in the crate'), findsOneWidget);
    expect(find.byTooltip('Clear search'), findsNothing);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(SearchCratePage)),
    );
    expect(container.read(searchQueryProvider), isEmpty);

    await tester.tap(find.text('Cancel'));
    expect(router.leaves, 1);
  });

  for (final (platform, searches) in [
    (TargetPlatform.iOS, false),
    (TargetPlatform.android, true),
  ]) {
    testWidgets('unfinished words on ${platform.name}', (tester) async {
      await _pump(tester, theme: AppTheme.dark.copyWith(platform: platform));
      await tester.showKeyboard(find.byType(TextField));
      Future<void> enter(TextEditingValue value) async {
        tester.testTextInput.updateEditingValue(value);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        await tester.pump(const Duration(milliseconds: 50));
      }

      await enter(
        const TextEditingValue(
          text: 'moss',
          selection: TextSelection.collapsed(offset: 4),
          composing: TextRange(start: 0, end: 4),
        ),
      );
      expect(_record('Moss Garden'), searches ? findsOneWidget : findsNothing);
      await enter(
        const TextEditingValue(
          text: 'moss',
          selection: TextSelection.collapsed(offset: 4),
        ),
      );
      expect(_record('Moss Garden'), findsOneWidget);
    });
  }

  testWidgets('a failed search can be tried again', (tester) async {
    final api = (await _pump(tester)).api..fails = true;
    await _type(tester, 'moss');
    expect(find.text('Search Failed'), findsNWidgets(2));
    api.fails = false;
    await tester.tap(find.text('Retry'));
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump(const Duration(milliseconds: 50));
    expect(_record('Moss Garden'), findsOneWidget);
    expect(find.text('Retry'), findsNothing);
  });

  testWidgets('a library that did not load can be tried again', (tester) async {
    final api = (await _pump(tester, api: _Api()..fails = true)).api;
    expect(find.text('Failed to Load Library'), findsOneWidget);
    expect(find.byType(RecordCrate), findsNothing);
    api.fails = false;
    await tester.tap(find.text('Retry'));
    await tester.pump();
    await tester.pump();
    expect(find.text('120 songs in the crate'), findsOneWidget);
  });

  testWidgets('without a server the saved songs are in the crate', (
    tester,
  ) async {
    await _pump(
      tester,
      api: _Api()..fails = true,
      savedWhileOffline: _library.take(4).toList(),
    );
    expect(find.text('4 saved songs'), findsOneWidget);
    expect(_crate(tester).tracks, hasLength(4));

    await _type(tester, 'moss');
    expect(find.text('1 song found'), findsOneWidget);
    expect(_record('Moss Garden'), findsOneWidget);

    await _type(tester, 'zzz');
    expect(find.text('No matching songs'), findsOneWidget);
    expect(find.textContaining('only songs saved'), findsOneWidget);
    expect(find.byType(RecordCrate), findsOneWidget);
  });

  testWidgets('without a server and saved songs, words replace the crate', (
    tester,
  ) async {
    final api = (await _pump(
      tester,
      api: _Api()..fails = true,
      savedWhileOffline: const [],
    )).api;
    expect(find.text("Can't reach the server"), findsOneWidget);
    expect(find.byType(RecordCrate), findsNothing);
    await _type(tester, 'moss');
    expect(find.text("Can't reach the server"), findsOneWidget);
    expect(find.text('Retry'), findsOneWidget);
    expect(find.byType(RecordCrate), findsNothing);

    await _type(tester, '');
    api.fails = false;
    await tester.tap(find.text('Retry'));
    await tester.pump();
    await tester.pump();
    expect(find.text('120 songs in the crate'), findsOneWidget);
  });

  testWidgets('more matches that did not load can be tried again', (
    tester,
  ) async {
    final api = (await _pump(tester)).api;
    await _type(tester, 'song');
    api.fails = true;
    await tester.drag(find.byType(RecordCrate), const Offset(-500, 0));
    await tester.pump(const Duration(milliseconds: 100));
    expect(_crate(tester).tracks, hasLength(20));
    api.fails = false;
    await tester.tap(find.text('Retry'));
    await tester.pump();
    await tester.pump();
    expect(_crate(tester).tracks, hasLength(40));
    expect(find.text('Retry'), findsNothing);
  });

  testWidgets('the best match is above the keyboard, and nothing else moves', (
    tester,
  ) async {
    await _pump(tester);
    await _type(tester, 'moss');
    expect(find.byType(AlbumStage), findsOneWidget);
    final crate = tester.getRect(find.byType(RecordCrate));
    final field = tester.getRect(find.byType(TextField));

    tester.view.viewInsets = const FakeViewPadding(bottom: 336);
    await tester.pump();
    await tester.pump();
    expect(find.byType(AlbumStage), findsNothing);
    expect(
      tester.getRect(find.byType(SleeveCover)).bottom,
      lessThan(844 - 336),
    );
    expect(tester.getRect(find.byType(RecordCrate)), crate);
    expect(tester.getRect(find.byType(TextField)), field);
  });

  testWidgets('records sink before others rise, one after another', (
    tester,
  ) async {
    await _pump(tester, reduceMotion: false);
    await tester.pump(const Duration(seconds: 1));
    expect(_top(tester, 'Salt on the Window'), lessThan(21));
    await tester.enterText(find.byType(TextField), 'song 5');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 310));
    await tester.pump(const Duration(milliseconds: 20));
    // The old record is still there, on its way down.
    await tester.pump(const Duration(milliseconds: 80));
    expect(_top(tester, 'Salt on the Window'), greaterThan(21));
    expect(_spine('Song 50'), findsNothing);
    await tester.pump(const Duration(milliseconds: 70));
    await tester.pump(const Duration(milliseconds: 150));
    expect(_top(tester, 'Song 50'), lessThan(_top(tester, 'Song 55')));
    await tester.pump(const Duration(seconds: 1));
    expect(_top(tester, 'Song 5'), 4);
    expect(_top(tester, 'Song 55'), inInclusiveRange(12, 20));
    // Leaves no moving record behind.
    await tester.pumpWidget(const SizedBox());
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
        await _pump(tester, size: size, textScale: scale, theme: theme);
        for (final text in ['', 'song', 'zzz']) {
          await _type(tester, text);
          for (final keyboard in [0.0, 220.0]) {
            tester.view.viewInsets = FakeViewPadding(bottom: keyboard);
            await tester.pump();
            await tester.pump();
            expect(tester.takeException(), isNull);
          }
          tester.view.viewInsets = FakeViewPadding.zero;
          await tester.pump();
        }
        await _type(tester, 'moss');
        await tester.ensureVisible(_record('Moss Garden'));
        await tester.pump();
        expect(tester.takeException(), isNull);
      });
    }
  }
}
