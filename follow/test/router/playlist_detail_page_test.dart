import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:follow/core/theme/app_theme.dart';
import 'package:follow/data/models/track.dart';
import 'package:follow/data/providers/audio_provider.dart';
import 'package:follow/data/providers/api_provider.dart';
import 'package:follow/data/services/api/api_service.dart';
import 'package:follow/data/providers/playlist_provider.dart';
import 'package:follow/data/providers/track_provider.dart';
import 'package:follow/features/home/views/playlist_view.dart';
import 'package:follow/router/app_router.dart';

void main() {
  testWidgets('PlaylistDetailPage renders PlaylistView with loaded title', (
    tester,
  ) async {
    const detail = PlaylistDetail(
      id: 'pl-1',
      name: 'Night Drive',
      isPublic: false,
      canEdit: true,
      tracks: [Track(id: 't-1', title: 'Midnight City')],
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          playlistDetailProvider('pl-1').overrideWith((ref) async => detail),
          favoritesProvider.overrideWith((ref) async => const []),
          currentTrackProvider.overrideWithValue(null),
        ],
        child: MaterialApp(
          theme: AppTheme.dark,
          home: const PlaylistDetailPage(id: 'pl-1'),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(PlaylistView), findsOneWidget);
    expect(find.text('Night Drive'), findsOneWidget);
    expect(find.text('Midnight City'), findsOneWidget);
    expect(find.text('Playlist pl-1'), findsNothing);
  });

  testWidgets('owner can rename and share an empty playlist', (tester) async {
    final api = _PlaylistApi();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [apiServiceProvider.overrideWithValue(api)],
        child: MaterialApp(
          theme: AppTheme.dark,
          home: const PlaylistDetailPage(id: 'pl-1'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('管理歌单'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('编辑歌单'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).first, 'Updated');
    await tester.tap(find.byType(SwitchListTile));
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    expect(api.detail.isPublic, isTrue);
    expect(find.text('Updated'), findsOneWidget);
  });

  testWidgets('owner can save a reordered track list', (tester) async {
    final api = _PlaylistApi();
    api.detail = api.detail.copyWith(
      tracks: const [
        Track(id: 'first', title: 'First'),
        Track(id: 'second', title: 'Second'),
      ],
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          apiServiceProvider.overrideWithValue(api),
          favoritesProvider.overrideWith((_) async => const []),
          currentTrackProvider.overrideWithValue(null),
        ],
        child: MaterialApp(
          theme: AppTheme.dark,
          home: const PlaylistDetailPage(id: 'pl-1'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('管理歌单'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('调整曲目顺序'));
    await tester.pumpAndSettle();
    tester
        .widget<ReorderableListView>(find.byType(ReorderableListView))
        .onReorderItem!(0, 1);
    await tester.pumpAndSettle();
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    expect(api.detail.tracks.map((track) => track.id), ['second', 'first']);
    expect(
      tester.getTopLeft(find.text('Second')).dy,
      lessThan(tester.getTopLeft(find.text('First')).dy),
    );
  });

  testWidgets('deleting requires confirmation and reports completion', (
    tester,
  ) async {
    final api = _PlaylistApi();
    var notified = false;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [apiServiceProvider.overrideWithValue(api)],
        child: MaterialApp(
          theme: AppTheme.dark,
          home: Scaffold(
            body: PlaylistView(
              playlistId: 'pl-1',
              onDeleted: () => notified = true,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    Future<void> openDelete() async {
      await tester.tap(find.byTooltip('管理歌单'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('删除歌单'));
      await tester.pumpAndSettle();
    }

    await openDelete();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(api.deletedId, isNull);
    expect(notified, isFalse);

    await openDelete();
    await tester.tap(find.widgetWithText(FilledButton, '删除'));
    await tester.pumpAndSettle();
    expect(api.deletedId, 'pl-1');
    expect(notified, isTrue);
  });

  testWidgets('shared read-only playlist has no management control', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          playlistDetailProvider('pl-1').overrideWith(
            (_) async => const PlaylistDetail(
              id: 'pl-1',
              name: 'Shared',
              isPublic: true,
              canEdit: false,
            ),
          ),
        ],
        child: MaterialApp(
          theme: AppTheme.dark,
          home: const PlaylistDetailPage(id: 'pl-1'),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Shared'), findsOneWidget);
    expect(find.byTooltip('管理歌单'), findsNothing);
  });
}

class _PlaylistApi extends ApiService {
  String? deletedId;
  PlaylistDetail detail = const PlaylistDetail(
    id: 'pl-1',
    name: 'Original',
    canEdit: true,
  );

  @override
  Future<PlaylistDetail> getPlaylistById(String id) async => detail;

  @override
  Future<List<Playlist>> getPlaylists() async => [
    Playlist(id: detail.id, name: detail.name),
  ];

  @override
  Future<void> updatePlaylist(
    String id, {
    required String name,
    required String description,
    required bool isPublic,
  }) async {
    detail = detail.copyWith(
      name: name,
      description: description,
      isPublic: isPublic,
    );
  }

  @override
  Future<void> deletePlaylist(String id) async {
    deletedId = id;
  }

  @override
  Future<void> reorderPlaylist(String id, List<String> trackIds) async {
    final tracksById = {for (final track in detail.tracks) track.id: track};
    detail = detail.copyWith(
      tracks: trackIds.map((id) => tracksById[id]!).toList(),
    );
  }
}
