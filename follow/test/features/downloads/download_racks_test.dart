import 'package:auto_route/auto_route.dart';
import 'package:background_downloader/background_downloader.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:follow/core/l10n/l10n.dart';
import 'package:follow/core/theme/app_theme.dart';
import 'package:follow/core/theme/follow_theme_tokens.dart';
import 'package:follow/data/models/track.dart';
import 'package:follow/data/providers/audio_provider.dart';
import 'package:follow/data/providers/download_provider.dart';
import 'package:follow/features/downloads/downloads_page.dart';
import 'package:follow/router/app_router.dart';
import 'package:follow/shared/widgets/orbit/song_row.dart';
import 'package:follow/shared/widgets/states/app_state_kind.dart';
import 'package:follow/shared/widgets/states/app_state_view.dart';

final _songs = [
  for (var i = 0; i < 20; i++)
    Track(
      id: 's$i',
      title: 'Song $i',
      durationSeconds: 180,
      audioVersion: 'v1',
      artist: const Artist(id: 'ines', name: 'Ines Varga'),
      isDownloaded: true,
    ),
];

DownloadTaskInfo _task(String id, TaskStatus status, [double progress = 0]) =>
    DownloadTaskInfo(
      trackId: id,
      trackTitle: 'Task $id',
      progress: progress,
      status: status,
    );

class _Manager extends DownloadManager {
  _Manager(this.tasks);
  final List<DownloadTaskInfo> tasks;
  final calls = <String>[];
  bool fails = false;

  @override
  Map<String, DownloadTaskInfo> build() => {
    for (final task in tasks) task.trackId: task,
  };
  @override
  Future<void> pauseDownload(String id) async => calls.add('pause $id');
  @override
  Future<void> resumeDownload(String id) async => calls.add('resume $id');
  @override
  Future<void> retryDownload(String id) async => calls.add('retry $id');
  @override
  Future<void> cancelDownload(String id) async => calls.add('cancel $id');
  @override
  Future<void> downloadTrack(Track track) async =>
      calls.add('download ${track.id} ${track.audioVersion}');
  @override
  Future<void> deleteDownloadedTrack(String id) async {
    if (fails) throw StateError('busy');
    calls.add('delete $id');
  }
}

class _Saved extends DownloadedTracks {
  _Saved(this.load);
  final Future<List<Track>> Function() load;
  int refreshes = 0;
  @override
  Future<List<Track>> build() => load();
  @override
  Future<void> refresh() async => refreshes++;
}

class _Audio extends Fake implements AudioPlayerService {
  final calls = <String>[];
  @override
  Future<void> playAll(List<Track> tracks, {int startIndex = 0}) async =>
      calls.add('${tracks.length} from $startIndex');
}

class _Favorite extends IsFavorite {
  @override
  Future<bool> build(String? trackId) async => false;
}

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

typedef _Harness = ({
  _Manager manager,
  _Saved saved,
  _Audio audio,
  _Router router,
});

Future<_Harness> _pump(
  WidgetTester tester, {
  List<DownloadTaskInfo> tasks = const [],
  Future<List<Track>> Function()? saved,
  Map<String, Track> server = const {},
  bool openSaved = false,
  Size size = const Size(390, 844),
  double textScale = 1,
  ThemeData? theme,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  final harness = (
    manager: _Manager(tasks),
    saved: _Saved(saved ?? () async => _songs),
    audio: _Audio(),
    router: _Router(
      Builder(
        builder: (context) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(textScale),
            padding: const EdgeInsets.only(top: 47, bottom: 112),
          ),
          child: const DownloadsPage(),
        ),
      ),
    ),
  );
  await tester.pumpWidget(
    ProviderScope(
      retry: (_, _) => null,
      overrides: [
        downloadManagerProvider.overrideWith(() => harness.manager),
        downloadedTracksProvider.overrideWith(() => harness.saved),
        downloadedTracksServerMapProvider.overrideWithValue(AsyncData(server)),
        isTrackDownloadedProvider.overrideWith((ref, id) async => true),
        isFavoriteProvider.overrideWith2((_) => _Favorite()),
        audioPlayerServiceProvider.overrideWithValue(harness.audio),
        currentTrackProvider.overrideWithValue(null),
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
        routerConfig: harness.router.config(),
      ),
    ),
  );
  await tester.pumpAndSettle();
  if (openSaved) {
    await tester.tap(find.widgetWithText(Tab, 'Downloaded'));
    await tester.pumpAndSettle();
  }
  return harness;
}

Future<void> _loadFont() async {
  final loader = FontLoader(AppTheme.fontFamily)
    ..addFont(rootBundle.load('assets/fonts/Jost.ttf'));
  await loader.load();
}

