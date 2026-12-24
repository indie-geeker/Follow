import 'package:follow/shared/widgets/player/audio_quality_menu.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:follow/core/l10n/l10n.dart';
import 'package:follow/core/theme/follow_theme_tokens.dart';
import 'package:follow/core/theme/player_palette.dart';
import 'package:follow/core/theme/player_palette_provider.dart';
import 'package:follow/core/utils/duration_utils.dart';
import 'package:follow/core/utils/snackbar_helper.dart';
import 'package:follow/data/models/track.dart';
import 'package:follow/data/providers/audio_provider.dart';
import 'package:follow/data/providers/lyrics_provider.dart';
import 'package:follow/shared/widgets/player/player_aurora_background.dart';
import 'package:follow/shared/widgets/player_controls.dart';
import 'package:follow/shared/widgets/player_progress_bar.dart';
import 'package:follow/shared/widgets/surfaces/glass_panel.dart';
import 'package:follow/shared/widgets/track_cover_image.dart';

class DesktopPlayerBar extends ConsumerWidget {
  final Track currentTrack;

  const DesktopPlayerBar({required this.currentTrack, super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final tokens = context.followTokens;
    final paletteRequest = PlayerPaletteRequest.fromTrack(
      currentTrack,
      theme.brightness,
    );
    final paletteAsync = ref.watch(playerPaletteProvider(paletteRequest));
    final palette =
        paletteAsync.value ??
        PlayerPalette.fallback(brightness: theme.brightness, tokens: tokens);
    final isPlayingAsync = ref.watch(isPlayingProvider);
    final isBuffering = ref.watch(isBufferingProvider).value ?? false;
    final isLyricsVisible = ref.watch(lyricsOverlayVisibleProvider);
    final audioService = ref.watch(audioPlayerServiceProvider);

    final isPlaying = isPlayingAsync.value ?? false;

    return SizedBox(
      height: 80,
      child: PlayerAuroraBackground(
        track: currentTrack,
        palette: palette,
        paletteReady: paletteAsync.hasValue,
        child: BackdropGroup(
          child: GlassPanel(
            key: const ValueKey('desktop-player-bar-glass'),
            tier: GlassTier.standard,
            borderRadius: BorderRadius.zero,
            child: Row(
              children: [
                // Track info
                Expanded(
                  flex: 2,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Row(
                      children: [
                        // Cover - tap to toggle lyrics overlay
                        TrackCoverImage(
                          track: currentTrack,
                          size: 56,
                          memCacheWidth: 168,
                          borderRadius: BorderRadius.circular(8),
                          onTap: () {
                            ref
                                .read(lyricsOverlayVisibleProvider.notifier)
                                .toggle();
                          },
                        ),
                        const SizedBox(width: 12),
                        // Info
                        Expanded(
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                currentTrack.title,
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  fontWeight: FontWeight.w600,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              Text(
                                currentTrack.artist?.name ?? '',
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: theme.colorScheme.onSurfaceVariant,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                // Controls
                Expanded(
                  flex: 3,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        // Control buttons
                        SizedBox(
                          height: 32,
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              const PlayModeButton(size: 20),
                              const SizedBox(width: 12),
                              IconButton(
                                tooltip: l10n.get('previousTrack'),
                                icon: const Icon(Icons.skip_previous_rounded),
                                iconSize: 24,
                                visualDensity: VisualDensity.compact,
                                padding: EdgeInsets.zero,
                                constraints: const BoxConstraints(
                                  minWidth: 32,
                                  minHeight: 32,
                                  maxHeight: 32,
                                ),
                                onPressed: () {
                                  audioService.playPrevious();
                                },
                              ),
                              const SizedBox(width: 4),
                              PlayPauseButton(
                                isPlaying: isPlaying,
                                isBuffering: isBuffering,
                                size: 22,
                                backgroundColor: palette.primaryControl,
                                color: palette.onPrimaryControl,
                              ),
                              const SizedBox(width: 4),
                              IconButton(
                                tooltip: l10n.get('nextTrack'),
                                icon: const Icon(Icons.skip_next_rounded),
                                iconSize: 24,
                                visualDensity: VisualDensity.compact,
                                padding: EdgeInsets.zero,
                                constraints: const BoxConstraints(
                                  minWidth: 32,
                                  minHeight: 32,
                                  maxHeight: 32,
                                ),
                                onPressed: () {
                                  audioService.playNext();
                                },
                              ),
                              const SizedBox(width: 12),
                              const SizedBox(width: 20),
                            ],
                          ),
                        ),
                        const SizedBox(height: 8),
                        // Progress bar
                        Flexible(
                          child: _DesktopPlayerProgress(
                            trackDurationSeconds: currentTrack.durationSeconds,
                            palette: palette,
                            audioService: audioService,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                // Volume & actions
                Expanded(
                  flex: 3,
                  child: Padding(
                    padding: const EdgeInsets.only(right: 16),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        AudioQualityMenu(track: currentTrack),
                        LikeButton(track: currentTrack, size: 20),
                        const SizedBox(width: 8),
                        const PlaylistButton(size: 20),
                        const SizedBox(width: 8),
                        IconButton(
                          tooltip: isLyricsVisible
                              ? l10n.get('hideLyrics')
                              : l10n.get('showLyrics'),
                          icon: Icon(
                            Icons.lyrics,
                            color: isLyricsVisible
                                ? palette.primaryControl
                                : null,
                          ),
                          iconSize: 18,
                          visualDensity: VisualDensity.compact,
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(
                            minWidth: 32,
                            minHeight: 32,
                          ),
                          onPressed: () {
                            ref
                                .read(lyricsOverlayVisibleProvider.notifier)
                                .toggle();
                          },
                        ),
                        const SizedBox(width: 8),
                        Flexible(
                          child: _DesktopVolumeControl(
                            palette: palette,
                            audioService: audioService,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _DesktopPlayerProgress extends ConsumerStatefulWidget {
  const _DesktopPlayerProgress({
    required this.trackDurationSeconds,
    required this.palette,
    required this.audioService,
  });

  final int trackDurationSeconds;
  final PlayerPalette palette;
  final AudioPlayerService audioService;

  @override
  ConsumerState<_DesktopPlayerProgress> createState() =>
      _DesktopPlayerProgressState();
}

class _DesktopPlayerProgressState
    extends ConsumerState<_DesktopPlayerProgress> {
  double? _dragValueMs;

  @override
  Widget build(BuildContext context) {
    final position = ref.watch(playerPositionProvider).value ?? Duration.zero;
    final buffered =
        ref.watch(playerBufferedPositionProvider).value ?? Duration.zero;
    final streamedDuration = ref.watch(playerDurationProvider).value;
    final trackDuration = Duration(seconds: widget.trackDurationSeconds);
    final fallbackDuration = trackDuration.inSeconds > 0
        ? trackDuration
        : const Duration(seconds: 1);
    final duration = streamedDuration == null || streamedDuration.inSeconds <= 1
        ? fallbackDuration
        : streamedDuration;
    final maxMs = duration.inMilliseconds.toDouble();
    final effectiveMs = (_dragValueMs ?? position.inMilliseconds.toDouble())
        .clamp(0.0, maxMs);
    final displayPosition = Duration(milliseconds: effectiveMs.toInt());

    return RepaintBoundary(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Row(
          children: [
            Text(
              formatDuration(displayPosition),
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: SliderTheme(
                data: SliderThemeData(
                  activeTrackColor: widget.palette.progress,
                  secondaryActiveTrackColor: Theme.of(
                    context,
                  ).colorScheme.onSurface.withValues(alpha: bufferedTrackAlpha),
                  trackHeight: 2,
                  thumbShape: const RoundSliderThumbShape(
                    enabledThumbRadius: 4,
                  ),
                  overlayShape: const RoundSliderOverlayShape(
                    overlayRadius: 12,
                  ),
                ),
                child: Slider(
                  value: effectiveMs,
                  secondaryTrackValue: buffered.inMilliseconds.toDouble().clamp(
                    0.0,
                    maxMs,
                  ),
                  max: maxMs,
                  onChangeStart: (value) {
                    setState(() => _dragValueMs = value);
                  },
                  onChanged: (value) {
                    setState(() => _dragValueMs = value);
                  },
                  onChangeEnd: (value) async {
                    setState(() => _dragValueMs = null);
                    try {
                      await widget.audioService.seek(
                        Duration(milliseconds: value.toInt()),
                      );
                    } catch (_) {
                      if (context.mounted) {
                        SnackBarHelper.showError(
                          context,
                          AppLocalizations.of(
                            context,
                          ).get('cannotSeekPlayback'),
                        );
                      }
                    }
                  },
                ),
              ),
            ),
            const SizedBox(width: 8),
            Text(
              formatDuration(duration),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }
}

class _DesktopVolumeControl extends ConsumerStatefulWidget {
  const _DesktopVolumeControl({
    required this.palette,
    required this.audioService,
  });

  final PlayerPalette palette;
  final AudioPlayerService audioService;

  @override
  ConsumerState<_DesktopVolumeControl> createState() =>
      _DesktopVolumeControlState();
}

class _DesktopVolumeControlState extends ConsumerState<_DesktopVolumeControl> {
  double _lastAudibleVolume = 1.0;

  @override
  Widget build(BuildContext context) {
    final volume = ref.watch(playerVolumeProvider).value ?? 1.0;
    if (volume > 0) {
      _lastAudibleVolume = volume;
    }

    final volumeIcon = volume <= 0
        ? Icons.volume_off_rounded
        : volume < 0.5
        ? Icons.volume_down_rounded
        : Icons.volume_up_rounded;

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          tooltip: volume <= 0
              ? AppLocalizations.of(context).get('unmute')
              : AppLocalizations.of(context).get('mute'),
          icon: Icon(volumeIcon, size: 18),
          visualDensity: VisualDensity.compact,
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
          onPressed: () {
            final (nextVolume, remembered) = nextMuteVolume(
              current: volume,
              lastAudible: _lastAudibleVolume,
            );
            _lastAudibleVolume = remembered;
            widget.audioService.setVolume(nextVolume);
          },
        ),
        const SizedBox(width: 4),
        Flexible(
          child: ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 56, maxWidth: 136),
            child: SliderTheme(
              data: SliderThemeData(
                activeTrackColor: widget.palette.progress,
                trackHeight: 2,
                thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 4),
                overlayShape: const RoundSliderOverlayShape(overlayRadius: 12),
              ),
              child: Slider(
                value: volume.clamp(0.0, 1.0),
                onChanged: (value) {
                  if (value > 0) {
                    _lastAudibleVolume = value;
                  }
                  widget.audioService.setVolume(value);
                },
              ),
            ),
          ),
        ),
      ],
    );
  }
}
