import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:follow/core/l10n/l10n.dart';
import 'package:follow/core/theme/app_theme.dart';
import 'package:follow/data/models/track.dart';
import 'package:follow/data/models/track_filter.dart';
import 'package:follow/data/providers/api_provider.dart';
import 'package:follow/data/providers/track_filter_provider.dart';
import 'package:follow/data/services/api/api_service.dart';
import 'package:follow/features/library/library_page.dart';
import 'package:follow/shared/widgets/states/app_state_kind.dart';
import 'package:follow/shared/widgets/states/app_state_view.dart';

void main() {
  testWidgets('hides the controls when the server cannot filter', (
    tester,
  ) async {
    await _pump(tester, _EmptyApi(), supported: false);

    expect(find.byType(FilterChip), findsNothing);
    expect(find.byType(ActionChip), findsNothing);
  });

  testWidgets('no matches offers to clear instead of an empty library', (
    tester,
  ) async {
    final container = await _pump(tester, _EmptyApi());
    expect(_state(tester).kind, AppStateKind.emptyLibrary);

    await tester.tap(find.widgetWithText(FilterChip, '无损'));
    await tester.pumpAndSettle();
    expect(_state(tester).kind, AppStateKind.noResults);
    expect(find.text('0 首歌曲'), findsOneWidget);

    final clear = find.widgetWithText(FilledButton, '清除筛选');
    await tester.ensureVisible(clear);
    await tester.pumpAndSettle();
    await tester.tap(clear);
    await tester.pumpAndSettle();
    expect(container.read(trackFilterProvider), const TrackFilter());
    expect(_state(tester).kind, AppStateKind.emptyLibrary);
  });

  testWidgets('sort sheet changes the order', (tester) async {
    final container = await _pump(tester, _EmptyApi());

    await tester.tap(find.widgetWithText(ActionChip, '最近添加'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ListTile, '歌名'));
    await tester.pumpAndSettle();

    expect(container.read(trackFilterProvider).sort, TrackSort.title);
    expect(find.widgetWithText(ActionChip, '歌名'), findsOneWidget);
  });

  testWidgets('tag sheet applies once and dismissing changes nothing', (
    tester,
  ) async {
    final api = _EmptyApi();
    final container = await _pump(tester, api);
    final before = api.trackRequests;

    await tester.tap(find.widgetWithText(FilterChip, '标签'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilterChip, 'Pop (2)'));
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    expect(container.read(trackFilterProvider).tagIds, isEmpty);

    await tester.tap(find.widgetWithText(FilterChip, '标签'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilterChip, 'Pop (2)'));
    await tester.tap(find.widgetWithText(FilterChip, 'Night (1)'));
    await tester.pumpAndSettle();
    expect(api.trackRequests, before);
    await tester.tap(find.widgetWithText(FilledButton, '应用'));
    await tester.pumpAndSettle();

    expect(container.read(trackFilterProvider).tagIds, {'pop', 'night'});
    expect(api.trackRequests, before + 1);
    expect(find.widgetWithText(FilterChip, '标签（2）'), findsOneWidget);
  });
}

AppStateView _state(WidgetTester tester) =>
    tester.widget<AppStateView>(find.byType(AppStateView));

Future<ProviderContainer> _pump(
  WidgetTester tester,
  ApiService api, {
  bool supported = true,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(390, 844);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        apiServiceProvider.overrideWithValue(api),
        trackFiltersSupportedProvider.overrideWith((ref) async => supported),
      ],
      child: MaterialApp(
        theme: AppTheme.light,
        locale: const Locale('zh', 'CN'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        home: const LibraryPage(),
      ),
    ),
  );
  await tester.pumpAndSettle();
  // Phones open on the albums.
  await tester.tap(find.widgetWithText(Tab, '曲目'));
  await tester.pumpAndSettle();
  return ProviderScope.containerOf(tester.element(find.byType(LibraryPage)));
}

class _EmptyApi extends ApiService {
  _EmptyApi() : super(dio: Dio());

  int trackRequests = 0;

  @override
  Future<TrackListResponse> getTracks({
    int page = 1,
    int pageSize = 20,
    String? search,
    String? artistId,
    String? albumId,
    TrackFilter filter = const TrackFilter(),
  }) async {
    trackRequests++;
    return TrackListResponse(
      tracks: const [],
      totalCount: 0,
      page: page,
      pageSize: pageSize,
      totalPages: 0,
    );
  }

  @override
  Future<List<TrackTag>> getTags() async => const [
    TrackTag(id: 'pop', name: 'Pop', category: '风格', trackCount: 2),
    TrackTag(id: 'night', name: 'Night', trackCount: 1),
    TrackTag(id: 'unused', name: 'Unused'),
  ];

  @override
  Future<List<Artist>> getArtists() async => const [];

  @override
  Future<List<Album>> getAlbums() async => const [];
}
