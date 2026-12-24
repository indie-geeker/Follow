import 'package:flutter/foundation.dart';

/// Order of the track library. The names are the values the server accepts.
enum TrackSort { recent, title, artist }

/// What the track library shows. Different filters must all match, while one of
/// the chosen tags is enough.
@immutable
class TrackFilter {
  const TrackFilter({
    this.favoritesOnly = false,
    this.losslessOnly = false,
    this.tagIds = const {},
    this.sort = TrackSort.recent,
  });

  final bool favoritesOnly;
  final bool losslessOnly;
  final Set<String> tagIds;
  final TrackSort sort;

  /// Whether tracks may be hidden. Sorting alone hides nothing.
  bool get hidesTracks => favoritesOnly || losslessOnly || tagIds.isNotEmpty;

  TrackFilter copyWith({
    bool? favoritesOnly,
    bool? losslessOnly,
    Set<String>? tagIds,
    TrackSort? sort,
  }) => TrackFilter(
    favoritesOnly: favoritesOnly ?? this.favoritesOnly,
    losslessOnly: losslessOnly ?? this.losslessOnly,
    tagIds: tagIds ?? this.tagIds,
    sort: sort ?? this.sort,
  );

  /// Defaults are left out so an unfiltered request stays the plain one.
  Map<String, dynamic> toQueryParameters() => {
    if (favoritesOnly) 'favorite': true,
    if (losslessOnly) 'lossless': true,
    if (tagIds.isNotEmpty) 'tagIds': tagIds.toList(growable: false),
    if (sort != TrackSort.recent) 'sort': sort.name,
  };

  @override
  bool operator ==(Object other) =>
      other is TrackFilter &&
      other.favoritesOnly == favoritesOnly &&
      other.losslessOnly == losslessOnly &&
      other.sort == sort &&
      setEquals(other.tagIds, tagIds);

  @override
  int get hashCode => Object.hash(
    favoritesOnly,
    losslessOnly,
    sort,
    Object.hashAllUnordered(tagIds),
  );
}

/// A label the administrator puts on tracks.
@immutable
class TrackTag {
  const TrackTag({
    required this.id,
    required this.name,
    this.category,
    this.trackCount = 0,
  });

  factory TrackTag.fromJson(Map<String, dynamic> json) => TrackTag(
    id: json['id'] as String,
    name: json['name'] as String,
    category: json['category'] as String?,
    trackCount: json['trackCount'] as int? ?? 0,
  );

  final String id;
  final String name;
  final String? category;
  final int trackCount;
}
