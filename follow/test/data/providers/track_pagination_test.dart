import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:follow/data/models/track.dart';
import 'package:follow/data/providers/api_provider.dart';
import 'package:follow/data/providers/track_provider.dart';
import 'package:follow/data/services/api/api_service.dart';

void main() {
  test('loads stable pages once and appends them in order', () async {
    final api = _PagedTrackApi();
    final container = ProviderContainer(
      overrides: [apiServiceProvider.overrideWithValue(api)],
    );
    addTearDown(container.dispose);
    final subscription = container.listen(tracksProvider, (_, __) {});
    addTearDown(subscription.close);

    expect((await container.read(tracksProvider.future)).map((t) => t.id), [
      'track-1',
    ]);

    await Future.wait([
      container.read(tracksProvider.notifier).loadMore(),
      container.read(tracksProvider.notifier).loadMore(),
    ]);

    expect(container.read(tracksProvider).value?.map((t) => t.id), [
      'track-1',
      'track-2',
    ]);
    expect(api.requestedPages, [1, 2]);
    expect(container.read(tracksProvider.notifier).hasMore, isFalse);
  });

  test('albumTracks and artistTracks fetch all pages beyond 100 tracks', () async {
    final api = _MultiPageCollectionTrackApi(totalPages: 3);
    final container = ProviderContainer(
      overrides: [apiServiceProvider.overrideWithValue(api)],
    );
    addTearDown(container.dispose);

    final albumResult = await container.read(albumTracksProvider('album-1').future);
    expect(albumResult.map((t) => t.id), [
      'album-1-p1',
      'album-1-p2',
      'album-1-p3',
    ]);
    expect(api.albumPages, [1, 2, 3]);

    final artistResult = await container.read(
      artistTracksProvider('artist-1').future,
    );
    expect(artistResult.map((t) => t.id), [
      'artist-1-p1',
      'artist-1-p2',
      'artist-1-p3',
    ]);
    expect(api.artistPages, [1, 2, 3]);
  });
}

class _MultiPageCollectionTrackApi extends ApiService {
  _MultiPageCollectionTrackApi({required this.totalPages}) : super(dio: Dio());

  final int totalPages;
  final albumPages = <int>[];
  final artistPages = <int>[];

  @override
  Future<TrackListResponse> getTracks({
    int page = 1,
    int pageSize = 20,
    String? search,
    String? artistId,
    String? albumId,
  }) async {
    expect(pageSize, 100);
    if (albumId != null) {
      albumPages.add(page);
      return TrackListResponse(
        tracks: [Track(id: '$albumId-p$page', title: 'Track $page')],
        totalCount: totalPages,
        page: page,
        pageSize: pageSize,
        totalPages: totalPages,
      );
    }
    if (artistId != null) {
      artistPages.add(page);
      return TrackListResponse(
        tracks: [Track(id: '$artistId-p$page', title: 'Track $page')],
        totalCount: totalPages,
        page: page,
        pageSize: pageSize,
        totalPages: totalPages,
      );
    }
    throw StateError('Unexpected unscoped getTracks call');
  }
}

class _PagedTrackApi extends ApiService {
  _PagedTrackApi() : super(dio: Dio());

  final requestedPages = <int>[];

  @override
  Future<TrackListResponse> getTracks({
    int page = 1,
    int pageSize = 20,
    String? search,
    String? artistId,
    String? albumId,
  }) async {
    requestedPages.add(page);
    await Future<void>.delayed(const Duration(milliseconds: 10));
    return TrackListResponse(
      tracks: [Track(id: 'track-$page', title: 'Track $page')],
      totalCount: 2,
      page: page,
      pageSize: pageSize,
      totalPages: 2,
    );
  }
}
