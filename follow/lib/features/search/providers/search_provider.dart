import 'package:follow/data/models/track.dart';
import 'package:follow/data/providers/api_provider.dart';
import 'package:follow/data/providers/saved_library_provider.dart';
import 'package:follow/data/providers/search_debounce.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

part 'search_provider.g.dart';

/// Holds the current search query globally.
@Riverpod(keepAlive: true)
class SearchQuery extends _$SearchQuery {
  @override
  String build() => '';

  void setQuery(String query) {
    state = query;
  }

  void clear() {
    state = '';
  }
}

/// Fetch tracks for the popup search (limited results)
@riverpod
Future<List<Track>> popupSearchTracks(Ref ref, String query) async {
  final normalizedQuery = query.trim();
  if (normalizedQuery.isEmpty) return [];
  if (!await waitForSearchDebounce(ref)) return [];

  // We can use the existing getTracks with a small pageSize
  return fetchOrUseSaved(
    ref,
    fetch: () async =>
        (await ref
                .read(apiServiceProvider)
                .getTracks(search: normalizedQuery, pageSize: 10, page: 1))
            .tracks,
    fromSaved: (saved) =>
        searchSavedTracks(saved, normalizedQuery).take(10).toList(),
  );
}

typedef CrateSongs = ({
  List<Track> tracks,
  int total,
  int page,
  bool hasMore,

  /// Whether these are only the songs saved on this device.
  bool saved,
});

/// The whole library page by page, whatever is filtered on the Library tab.
@riverpod
class SearchCrate extends _$SearchCrate {
  static const _pageSize = 50;
  bool _loadingMore = false;

  @override
  Future<CrateSongs> build() => fetchOrUseSaved(
    ref,
    fetch: () => _load(1, const []),
    fromSaved: (tracks) => (
      tracks: tracks,
      total: tracks.length,
      page: 1,
      hasMore: false,
      saved: true,
    ),
  );

  Future<CrateSongs> _load(int page, List<Track> before) async {
    final response = await ref
        .read(apiServiceProvider)
        .getTracks(page: page, pageSize: _pageSize);
    final known = {for (final track in before) track.id};
    return (
      tracks: [
        ...before,
        ...response.tracks.where((track) => known.add(track.id)),
      ],
      total: response.totalCount,
      page: page,
      hasMore: page < response.totalPages,
      saved: false,
    );
  }

  Future<void> loadMore() async {
    final songs = state.value;
    if (songs == null || !songs.hasMore || _loadingMore) return;
    _loadingMore = true;
    try {
      final next = await _load(songs.page + 1, songs.tracks);
      if (ref.mounted) state = AsyncData(next);
    } catch (_) {
      // Scrolling on tries again.
    } finally {
      _loadingMore = false;
    }
  }
}
