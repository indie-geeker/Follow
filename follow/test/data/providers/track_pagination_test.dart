import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:follow/data/models/track.dart';
import 'package:follow/data/models/track_filter.dart';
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

  test('stale loadMore completing after refresh does not corrupt _currentPage', () async {
    final page2Completer = Completer<TrackListResponse>();
    final api = _RaceTrackApi(page2Completer: page2Completer);
    final container = ProviderContainer(
      overrides: [apiServiceProvider.overrideWithValue(api)],
    );
    addTearDown(container.dispose);
    final subscription = container.listen(tracksProvider, (_, __) {});
    addTearDown(subscription.close);

    expect((await container.read(tracksProvider.future)).map((t) => t.id), ['p1']);

    // Start loadMore (page 2) which stays in flight.
    final staleLoadMore = container.read(tracksProvider.notifier).loadMore();

    // Refresh resets to page 1 while page 2 is still in flight.
    await container.read(tracksProvider.notifier).refresh();

    // Now the stale page 2 response arrives late.
    page2Completer.complete(
      TrackListResponse(
        tracks: const [Track(id: 'stale-p2', title: 'Stale P2')],
        totalCount: 3,
        page: 2,
        pageSize: 20,
        totalPages: 3,
      ),
    );
    await staleLoadMore;

    // Next loadMore after refresh must request page 2 (not skip to page 3).
    api.resolvePage2Immediately = true;
    await container.read(tracksProvider.notifier).loadMore();
    expect(api.requestedPages, [1, 2, 1, 2]);
    expect(container.read(tracksProvider).value?.map((t) => t.id), ['p1', 'p2']);
  });
}

class _RaceTrackApi extends ApiService {
  _RaceTrackApi({required this.page2Completer}) : super(dio: Dio());

  final Completer<TrackListResponse> page2Completer;
  bool resolvePage2Immediately = false;
  final requestedPages = <int>[];

  @override
  Future<TrackListResponse> getTracks({
    int page = 1,
    int pageSize = 20,
    String? search,
    String? artistId,
    String? albumId,
    TrackFilter filter = const TrackFilter(),
  }) async {
    requestedPages.add(page);
    if (page == 2 && !resolvePage2Immediately) {
      return page2Completer.future;
    }
    return TrackListResponse(
      tracks: [Track(id: 'p$page', title: 'Page $page')],
      totalCount: 3,
      page: page,
      pageSize: pageSize,
      totalPages: 3,
    );
  }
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
    TrackFilter filter = const TrackFilter(),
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
    TrackFilter filter = const TrackFilter(),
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
