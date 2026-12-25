import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:follow/core/l10n/l10n.dart';
import 'package:follow/core/network/audio_quality.dart';
import 'package:follow/core/theme/follow_theme_tokens.dart';
import 'package:follow/core/utils/snackbar_helper.dart';
import 'package:follow/data/models/track.dart';
import 'package:follow/data/providers/audio_provider.dart';
import 'package:follow/data/providers/audio_quality_provider.dart';
import 'package:follow/shared/widgets/surfaces/app_sheet.dart';

const audioQualityTriggerKey = ValueKey('audio-quality-trigger');

String audioQualityLabel(AppLocalizations l10n, AudioQuality quality) =>
    quality.bitrate == null
    ? l10n.get('originalAudio')
    : 'AAC ${quality.bitrate} kbps';

String _audioQualityDescription(AppLocalizations l10n, AudioQuality quality) {
  final bitrate = quality.bitrate;
  if (bitrate == null) return l10n.get('audioQualityOriginalDesc');
  return l10n.format('audioQualityDataUsage', {
    'size': _megabytesPerMinute(bitrate),
  });
}

/// kbit/s → MB per minute.
String _megabytesPerMinute(int bitrate) =>
    (bitrate * 60 / 8 / 1000).toStringAsFixed(1);

IconData _audioQualityIcon(AudioQuality quality) => switch (quality) {
  AudioQuality.original => Icons.graphic_eq_rounded,
  AudioQuality.high => Icons.high_quality_outlined,
  AudioQuality.medium => Icons.music_note_rounded,
  AudioQuality.low => Icons.data_saver_on_rounded,
};

/// Single-choice quality picker shared by the player and the settings page.
/// [asList] spells out what each quality means, one below the other.
Future<AudioQuality?> showAudioQualityPicker(
  BuildContext context, {
  required String title,
  String? subtitle,
  required List<AudioQuality> profiles,
  required AudioQuality current,
  bool asList = false,
}) {
  if (asList) {
    return showAppSheet<AudioQuality>(
      context,
      builder: (context) {
        final l10n = AppLocalizations.of(context);
        return AppSheet(
          title: title,
          subtitle: subtitle,
          children: [
            for (final quality in profiles)
              AppSheetOption(
                icon: _audioQualityIcon(quality),
                title: audioQualityLabel(l10n, quality),
                subtitle: _audioQualityDescription(l10n, quality),
                selected: quality == current,
                onTap: () => Navigator.pop(context, quality),
              ),
          ],
        );
      },
    );
  }
  return showAppSheet<AudioQuality>(
    context,
    alwaysFromBottom: true,
    builder: (context) => AppSheet(
      title: title,
      subtitle: subtitle,
      centered: true,
      children: [
        _AudioQualityRow(
          profiles: profiles,
          current: current,
          onSelected: (quality) => Navigator.of(context).pop(quality),
        ),
      ],
    ),
  );
}

/// Equal-width quality tiles, centered as one group. They wrap onto more rows
/// when the width or the text size leaves no room for a single one.
class _AudioQualityRow extends StatelessWidget {
  const _AudioQualityRow({
    required this.profiles,
    required this.current,
    required this.onSelected,
  });

  static const _gap = 8.0;
  static const _minTileWidth = 76.0;
  static const _maxTileWidth = 124.0;

