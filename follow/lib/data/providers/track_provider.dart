import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:follow/data/models/track.dart';
import 'package:follow/data/models/track_filter.dart';
import 'package:follow/data/providers/api_provider.dart';
import 'package:follow/data/providers/saved_library_provider.dart';
import 'package:follow/data/providers/search_debounce.dart';
import 'package:follow/data/providers/track_filter_provider.dart';
import 'package:follow/data/services/api/api_service.dart';

part 'track_provider.g.dart';

/// Fetch the library's tracks with pagination, reloading when the filter changes
@riverpod
class TracksNotifier extends _$TracksNotifier {
  int _currentPage = 1;
  bool _hasMore = true;
  bool _isLoadingMore = false;
  bool _hasLoadMoreError = false;
  int _generation = 0;
  int? _totalCount;
  TrackFilter _filter = const TrackFilter();

  @override
  Future<List<Track>> build() async {
    // Later pages must use the filter the first page was loaded with.
    final filter = _filter = ref.watch(trackFilterProvider);
    final generation = ++_generation;
    _totalCount = null;
    _currentPage = 1;
    _hasMore = true;
    _isLoadingMore = false;
    _hasLoadMoreError = false;
    final response = await ref
        .read(apiServiceProvider)
        .getTracks(page: 1, filter: filter);
    if (!ref.mounted || generation != _generation) return response.tracks;
    _currentPage = response.page;
    _hasMore = response.page < response.totalPages;
    _totalCount = response.totalCount;
    return response.tracks;
  }

  Future<void> loadMore({bool retry = false}) async {
    if (!_hasMore || _isLoadingMore) return;
    if (_hasLoadMoreError && !retry) return;

    final generation = _generation;
    final wasError = _hasLoadMoreError;
    _isLoadingMore = true;
    _hasLoadMoreError = false;
    if (wasError) {
      final current = state.value;
      if (current != null) {
        state = AsyncValue.data(List<Track>.of(current));
      }
    }
    try {
      final nextPage = _currentPage + 1;
      final response = await ref
          .read(apiServiceProvider)
          .getTracks(page: nextPage, filter: _filter);
      if (!ref.mounted || generation != _generation) return;
      _currentPage = response.page;
      _hasMore = response.page < response.totalPages;
      _totalCount = response.totalCount;
      final current = state.value ?? const <Track>[];
      state = AsyncValue.data(_mergeTracksById(current, response.tracks));
    } catch (_) {
      if (!ref.mounted || generation != _generation) return;
      _hasLoadMoreError = true;
      // Trigger rebuild so the list footer displays a retry action.
      final current = state.value;
      if (current != null) {
        state = AsyncValue.data(List<Track>.of(current));
      }
    } finally {
      if (generation == _generation) {
        _isLoadingMore = false;
      }
    }
  }

  Future<void> refresh() async {
    final generation = ++_generation;
    _totalCount = null;
    _currentPage = 1;
    _hasMore = true;
    _isLoadingMore = false;
    _hasLoadMoreError = false;
    state = const AsyncValue.loading();
    final result = await AsyncValue.guard(() async {
      final response = await ref
          .read(apiServiceProvider)
          .getTracks(page: 1, filter: _filter);
      if (!ref.mounted || generation != _generation) return response.tracks;
      _currentPage = response.page;
      _hasMore = response.page < response.totalPages;
      _totalCount = response.totalCount;
      return response.tracks;
    });
    if (!ref.mounted || generation != _generation) return;
    state = result;
  }

  bool get hasMore => _hasMore;
  bool get hasLoadMoreError => _hasLoadMoreError;

  /// How many tracks match the filter, or null until the first page arrives.
  int? get totalCount => _totalCount;
}

/// Fetch user favorites
@Riverpod(keepAlive: true)
Future<List<Track>> favorites(Ref ref) async {
  return ref.read(apiServiceProvider).getFavorites();
}

/// Search tracks with pagination
@riverpod
class SearchTracks extends _$SearchTracks {
  int _currentPage = 1;
  bool _hasMore = false;
  bool _isLoadingMore = false;
  bool _hasLoadMoreError = false;
  int _generation = 0;
  String _activeQuery = '';
  int? _totalCount;
  bool _fromSaved = false;

