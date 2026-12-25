import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:follow/core/cache/disk_cache.dart';
import 'package:follow/data/models/track.dart';
import 'package:follow/data/models/track_filter.dart';
import 'package:follow/data/providers/api_provider.dart';
import 'package:follow/data/providers/connectivity_provider.dart';
import 'package:follow/data/providers/download_provider.dart';
import 'package:follow/data/providers/saved_library_provider.dart';
import 'package:follow/data/providers/track_provider.dart';
import 'package:follow/data/services/api/api_service.dart';
import 'package:follow/data/services/api/offline_response_cache.dart';
import 'package:follow/features/search/providers/search_provider.dart';

Map<String, Object?> _json(String id, {String? artist, String? added}) => {
  'id': id,
  'title': 'Song $id',
  if (artist != null) 'artist': {'id': artist, 'name': artist},
  'createdAt': ?added,
};

class _Store extends OfflineResponseStore {
  _Store(this.answers) : super(DiskCache.instance);

  final List<({String path, Object? data})> answers;
  int reads = 0;

  @override
  Future<List<({String path, Object? data})>> readAll(Set<String> _) async {
    reads++;
    return answers;
  }
}

class _Downloads extends DownloadedTracks {
  @override
  Future<List<Track>> build() async => const [
    Track(id: 'a', title: 'Old name'),
    Track(id: 'file', title: 'Downloaded'),
  ];
}

class _Offline extends ServerOffline {
  _Offline(this.initial);
  final bool initial;
  @override
  bool build() => initial;
  void change(bool offline) => state = offline;
}

class _Api extends ApiService {
  bool away = true;
  int? status;
  int calls = 0;

  @override
  Future<TrackListResponse> getTracks({
    int page = 1,
    int pageSize = 20,
    String? search,
    String? artistId,
    String? albumId,
    TrackFilter filter = const TrackFilter(),
  }) async {
    calls++;
    if (away) {
      final options = RequestOptions(path: '/api/tracks');
      throw DioException(
        requestOptions: options,
        type: status == null
            ? DioExceptionType.connectionError
            : DioExceptionType.badResponse,
        response: status == null
            ? null
            : Response(requestOptions: options, statusCode: status),
      );
    }
    return TrackListResponse(
      tracks: const [Track(id: 'server', title: 'From the server')],
      totalCount: 1,
      page: 1,
      pageSize: pageSize,
      totalPages: 1,
    );
  }
}

final _answers = [
  (
    path: '/api/tracks',
    data: {
      'tracks': [
        _json('a', artist: 'Ines Varga', added: '2026-01-01T00:00:00Z'),
        _json('b', artist: 'Tomo Arai', added: '2026-03-01T00:00:00Z'),
        {'title': 'No id'},
      ],
    },
  ),
  (path: '/api/tracks/a/lyrics', data: {'lines': <Object>[]}),
  (
    path: '/api/playlists/1',
    data: {
      'name': 'Mix',
      'tracks': [_json('c')],
    },
  ),
  (
    path: '/api/playlists',
    data: [
      {'id': '1', 'name': 'Mix'},
    ],
  ),
  (path: '/api/user/favorites', data: [_json('b'), _json('d')]),
  (
    path: '/api/user/history',
    data: [
      {'track': _json('e'), 'playedAt': '2026-01-01T00:00:00Z'},
    ],
  ),
];

void main() {
  late _Api api;
  late _Offline offline;
  late _Store store;

  ProviderContainer container({bool startsOffline = true, bool empty = false}) {
    api = _Api();
    offline = _Offline(startsOffline);
    store = _Store(empty ? const [] : _answers);
    final container = ProviderContainer(
      retry: (_, _) => null,
      overrides: [
        apiServiceProvider.overrideWithValue(api),
        serverOfflineProvider.overrideWith(() => offline),
        offlineResponseStoreProvider.overrideWithValue(store),
        if (empty)
          savedLibraryProvider.overrideWith((ref) async => const [])
        else
          downloadedTracksProvider.overrideWith(_Downloads.new),
      ],
    );
    addTearDown(container.dispose);
    return container;
  }

  test('gathers each song once from saved lists and downloads', () async {
    final tracks = await container().read(savedLibraryProvider.future);
    expect(tracks.map((track) => track.id), ['b', 'a', 'file', 'c', 'd', 'e']);
    expect(tracks[1].title, 'Song a');
  });

  test('the crate holds the saved songs, then the library again', () async {
    final scope = container();
    scope.listen(searchCrateProvider, (_, _) {});
    final saved = await scope.read(searchCrateProvider.future);
    expect(saved.saved, isTrue);
    expect(saved.total, 6);
    expect(api.calls, 0, reason: 'a request would only have to time out');

    api.away = false;
    offline.change(false);
    await scope.pump();
    final fresh = await scope.read(searchCrateProvider.future);
    expect(fresh.saved, isFalse);
    expect(fresh.tracks.single.id, 'server');
  });

  test('searches the saved songs by title and artist', () async {
    final scope = container();
    scope.listen(searchCrateProvider, (_, _) {});
    await scope.read(searchCrateProvider.future);
    for (final (query, ids) in [
      ('SONG B', ['b']),
      ('varga', ['a']),
      ('nothing', <String>[]),
    ]) {
      final provider = searchTracksProvider(query);
      scope.listen(provider, (_, _) {});
      final found = await scope.read(provider.future);
      expect(found.map((track) => track.id), ids);
      expect(scope.read(provider.notifier).fromSaved, isTrue);
    }
    expect(store.reads, 1);
  });

  test('a server that turns out to be gone is noticed as well', () async {
    for (final status in [null, 502]) {
      final scope = container(startsOffline: false);
      api.status = status;
      scope.listen(searchCrateProvider, (_, _) {});
      expect((await scope.read(searchCrateProvider.future)).saved, isTrue);
      expect(api.calls, 1);
    }
  });

  test('other failures, and having nothing saved, stay failures', () async {
    var scope = container(startsOffline: false);
    api.status = 500;
    scope.listen(searchCrateProvider, (_, _) {});
    await expectLater(
      scope.read(searchCrateProvider.future),
      throwsA(isA<DioException>()),
    );

    scope = container(empty: true);
    scope.listen(searchCrateProvider, (_, _) {});
    await expectLater(
      scope.read(searchCrateProvider.future),
      throwsA(isA<DioException>()),
    );
    api.away = false;
    offline.change(false);
    await scope.pump();
    expect((await scope.read(searchCrateProvider.future)).saved, isFalse);
  });
}