void main() {
  setUpAll(_loadFont);

  final tasks = [
    _task('run', TaskStatus.running, 0.62),
    _task('wait', TaskStatus.enqueued),
    _task('hold', TaskStatus.paused, 0.41),
    _task('fail', TaskStatus.failed),
    _task('done', TaskStatus.complete, 1),
  ];

  testWidgets('each download shows how far it is and what can be done', (
    tester,
  ) async {
    final harness = await _pump(tester, tasks: tasks);
    expect(find.text('62%'), findsOneWidget);
    expect(find.text('41%'), findsOneWidget);
    expect(find.text('Queued'), findsOneWidget);
    expect(find.text('Task done'), findsNothing);
    expect(find.byIcon(Icons.priority_high_rounded), findsOneWidget);
    for (final label in [
      'Pause Task run',
      'Resume Task hold',
      'Retry Task fail',
      'Cancel Task wait',
    ]) {
      await tester.tap(find.byTooltip(label));
    }
    expect(harness.manager.calls, [
      'pause run',
      'resume hold',
      'retry fail',
      'cancel wait',
    ]);
  });

  testWidgets('screen readers hear one line for each download', (tester) async {
    final handle = tester.ensureSemantics();
    await _pump(tester, tasks: tasks);
    final labels = [
      for (final node in tester.semantics.simulatedAccessibilityTraversal())
        node.label,
    ];
    expect(
      labels,
      containsAll([
        'Task run, Downloading, 62%',
        'Task wait, Queued, 0%',
        'Task fail, Failed',
      ]),
    );
    handle.dispose();
  });

  testWidgets('pulling out a record brings its row up', (tester) async {
    await _pump(tester, openSaved: true);
    await tester.tap(find.bySemanticsLabel('Pull out Song 5'));
    await tester.pumpAndSettle();
    final row = find.widgetWithText(CollectionSongRow, 'Song 5');
    expect(tester.widget<CollectionSongRow>(row).highlighted, isTrue);
    final line = tester.getBottomLeft(find.byTooltip('Play All')).dy;
    expect(tester.getTopLeft(row).dy, inInclusiveRange(line, line + 40));
  });

  testWidgets('plays all, one row or the pulled out record', (tester) async {
    final harness = await _pump(tester, openSaved: true);
    expect(find.text('20 songs'), findsOneWidget);
    await tester.tap(find.byTooltip('Play All'));
    await tester.tap(find.widgetWithText(CollectionSongRow, 'Song 2'));
    await tester.tap(find.bySemanticsLabel('Play Song 0').first);
    await tester.pumpAndSettle();
    expect(harness.audio.calls, ['20 from 0', '20 from 2', '20 from 0']);
    expect(harness.router.opened, everyElement(isA<PlayerRoute>()));
    expect(harness.router.opened, hasLength(3));
  });

  testWidgets('a newer version can be downloaded', (tester) async {
    final harness = await _pump(
      tester,
      openSaved: true,
      server: {
        's1': _songs[1].copyWith(audioVersion: 'v2'),
        's2': _songs[2].copyWith(audioVersion: 'v2'),
      },
      tasks: [_task('s2', TaskStatus.running, 0.1)],
    );
    expect(find.text('New audio version available'), findsNWidgets(2));
    // Song 2 is on its way already.
    expect(find.byTooltip('Update download of Song 2'), findsNothing);
    await tester.tap(find.byTooltip('Update download of Song 1'));
    await tester.pump();
    expect(harness.manager.calls, ['download s1 v2']);
    expect(find.text('Added to download queue'), findsOneWidget);
  });

  testWidgets('deleting asks first and reports what happened', (tester) async {
    final harness = await _pump(tester, openSaved: true);
    await tester.tap(find.byTooltip('Delete download of Song 1'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(harness.manager.calls, isEmpty);

    Future<void> delete() async {
      await tester.tap(find.byTooltip('Delete download of Song 1'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
    }

    await delete();
    expect(harness.manager.calls, ['delete s1']);
    expect(find.text('Downloaded file deleted'), findsOneWidget);
    await tester.pumpAndSettle(const Duration(seconds: 5));
    harness.manager.fails = true;
    await delete();
    expect(find.text('Failed to delete downloaded file'), findsOneWidget);
  });

  testWidgets('both tabs say so when there is nothing', (tester) async {
    final harness = await _pump(tester, saved: () async => const []);
    expect(find.text('No Active Downloads'), findsOneWidget);
    expect(find.text('Browse Library'), findsOneWidget);
    await tester.tap(find.widgetWithText(Tab, 'Downloaded'));
    await tester.pumpAndSettle();
    expect(find.text('No Downloaded Music'), findsOneWidget);
    expect(find.byTooltip('Play All'), findsNothing);
    await tester.fling(
      find.text('No Downloaded Music'),
      const Offset(0, 300),
      1000,
    );
    await tester.pumpAndSettle();
    expect(harness.saved.refreshes, 1);
  });

  testWidgets('a failure can be tried again', (tester) async {
    final harness = await _pump(
      tester,
      saved: () async => throw StateError('disk'),
      openSaved: true,
    );
    final state = tester.widget<AppStateView>(find.byType(AppStateView));
    expect(state.kind, AppStateKind.failure);
    await tester.tap(find.text('Retry'));
    expect(harness.saved.refreshes, 1);
  });

  for (final (name, size, scale) in const [
    ('a small phone', Size(320, 568), 1.0),
    ('a phone on its side', Size(667, 375), 1.0),
    ('large text', Size(390, 844), 2.0),
  ]) {
    testWidgets('both tabs fit $name', (tester) async {
      await _pump(
        tester,
        tasks: tasks,
        size: size,
        textScale: scale,
        theme: AppTheme.light,
        server: {'s0': _songs[0].copyWith(audioVersion: 'v2')},
      );
      expect(tester.takeException(), isNull);
      await tester.tap(find.widgetWithText(Tab, 'Downloaded'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('failed downloads stand out in both themes', (tester) async {
    for (final (theme, tokens) in [
      (AppTheme.dark, FollowThemeTokens.dark),
      (AppTheme.light, FollowThemeTokens.light),
    ]) {
      await _pump(tester, tasks: tasks, theme: theme);
      expect(
        tester.widget<Text>(find.text('Failed')).style?.color,
        tokens.error,
      );
      await tester.pumpWidget(const SizedBox());
    }
  });
}