  @override
  Future<List<Track>> build(String query) async {
    final normalizedQuery = query.trim();
    final generation = ++_generation;
    _currentPage = 1;
    _hasMore = false;
    _isLoadingMore = false;
    _hasLoadMoreError = false;
    _activeQuery = normalizedQuery;
    _totalCount = null;
    _fromSaved = false;

    if (normalizedQuery.isEmpty) return [];
    if (!await waitForSearchDebounce(ref)) return [];
    if (!ref.mounted || generation != _generation) return [];

    var fromSaved = false;
    final response = await fetchOrUseSaved(
      ref,
      fetch: () => ref
          .read(apiServiceProvider)
          .getTracks(page: 1, search: normalizedQuery),
      fromSaved: (saved) {
        fromSaved = true;
        final found = searchSavedTracks(saved, normalizedQuery);
        return TrackListResponse(
          tracks: found,
          totalCount: found.length,
          page: 1,
          pageSize: found.length,
          totalPages: 1,
        );
      },
    );
    if (!ref.mounted || generation != _generation) return [];
    _fromSaved = fromSaved;
    _currentPage = response.page;
    _hasMore = response.page < response.totalPages;
    _totalCount = response.totalCount;
    return response.tracks;
  }

  Future<void> loadMore({bool retry = false}) async {
    if (!_hasMore || _isLoadingMore || _activeQuery.isEmpty) return;
    if (_hasLoadMoreError && !retry) return;

    final generation = _generation;
    final wasError = _hasLoadMoreError;
    _isLoadingMore = true;
    _hasLoadMoreError = false;
    if (wasError) {
      final current = state.value;
      if (current != null) {
        state = AsyncValue.data(List<Track>.of(current));
      }
    }
    try {
      final nextPage = _currentPage + 1;
      final response = await ref
          .read(apiServiceProvider)
          .getTracks(page: nextPage, search: _activeQuery);
      if (!ref.mounted || generation != _generation) return;
      _currentPage = response.page;
      _hasMore = response.page < response.totalPages;
      final current = state.value ?? const <Track>[];
      state = AsyncValue.data(_mergeTracksById(current, response.tracks));
    } catch (_) {
      if (!ref.mounted || generation != _generation) return;
      _hasLoadMoreError = true;
      final current = state.value;
      if (current != null) {
        state = AsyncValue.data(List<Track>.of(current));
      }
    } finally {
      if (generation == _generation) {
        _isLoadingMore = false;
      }
    }
  }

  bool get hasMore => _hasMore;
  bool get hasLoadMoreError => _hasLoadMoreError;

  /// Whether only songs saved on this device were searched.
  bool get fromSaved => _fromSaved;

  /// How many tracks match the query, or null until the first page arrives.
  int? get totalCount => _totalCount;
}

const _collectionPageSize = 100;
const _maxCollectionPages = 50;

List<Track> _mergeTracksById(List<Track> current, List<Track> incoming) {
  if (incoming.isEmpty) return current;
  final seenIds = {for (final track in current) track.id};
  final merged = List<Track>.of(current);
  for (final track in incoming) {
    if (seenIds.add(track.id)) {
      merged.add(track);
    }
  }
  return merged;
}

Future<List<Track>> _fetchAllCollectionTracks(
  Ref ref, {
  String? albumId,
  String? artistId,
}) async {
  final api = ref.read(apiServiceProvider);
  final tracks = <Track>[];
  var page = 1;

  while (page <= _maxCollectionPages) {
    final response = await api.getTracks(
      page: page,
      pageSize: _collectionPageSize,
      albumId: albumId,
      artistId: artistId,
    );
    if (!ref.mounted) return tracks;
    tracks.addAll(response.tracks);
    if (response.totalPages <= page || response.tracks.isEmpty) {
      break;
    }
    page++;
  }

  return tracks;
}

@riverpod
Future<List<Track>> albumTracks(Ref ref, String albumId) {
  return _fetchAllCollectionTracks(ref, albumId: albumId);
}

@riverpod
Future<List<Track>> artistTracks(Ref ref, String artistId) {
  return _fetchAllCollectionTracks(ref, artistId: artistId);
}