  final List<AudioQuality> profiles;
  final AudioQuality current;
  final ValueChanged<AudioQuality> onSelected;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final minWidth = MediaQuery.textScalerOf(context).scale(_minTileWidth);
        final fitting = ((constraints.maxWidth + _gap) / (minWidth + _gap))
            .floor()
            .clamp(1, profiles.length);
        // Avoid a lone tile on the last row: four tiles go 4, then 2 + 2.
        final columns = fitting == 3 && profiles.length == 4 ? 2 : fitting;
        final width = ((constraints.maxWidth - _gap * (columns - 1)) / columns)
            .clamp(0.0, math.max(_maxTileWidth, minWidth));
        return Center(
          child: Wrap(
            alignment: WrapAlignment.center,
            spacing: _gap,
            runSpacing: _gap,
            children: [
              for (final quality in profiles)
                SizedBox(
                  // Floored so rounding never pushes the last tile down a row.
                  width: width.floorToDouble(),
                  child: AudioQualityOptionTile(
                    quality: quality,
                    selected: quality == current,
                    onTap: () => onSelected(quality),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

class AudioQualityOptionTile extends StatelessWidget {
  const AudioQualityOptionTile({
    required this.quality,
    required this.selected,
    required this.onTap,
    super.key,
  });

  final AudioQuality quality;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final tokens = context.followTokens;
    final textTheme = Theme.of(context).textTheme;
    final bitrate = quality.bitrate;
    final radius = BorderRadius.circular(tokens.radiusCard);
    return Semantics(
      button: true,
      selected: selected,
      inMutuallyExclusiveGroup: true,
      label:
          '${audioQualityLabel(l10n, quality)}, '
          '${_audioQualityDescription(l10n, quality)}',
      excludeSemantics: true,
      onTap: onTap,
      child: Material(
        color: selected
            ? tokens.brandPrimary.withValues(alpha: 0.14)
            : tokens.surfaceElevated,
        shape: RoundedRectangleBorder(
          borderRadius: radius,
          side: BorderSide(
            color: selected ? tokens.brandPrimary : tokens.surfaceElevated,
            width: 1.5,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 14),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  selected
                      ? Icons.check_circle_rounded
                      : _audioQualityIcon(quality),
                  size: 24,
                  color: selected ? tokens.brandPrimary : tokens.textSecondary,
                ),
                const SizedBox(height: 8),
                Text(
                  bitrate == null ? l10n.get('originalAudio') : '$bitrate kbps',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.labelLarge?.copyWith(
                    color: selected ? tokens.brandPrimary : tokens.textPrimary,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  bitrate == null
                      ? l10n.get('audioQualitySource')
                      : l10n.format('audioQualityDataUsageShort', {
                          'size': _megabytesPerMinute(bitrate),
                        }),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.bodySmall?.copyWith(fontSize: 11),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

String _formatSampleRateKHz(int sampleRateHz) {
  final khz = sampleRateHz / 1000;
  final text = khz.toStringAsFixed(1);
  return '${text.endsWith('.0') ? text.substring(0, text.length - 2) : text} kHz';
}

class AudioQualityMenu extends ConsumerWidget {
  const AudioQualityMenu({
    required this.track,
    this.showLabel = false,
    super.key,
  });

  final Track track;

  /// Shows the active quality as a pill instead of a bare icon.
  final bool showLabel;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final profiles = ref.watch(availableAudioQualitiesProvider).value;
    if (profiles == null || profiles.length < 2) return const SizedBox.shrink();

    final preferred =
        ref.watch(streamingAudioQualityProvider).value ?? AudioQuality.original;
    final service = ref.watch(audioPlayerServiceProvider);
    final pending = ref.watch(pendingAudioQualityProvider);
    final l10n = AppLocalizations.of(context);
    return ValueListenableBuilder(
      valueListenable: service.audioRepresentation,
      builder: (context, representation, _) {
        final current = representation?.trackId == track.id
            ? representation
            : null;
        final actual = current?.quality ?? preferred;
        final offline = current?.offline == true;
        final format = track.codec ?? track.format;
        final detail = actual == AudioQuality.original && format != null
            ? [
                format.toUpperCase(),
                if (track.bitDepth != null) '${track.bitDepth} bit',
                if (track.sampleRateHz != null)
                  _formatSampleRateKHz(track.sampleRateHz!),
              ].join(' · ')
            : audioQualityLabel(l10n, actual);

        Future<void> open() async {
          if (offline) {
            await showAppSheet<void>(
              context,
              alwaysFromBottom: true,
              builder: (context) => AppSheet(
                title: l10n.get('audioQuality'),
                centered: true,
                children: [
                  AppSheetOption(
                    icon: Icons.offline_pin_rounded,
                    title: l10n.get('offlineAudio'),
                    subtitle: detail,
                    onTap: null,
                  ),
                ],
              ),
            );
            return;
          }
          final preference = ref.read(streamingAudioQualityProvider.notifier);
          final selected = await showAudioQualityPicker(
            context,
            title: l10n.get('audioQuality'),
            subtitle: l10n.format('audioQualityNowPlaying', {'detail': detail}),
            profiles: profiles,
            current: actual,
          );
          if (selected == null) return;
          await preference.select(selected);
          final switched = await service.switchAudioQuality(selected);
          if (!switched && context.mounted) {
            SnackBarHelper.showError(
              context,
              l10n.get('audioQualitySwitchFailed'),
            );
          }
        }

        final icon = offline
            ? Icons.offline_pin_rounded
            : _audioQualityIcon(actual);
        if (!showLabel) {
          return IconButton(
            key: audioQualityTriggerKey,
            tooltip: l10n.get('audioQuality'),
            icon: Icon(icon),
            iconSize: 20,
            onPressed: open,
          );
        }

        final tokens = context.followTokens;
        return Tooltip(
          message: l10n.get('audioQuality'),
          child: TextButton.icon(
            key: audioQualityTriggerKey,
            onPressed: open,
            icon: pending == null
                ? Icon(icon, size: 16)
                : const SizedBox.square(
                    dimension: 14,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
            label: Text(
              pending != null
                  ? l10n.format('audioQualitySwitching', {
                      'quality': audioQualityLabel(l10n, pending),
                    })
                  : offline
                  ? '${l10n.get('offlineAudio')} · $detail'
                  : detail,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            style: TextButton.styleFrom(
              foregroundColor: tokens.textSecondary,
              backgroundColor: tokens.textPrimary.withValues(alpha: 0.07),
              minimumSize: const Size(0, 32),
              padding: const EdgeInsets.symmetric(horizontal: 14),
              tapTargetSize: MaterialTapTargetSize.padded,
              shape: const StadiumBorder(),
              textStyle: Theme.of(context).textTheme.labelMedium,
            ),
          ),
        );
      },
    );
  }
}
