import 'package:follow/data/models/track.dart';
import 'package:follow/data/providers/api_provider.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

part 'album_provider.g.dart';

@riverpod
class AlbumsNotifier extends _$AlbumsNotifier {
  @override
  Future<List<Album>> build() async {
    return ref.read(apiServiceProvider).getAlbums();
  }

  Future<void> refresh() async {
    state = const AsyncValue.loading();
    state = await AsyncValue.guard(
      () => ref.read(apiServiceProvider).getAlbums(),
    );
  }
}

@riverpod
Future<Album> album(Ref ref, String id) async {
  return ref.read(apiServiceProvider).getAlbumById(id);
}
