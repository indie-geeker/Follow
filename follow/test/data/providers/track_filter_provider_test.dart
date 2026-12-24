import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:follow/data/models/track.dart';
import 'package:follow/data/models/track_filter.dart';
import 'package:follow/data/providers/api_provider.dart';
import 'package:follow/data/providers/track_filter_provider.dart';
import 'package:follow/data/providers/track_provider.dart';
import 'package:follow/data/services/api/api_service.dart';

void main() {
  test('request carries only the chosen filters and repeats tag ids', () async {
    final adapter = _RecordingAdapter();
    final api = ApiService(
      dio: Dio(BaseOptions(baseUrl: 'http://localhost'))
        ..httpClientAdapter = adapter,
    );

    await api.getTracks();
    await api.getTracks(
      filter: const TrackFilter(
        favoritesOnly: true,
        losslessOnly: true,
        tagIds: {'pop', 'rock'},
        sort: TrackSort.title,
      ),
    );

    expect(adapter.uris.first.queryParametersAll.keys, ['page', 'pageSize']);
    expect(adapter.uris.last.queryParametersAll, {
      'page': ['1'],
      'pageSize': ['20'],
      'favorite': ['true'],
      'lossless': ['true'],
      'tagIds': ['pop', 'rock'],
      'sort': ['title'],
    });
  });

  test(
    'changing the filter reloads page one and later pages keep it',
    () async {
      final api = _FilterApi();
      final container = _container(api);

      await container.read(tracksProvider.future);
      await container.read(tracksProvider.notifier).loadMore();
      container.read(trackFilterProvider.notifier).toggleLossless();
      await container.read(tracksProvider.future);
      await container.read(tracksProvider.notifier).loadMore();

      expect(api.requests, [
        (1, const TrackFilter()),
        (2, const TrackFilter()),
        (1, const TrackFilter(losslessOnly: true)),
        (2, const TrackFilter(losslessOnly: true)),
      ]);
      expect(_ids(container), ['lossless-1', 'lossless-2']);
      expect(container.read(tracksProvider.notifier).totalCount, 2);
    },
  );

  test('a page requested before the filter changed is discarded', () async {
    final api = _FilterApi()..heldPage = Completer<void>();
    final container = _container(api);

    await container.read(tracksProvider.future);
    final stale = container.read(tracksProvider.notifier).loadMore();
    container.read(trackFilterProvider.notifier).toggleLossless();
    await container.read(tracksProvider.future);
    api.heldPage!.complete();
    await stale;

    expect(_ids(container), ['lossless-1']);
    expect(container.read(tracksProvider.notifier).hasMore, isTrue);
  });

  test('clearing filters keeps the order and equal choices do not reload', () {
    final container = _container(_FilterApi());
    final notifier = container.read(trackFilterProvider.notifier);
    var changes = 0;
    container.listen(trackFilterProvider, (_, _) => changes++);

    notifier.setSort(TrackSort.artist);
    notifier.setTags({'pop'});
    notifier.setTags({'pop'});
    notifier.clearFilters();

    expect(changes, 3);
    expect(
      container.read(trackFilterProvider),
      const TrackFilter(sort: TrackSort.artist),
    );
  });
}

ProviderContainer _container(ApiService api) {
  final container = ProviderContainer(
    overrides: [apiServiceProvider.overrideWithValue(api)],
  );
  addTearDown(container.dispose);
  container.listen(tracksProvider, (_, _) {});
  return container;
}

List<String>? _ids(ProviderContainer container) =>
    container.read(tracksProvider).value?.map((track) => track.id).toList();

class _FilterApi extends ApiService {
  _FilterApi() : super(dio: Dio());

  final requests = <(int, TrackFilter)>[];

  /// Holds back the unfiltered second page while set.
  Completer<void>? heldPage;

  @override
  Future<TrackListResponse> getTracks({
    int page = 1,
    int pageSize = 20,
    String? search,
    String? artistId,
    String? albumId,
    TrackFilter filter = const TrackFilter(),
  }) async {
    requests.add((page, filter));
    if (page == 2 && !filter.hidesTracks) await heldPage?.future;
    final prefix = filter.losslessOnly ? 'lossless' : 'all';
    return TrackListResponse(
      tracks: [Track(id: '$prefix-$page', title: '$prefix $page')],
      totalCount: 2,
      page: page,
      pageSize: pageSize,
      totalPages: 2,
    );
  }
}

class _RecordingAdapter implements HttpClientAdapter {
  final uris = <Uri>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    uris.add(options.uri);
    return ResponseBody.fromString(
      '{"tracks": []}',
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}
