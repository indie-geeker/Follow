import 'package:follow/data/models/track.dart';
import 'package:follow/data/providers/api_provider.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

part 'artist_provider.g.dart';

@riverpod
class ArtistsNotifier extends _$ArtistsNotifier {
  @override
  Future<List<Artist>> build() async {
    return ref.read(apiServiceProvider).getArtists();
  }

  Future<void> refresh() async {
    state = const AsyncValue.loading();
    state = await AsyncValue.guard(
      () => ref.read(apiServiceProvider).getArtists(),
    );
  }
}

@riverpod
Future<Artist> artist(Ref ref, String id) async {
  return ref.read(apiServiceProvider).getArtistById(id);
}
