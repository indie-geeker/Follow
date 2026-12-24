import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:follow/core/network/audio_quality.dart';
import 'package:follow/data/providers/api_provider.dart';
import 'package:follow/data/providers/auth_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class AudioQualityPreference extends AsyncNotifier<AudioQuality> {
  AudioQualityPreference(this.download);
  final bool download;

  String get _key => download ? 'downloadQuality' : 'streamingQuality';

  @override
  Future<AudioQuality> build() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return AudioQuality.parse(prefs.getString(_key));
    } catch (_) {
      return AudioQuality.original;
    }
  }

  Future<void> select(AudioQuality quality) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_key, quality.name);
    state = AsyncData(quality);
  }
}

final streamingAudioQualityProvider =
    AsyncNotifierProvider<AudioQualityPreference, AudioQuality>(
      () => AudioQualityPreference(false),
    );
final downloadAudioQualityProvider =
    AsyncNotifierProvider<AudioQualityPreference, AudioQuality>(
      () => AudioQualityPreference(true),
    );

/// Quality the server is still preparing while the current one keeps playing.
class PendingAudioQuality extends Notifier<AudioQuality?> {
  @override
  AudioQuality? build() => null;

  void set(AudioQuality? quality) => state = quality;
}

final pendingAudioQualityProvider =
    NotifierProvider<PendingAudioQuality, AudioQuality?>(
      PendingAudioQuality.new,
    );

final availableAudioQualitiesProvider =
    FutureProvider.autoDispose<List<AudioQuality>>((ref) async {
      if (ref.watch(currentUserProvider) == null) {
        return [AudioQuality.original];
      }
      try {
        return await ref.read(apiServiceProvider).getAudioQualities();
      } catch (_) {
        return [AudioQuality.original];
      }
    });
