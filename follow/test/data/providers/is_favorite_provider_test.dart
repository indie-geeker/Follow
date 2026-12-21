import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:follow/data/models/track.dart';
import 'package:follow/data/providers/api_provider.dart';
import 'package:follow/data/providers/audio_provider.dart';
import 'package:follow/data/providers/track_provider.dart';
import 'package:follow/data/services/api/api_service.dart';

const _trackA = Track(id: 'track-a', title: 'Track A');
const _trackB = Track(id: 'track-b', title: 'Track B');

class _FakeFavoritesApiService extends Fake implements ApiService {
  final Set<String> favoriteIds = {'track-a'};
  int checkFavoriteCalls = 0;
  int getFavoritesCalls = 0;

  @override
  Future<List<Track>> getFavorites() async {
    getFavoritesCalls++;
    return [
      if (favoriteIds.contains(_trackA.id)) _trackA,
      if (favoriteIds.contains(_trackB.id)) _trackB,
    ];
  }

  @override
  Future<bool> checkFavorite(String trackId) async {
    checkFavoriteCalls++;
    return favoriteIds.contains(trackId);
  }

  @override
  Future<void> addToFavorites(String trackId) async {
    favoriteIds.add(trackId);
  }

  @override
  Future<void> removeFromFavorites(String trackId) async {
    favoriteIds.remove(trackId);
  }
}

void main() {
  test(
    'isFavoriteProvider derives from favoritesProvider without /check calls and syncs toggles',
    () async {
      final api = _FakeFavoritesApiService();
      final container = ProviderContainer(
        overrides: [apiServiceProvider.overrideWithValue(api)],
      );
      addTearDown(container.dispose);

      expect(await container.read(isFavoriteProvider(_trackA.id).future), isTrue);
      expect(
        await container.read(isFavoriteProvider(_trackB.id).future),
        isFalse,
      );
      // Zero redundant /check requests; both resolved from a single favorites fetch.
      expect(api.checkFavoriteCalls, 0);
      expect(api.getFavoritesCalls, 1);

      // Toggling track B updates state immediately and invalidates favoritesProvider.
      await container.read(isFavoriteProvider(_trackB.id).notifier).toggle();
      expect(container.read(isFavoriteProvider(_trackB.id)).value, isTrue);

      final updatedFavorites = await container.read(favoritesProvider.future);
      expect(updatedFavorites.map((t) => t.id), containsAll([_trackA.id, _trackB.id]));
      expect(
        await container.read(isFavoriteProvider(_trackB.id).future),
        isTrue,
      );

      // Toggling track A removes it cleanly.
      await container.read(isFavoriteProvider(_trackA.id).notifier).toggle();
      expect(
        await container.read(isFavoriteProvider(_trackA.id).future),
        isFalse,
      );
      expect(api.checkFavoriteCalls, 0);
    },
  );
}
