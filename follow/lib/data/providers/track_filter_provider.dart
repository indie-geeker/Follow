import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:follow/data/models/track_filter.dart';
import 'package:follow/data/providers/api_provider.dart';
import 'package:follow/data/providers/auth_provider.dart';

/// The track library's filter. It outlives the tab, but not the account: tag
/// ids only mean something on the server they came from.
class TrackFilterNotifier extends Notifier<TrackFilter> {
  @override
  TrackFilter build() => const TrackFilter();

  void toggleFavorites() =>
      state = state.copyWith(favoritesOnly: !state.favoritesOnly);

  void toggleLossless() =>
      state = state.copyWith(losslessOnly: !state.losslessOnly);

  void setTags(Set<String> tagIds) =>
      state = state.copyWith(tagIds: Set.unmodifiable(tagIds));

  void setSort(TrackSort sort) => state = state.copyWith(sort: sort);

  /// Shows every track again and keeps the chosen order.
  void clearFilters() => state = TrackFilter(sort: state.sort);
}

final trackFilterProvider = NotifierProvider<TrackFilterNotifier, TrackFilter>(
  TrackFilterNotifier.new,
);

/// Servers older than the filters ignore them and answer with every track, so
/// the controls only appear once the server says it understands them.
final trackFiltersSupportedProvider = FutureProvider.autoDispose<bool>((
  ref,
) async {
  if (ref.watch(currentUserProvider) == null) return false;
  return ref.read(apiServiceProvider).supportsTrackFilters();
});

/// Tags that would find at least one track.
final trackTagsProvider = FutureProvider.autoDispose<List<TrackTag>>((
  ref,
) async {
  if (!await ref.watch(trackFiltersSupportedProvider.future)) return const [];
  final tags = await ref.read(apiServiceProvider).getTags();
  return tags.where((tag) => tag.trackCount > 0).toList(growable: false);
});
