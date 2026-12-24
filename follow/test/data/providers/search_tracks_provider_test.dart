import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:follow/data/models/track.dart';
import 'package:follow/data/models/track_filter.dart';
import 'package:follow/data/providers/api_provider.dart';
import 'package:follow/data/providers/track_provider.dart';
import 'package:follow/data/services/api/api_service.dart';

void main() {
  test('waits for typing to settle before searching', () async {
    final api = _RecordingTrackApi();
    final container = ProviderContainer(
      overrides: [apiServiceProvider.overrideWithValue(api)],
    );
    addTearDown(container.dispose);
    final provider = searchTracksProvider('aurora');
    final subscription = container.listen(provider, (_, __) {});
    addTearDown(subscription.close);

    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(api.requestedSearches, isEmpty);

    await container.read(provider.future);
    expect(api.requestedSearches, ['aurora']);
  });

  test('disposes an obsolete query before it reaches the API', () async {
    final api = _RecordingTrackApi();
    final container = ProviderContainer(
      overrides: [apiServiceProvider.overrideWithValue(api)],
    );
    addTearDown(container.dispose);

    final obsolete = container.listen(searchTracksProvider('a'), (_, __) {});
    await Future<void>.delayed(Duration.zero);
    obsolete.close();
    await Future<void>.delayed(Duration.zero);

    final currentProvider = searchTracksProvider('aurora');
    final current = container.listen(currentProvider, (_, __) {});
    addTearDown(current.close);
    await container.read(currentProvider.future);

    expect(api.requestedSearches, ['aurora']);
  });

  test('loads additional search pages without duplicating concurrent calls', () async {
    final api = _PagedSearchTrackApi(totalPages: 2);
    final container = ProviderContainer(
      overrides: [apiServiceProvider.overrideWithValue(api)],
    );
    addTearDown(container.dispose);

    final provider = searchTracksProvider('aurora');
    final sub = container.listen(provider, (_, __) {});
    addTearDown(sub.close);

    final firstPage = await container.read(provider.future);
    expect(firstPage.map((t) => t.id), ['aurora-1']);
    expect(container.read(provider.notifier).hasMore, isTrue);

    await Future.wait([
      container.read(provider.notifier).loadMore(),
      container.read(provider.notifier).loadMore(),
    ]);

    expect(container.read(provider).value?.map((t) => t.id), [
      'aurora-1',
      'aurora-2',
    ]);
    expect(api.requestedPages, [1, 2]);
    expect(container.read(provider.notifier).hasMore, isFalse);
  });

  test('sets hasLoadMoreError on pagination failure and recovers on explicit retry', () async {
    final api = _FlakyPagedSearchTrackApi();
    final container = ProviderContainer(
      overrides: [apiServiceProvider.overrideWithValue(api)],
    );
    addTearDown(container.dispose);

    final provider = searchTracksProvider('aurora');
    final sub = container.listen(provider, (_, __) {});
    addTearDown(sub.close);

    final firstPage = await container.read(provider.future);
    expect(firstPage.map((t) => t.id), ['aurora-1']);

    // Page 2 fails once -> marks hasLoadMoreError and suppresses non-retry auto-loads.
    await container.read(provider.notifier).loadMore();
    expect(container.read(provider.notifier).hasLoadMoreError, isTrue);
    expect(api.page2Attempts, 1);

    await container.read(provider.notifier).loadMore();
    expect(api.page2Attempts, 1);

    // Explicit retry succeeds and clears hasLoadMoreError.
    await container.read(provider.notifier).loadMore(retry: true);
    expect(api.page2Attempts, 2);
    expect(container.read(provider.notifier).hasLoadMoreError, isFalse);
    expect(container.read(provider).value?.map((t) => t.id), [
      'aurora-1',
      'aurora-2',
    ]);
  });
}

class _FlakyPagedSearchTrackApi extends ApiService {
  _FlakyPagedSearchTrackApi() : super(dio: Dio());

  int page2Attempts = 0;

  @override
  Future<TrackListResponse> getTracks({
    int page = 1,
    int pageSize = 20,
    String? search,
    String? artistId,
    String? albumId,
    TrackFilter filter = const TrackFilter(),
  }) async {
    if (page == 2) {
      page2Attempts++;
      if (page2Attempts == 1) {
        throw StateError('transient network error');
      }
    }
    return TrackListResponse(
      tracks: [Track(id: '$search-$page', title: 'Track $page')],
      totalCount: 2,
      page: page,
      pageSize: pageSize,
      totalPages: 2,
    );
  }
}

class _PagedSearchTrackApi extends ApiService {
  _PagedSearchTrackApi({required this.totalPages}) : super(dio: Dio());

  final int totalPages;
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
      tracks: [Track(id: '$search-$page', title: 'Track $page')],
      totalCount: totalPages,
      page: page,
      pageSize: pageSize,
      totalPages: totalPages,
    );
  }
}

class _RecordingTrackApi extends ApiService {
  _RecordingTrackApi() : super(dio: Dio());

  final requestedSearches = <String>[];

  @override
  Future<TrackListResponse> getTracks({
    int page = 1,
    int pageSize = 20,
    String? search,
    String? artistId,
    String? albumId,
    TrackFilter filter = const TrackFilter(),
  }) async {
    if (search != null) requestedSearches.add(search);
    return TrackListResponse(
      tracks: const [],
      totalCount: 0,
      page: page,
      pageSize: pageSize,
      totalPages: 0,
    );
  }
}
