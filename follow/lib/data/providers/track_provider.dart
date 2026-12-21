import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:follow/data/models/track.dart';
import 'package:follow/data/providers/api_provider.dart';
import 'package:follow/data/providers/search_debounce.dart';

part 'track_provider.g.dart';

/// Fetch all tracks with pagination
@riverpod
class TracksNotifier extends _$TracksNotifier {
  int _currentPage = 1;
  bool _hasMore = true;
  bool _isLoadingMore = false;
  bool _hasLoadMoreError = false;
  int _generation = 0;

  @override
  Future<List<Track>> build() async {
    final generation = ++_generation;
    _currentPage = 1;
    _hasMore = true;
    _isLoadingMore = false;
    _hasLoadMoreError = false;
    final response = await ref.read(apiServiceProvider).getTracks(page: 1);
    if (!ref.mounted || generation != _generation) return response.tracks;
    _currentPage = response.page;
    _hasMore = response.page < response.totalPages;
    return response.tracks;
  }

  Future<void> loadMore({bool retry = false}) async {
    if (!_hasMore || _isLoadingMore) return;
    if (_hasLoadMoreError && !retry) return;

    final generation = _generation;
    _isLoadingMore = true;
    _hasLoadMoreError = false;
    try {
      final nextPage = _currentPage + 1;
      final response = await ref
          .read(apiServiceProvider)
          .getTracks(page: nextPage);
      if (!ref.mounted || generation != _generation) return;
      _currentPage = response.page;
      _hasMore = response.page < response.totalPages;
      final current = state.value ?? const <Track>[];
      state = AsyncValue.data([...current, ...response.tracks]);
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
    _currentPage = 1;
    _hasMore = true;
    _isLoadingMore = false;
    _hasLoadMoreError = false;
    state = const AsyncValue.loading();
    final result = await AsyncValue.guard(() async {
      final response = await ref.read(apiServiceProvider).getTracks(page: 1);
      if (!ref.mounted || generation != _generation) return response.tracks;
      _currentPage = response.page;
      _hasMore = response.page < response.totalPages;
      return response.tracks;
    });
    if (!ref.mounted || generation != _generation) return;
    state = result;
  }

  bool get hasMore => _hasMore;
  bool get hasLoadMoreError => _hasLoadMoreError;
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

  @override
  Future<List<Track>> build(String query) async {
    final normalizedQuery = query.trim();
    final generation = ++_generation;
    _currentPage = 1;
    _hasMore = false;
    _isLoadingMore = false;
    _hasLoadMoreError = false;
    _activeQuery = normalizedQuery;

    if (normalizedQuery.isEmpty) return [];
    if (!await waitForSearchDebounce(ref)) return [];
    if (!ref.mounted || generation != _generation) return [];

    final response = await ref
        .read(apiServiceProvider)
        .getTracks(page: 1, search: normalizedQuery);
    if (!ref.mounted || generation != _generation) return [];
    _currentPage = response.page;
    _hasMore = response.page < response.totalPages;
    return response.tracks;
  }

  Future<void> loadMore({bool retry = false}) async {
    if (!_hasMore || _isLoadingMore || _activeQuery.isEmpty) return;
    if (_hasLoadMoreError && !retry) return;

    final generation = _generation;
    _isLoadingMore = true;
    _hasLoadMoreError = false;
    try {
      final nextPage = _currentPage + 1;
      final response = await ref
          .read(apiServiceProvider)
          .getTracks(page: nextPage, search: _activeQuery);
      if (!ref.mounted || generation != _generation) return;
      _currentPage = response.page;
      _hasMore = response.page < response.totalPages;
      final current = state.value ?? const <Track>[];
      state = AsyncValue.data([...current, ...response.tracks]);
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
}

const _collectionPageSize = 100;
const _maxCollectionPages = 50;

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
