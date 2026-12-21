import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:follow/data/models/lyric_line.dart';
import 'package:follow/data/services/lyrics_service.dart';
import 'package:follow/data/providers/audio_provider.dart';
import 'package:follow/data/providers/download_provider.dart';

part 'lyrics_provider.g.dart';

/// Lyrics overlay visibility state
@riverpod
class LyricsOverlayVisible extends _$LyricsOverlayVisible {
  @override
  bool build() => false;

  void show() => state = true;
  void hide() => state = false;
  void toggle() => state = !state;
}

/// Lyrics service provider
@Riverpod(keepAlive: true)
LyricsService lyricsService(Ref ref) {
  return LyricsService();
}

/// Current track lyrics provider
@riverpod
Future<List<LyricLine>> currentTrackLyrics(Ref ref) async {
  final track = ref.watch(currentTrackProvider);
  if (track == null) return [];
  final service = ref.watch(lyricsServiceProvider);
  final representation = ref
      .watch(audioPlayerServiceProvider)
      .audioRepresentation;
  final playback = representation.value;
  final computedOffline =
      playback?.trackId == track.id && playback?.offline == true;
  void onRepresentationChanged() {
    final next = representation.value;
    if (next?.trackId != track.id) return;
    final nextOffline = next?.offline == true;
    if (nextOffline != computedOffline) {
      ref.invalidateSelf();
    }
  }

  representation.addListener(onRepresentationChanged);
  ref.onDispose(() => representation.removeListener(onRepresentationChanged));

  final localPlayback = track.isDownloaded || computedOffline;
  final cached = await readDownloadedLyrics(track.id);
  final cachedHasContent = cached != null && cached.format != 'none';
  if (cachedHasContent) {
    if (localPlayback ||
        track.missingSince != null ||
        !isDownloadedAudioOutdated(
          await readDownloadedAudioVersion(track.id),
          track.audioVersion,
        )) {
      return service.parsePayload(cached);
    }
  }
  if (track.missingSince != null && cached != null) {
    return service.parsePayload(cached);
  }
  if (track.lyricsInstrumental && !track.externalLyrics) {
    return const [
      LyricLine(timestamp: Duration.zero, text: '', instrumental: true),
    ];
  }
  if (cached == null &&
      !track.externalLyrics &&
      (track.lyricsUrl == null || track.lyricsUrl!.isEmpty)) {
    return [];
  }
  try {
    return await service.fetchLyrics(track.id);
  } catch (_) {
    if (cached != null &&
        (localPlayback ||
            !isDownloadedAudioOutdated(
              await readDownloadedAudioVersion(track.id),
              track.audioVersion,
            ))) {
      return service.parsePayload(cached);
    }
    rethrow;
  }
}

/// Current lyric index based on playback position
@riverpod
int currentLyricIndex(ref) {
  final lyricsAsync = ref.watch(currentTrackLyricsProvider);
  final positionAsync = ref.watch(playerPositionProvider);

  final lyrics = lyricsAsync.value ?? [];
  final position = positionAsync.value ?? Duration.zero;

  if (lyrics.isEmpty) return -1;
  if (position < lyrics.first.timestamp) return -1;

  // Find the active timestamp group and return its first lyric.
  for (int i = lyrics.length - 1; i >= 0; i--) {
    if (position >= lyrics[i].timestamp) {
      while (i > 0 && lyrics[i - 1].timestamp == lyrics[i].timestamp) {
        i--;
      }
      return i;
    }
  }
  return -1;
}
