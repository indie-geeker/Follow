import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:follow/core/l10n/l10n.dart';
import 'package:follow/core/network/audio_quality.dart';
import 'package:follow/data/models/track.dart';
import 'package:follow/data/providers/audio_provider.dart';
import 'package:follow/data/providers/audio_quality_provider.dart';

String audioQualityLabel(AppLocalizations l10n, AudioQuality quality) =>
    quality.bitrate == null
    ? l10n.get('originalAudio')
    : 'AAC ${quality.bitrate} kbps';

class AudioQualityMenu extends ConsumerWidget {
  const AudioQualityMenu({required this.track, super.key});

  final Track track;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final profiles = ref.watch(availableAudioQualitiesProvider).value;
    if (profiles == null || profiles.length < 2) return const SizedBox.shrink();

    final service = ref.watch(audioPlayerServiceProvider);
    final l10n = AppLocalizations.of(context);
    return ValueListenableBuilder(
      valueListenable: service.audioRepresentation,
      builder: (context, representation, _) {
        final current = representation?.trackId == track.id
            ? representation
            : null;
        final actual = current?.quality ?? AudioQuality.original;
        final offline = current?.offline == true;
        final format = track.codec ?? track.format;
        final detail = actual == AudioQuality.original && format != null
            ? [
                format.toUpperCase(),
                if (track.bitDepth != null) '${track.bitDepth} bit',
                if (track.sampleRateHz != null)
                  '${track.sampleRateHz! / 1000} kHz',
              ].join(' · ')
            : audioQualityLabel(l10n, actual);

        return PopupMenuButton<AudioQuality>(
          tooltip: offline
              ? l10n.get('offlineAudio')
              : l10n.get('audioQuality'),
          icon: const Icon(Icons.high_quality_outlined),
          iconSize: 20,
          onSelected: offline ? null : service.switchAudioQuality,
          itemBuilder: (context) => [
            PopupMenuItem(
              enabled: false,
              child: Text(
                offline ? '${l10n.get('offlineAudio')} · $detail' : detail,
              ),
            ),
            if (!offline)
              for (final quality in profiles)
                CheckedPopupMenuItem(
                  value: quality,
                  checked: quality == actual,
                  child: Text(audioQualityLabel(l10n, quality)),
                ),
          ],
        );
      },
    );
  }
}
