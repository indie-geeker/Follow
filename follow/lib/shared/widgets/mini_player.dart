import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:follow/core/l10n/l10n.dart';
import 'package:follow/data/providers/audio_provider.dart';
import 'package:follow/shared/widgets/track_cover_image.dart';
import 'package:follow/shared/widgets/player_controls.dart';
import 'package:follow/shared/widgets/player_progress_bar.dart';

/// Mini Player Widget - Shows at bottom of screen when playing
class MiniPlayer extends ConsumerWidget {
  final VoidCallback? onTap;

  /// Drops the bar's own surface when a parent panel already paints one.
  final bool embedded;

  const MiniPlayer({super.key, this.onTap, this.embedded = false});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final currentTrack = ref.watch(currentTrackProvider);
    final isPlayingAsync = ref.watch(isPlayingProvider);

    if (currentTrack == null) {
      return const SizedBox.shrink();
    }

    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final isPlaying = isPlayingAsync.when(
      data: (v) => v,
      loading: () => false,
      error: (_, __) => false,
    );
    final isBuffering = ref.watch(isBufferingProvider).value ?? false;

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        height: 64,
        decoration: embedded
            ? null
            : BoxDecoration(
                color: theme.colorScheme.surfaceContainerHighest,
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.1),
                    blurRadius: 8,
                    offset: const Offset(0, -2),
                  ),
                ],
              ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Progress bar
            _MiniPlayerProgress(
              trackDurationSeconds: currentTrack.durationSeconds,
            ),
            // Content
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final isCompact = constraints.maxWidth < 600;

                  return Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: Row(
                      children: [
                        TrackCoverImage(
                          track: currentTrack,
                          size: 48,
                          borderRadius: BorderRadius.circular(6),
                        ),
                        const SizedBox(width: 12),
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
                        if (!isCompact) ...[
                          Tooltip(
                            message: l10n.get('favorite'),
                            child: LikeButton(track: currentTrack),
                          ),
                          const SizedBox(width: 4),
                        ],
                        Tooltip(
                          message: isBuffering
                              ? l10n.get('loadingShort')
                              : (isPlaying
                                    ? l10n.get('pause')
                                    : l10n.get('play')),
                          child: SizedBox.square(
                            dimension: 48,
                            child: PlayPauseButton(
                              isPlaying: isPlaying,
                              isBuffering: isBuffering,
                            ),
                          ),
                        ),
                        const SizedBox(width: 4),
                        _NextButton(),
                        if (!isCompact) ...[
                          const SizedBox(width: 4),
                          Tooltip(
                            message: l10n.get('playMode'),
                            child: const PlayModeButton(),
                          ),
                          const SizedBox(width: 4),
                          Tooltip(
                            message: l10n.get('playQueue'),
                            child: const PlaylistButton(),
                          ),
                        ],
                      ],
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MiniPlayerProgress extends ConsumerWidget {
  const _MiniPlayerProgress({required this.trackDurationSeconds});

  final int trackDurationSeconds;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final positionAsync = ref.watch(playerPositionProvider);
    final durationAsync = ref.watch(playerDurationProvider);
    final buffered =
        ref.watch(playerBufferedPositionProvider).value ?? Duration.zero;
    final position = positionAsync.when(
      data: (value) => value ?? Duration.zero,
      loading: () => Duration.zero,
      error: (_, __) => Duration.zero,
    );
    final trackDuration = Duration(seconds: trackDurationSeconds);
    final fallbackDuration = trackDuration.inSeconds > 0
        ? trackDuration
        : const Duration(seconds: 1);
    final duration = durationAsync.when(
      data: (value) {
        if (value == null || value.inSeconds <= 1) {
          return fallbackDuration;
        }
        return value;
      },
      loading: () => fallbackDuration,
      error: (_, __) => fallbackDuration,
    );
    final progress = duration.inMilliseconds > 0
        ? position.inMilliseconds / duration.inMilliseconds
        : 0.0;
    final bufferedProgress = duration.inMilliseconds > 0
        ? buffered.inMilliseconds / duration.inMilliseconds
        : 0.0;
    final colorScheme = Theme.of(context).colorScheme;

    return RepaintBoundary(
      child: ColoredBox(
        color: colorScheme.surfaceContainerHighest,
        child: Stack(
          children: [
            Positioned.fill(
              child: FractionallySizedBox(
                key: const ValueKey('player-buffered-fill'),
                alignment: AlignmentDirectional.centerStart,
                widthFactor: bufferedProgress.clamp(0.0, 1.0),
                child: ColoredBox(
                  color: colorScheme.onSurface.withValues(
                    alpha: bufferedTrackAlpha,
                  ),
                ),
              ),
            ),
            LinearProgressIndicator(
              value: progress.clamp(0.0, 1.0),
              minHeight: 2,
              backgroundColor: Colors.transparent,
              valueColor: AlwaysStoppedAnimation(colorScheme.primary),
            ),
          ],
        ),
      ),
    );
  }
}

class _NextButton extends ConsumerWidget {
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    return IconButton(
      tooltip: l10n.get('nextTrack'),
      icon: const Icon(Icons.skip_next_rounded),
      iconSize: 28,
      constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
      onPressed: () async {
        try {
          await ref.read(audioPlayerServiceProvider).playNext();
        } catch (_) {
          if (!context.mounted) return;
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text(l10n.get('cannotPlayNext'))));
        }
      },
    );
  }
}
