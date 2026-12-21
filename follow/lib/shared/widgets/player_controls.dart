import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:follow/core/l10n/l10n.dart';
import 'package:follow/data/providers/audio_provider.dart';
import 'package:follow/shared/widgets/play_queue_sheet.dart';
import 'package:follow/data/models/track.dart';

class LikeButton extends ConsumerWidget {
  final Track track;
  final double size;

  const LikeButton({
    required this.track,
    this.size = 24.0,
    super.key,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final isFavoriteAsync = ref.watch(isFavoriteProvider(track.id));
    final isFav = isFavoriteAsync.value ?? false;

    return IconButton(
      tooltip: isFav ? l10n.get('unfavorite') : l10n.get('favorite'),
      icon: isFavoriteAsync.when(
        data: (isFav) => Icon(
          isFav ? Icons.favorite_rounded : Icons.favorite_border_rounded,
          color: isFav ? Colors.red : null,
          size: size,
        ),
        loading: () => SizedBox(
          width: size * 0.6, 
          height: size * 0.6, 
          child: const CircularProgressIndicator(strokeWidth: 2),
        ),
        error: (_, __) => Icon(Icons.favorite_border_rounded, size: size),
      ),
      onPressed: () {
        ref.read(isFavoriteProvider(track.id).notifier).toggle();
      },
    );
  }
}

class PlayPauseButton extends ConsumerWidget {
  final bool isPlaying;
  final bool isBuffering;
  final double size;
  final Color? color;
  final Color? backgroundColor;

  const PlayPauseButton({
    required this.isPlaying,
    this.isBuffering = false,
    this.size = 32.0,
    this.color,
    this.backgroundColor,
    super.key,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final audioService = ref.watch(audioPlayerServiceProvider);

    final Widget content = isBuffering
        ? SizedBox(
            width: size * 0.72,
            height: size * 0.72,
            child: CircularProgressIndicator(
              strokeWidth: 2.2,
              color: color ?? Theme.of(context).colorScheme.primary,
            ),
          )
        : Icon(
            isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
            size: size,
            color: color,
          );

    if (backgroundColor != null) {
      return Container(
        width: size * 1.5,
        height: size * 1.5,
        decoration: BoxDecoration(
          color: backgroundColor,
          shape: BoxShape.circle,
        ),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: isBuffering
                ? null
                : () {
                    if (isPlaying) {
                      audioService.pause();
                    } else {
                      audioService.play();
                    }
                  },
            customBorder: const CircleBorder(),
            child: Center(child: content),
          ),
        ),
      );
    }

    return IconButton(
      icon: content,
      onPressed: isBuffering
          ? null
          : () {
              if (isPlaying) {
                audioService.pause();
              } else {
                audioService.play();
              }
            },
    );
  }
}

class PlayModeButton extends ConsumerWidget {
  final double size;

  const PlayModeButton({
    this.size = 24.0,
    super.key,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final mode = ref.watch(playerModeProvider);

    final (icon, tooltip) = switch (mode) {
      PlayMode.sequence => (
        Icons.repeat_rounded,
        l10n.get('playModeSequenceTooltip'),
      ),
      PlayMode.shuffle => (
        Icons.shuffle_rounded,
        l10n.get('playModeShuffleTooltip'),
      ),
      PlayMode.single => (
        Icons.repeat_one_rounded,
        l10n.get('playModeSingleTooltip'),
      ),
    };

    return IconButton(
      tooltip: tooltip,
      icon: Icon(icon, size: size),
      onPressed: () {
        ref.read(playerModeProvider.notifier).nextMode();
      },
    );
  }
}

class PlaylistButton extends ConsumerWidget {
  final double size;

  const PlaylistButton({
    this.size = 24.0,
    super.key,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    return IconButton(
      tooltip: l10n.get('playQueue'),
      icon: Icon(Icons.format_list_bulleted_rounded, size: size),
      onPressed: () {
        showModalBottomSheet(
          context: context,
          isScrollControlled: true,
          showDragHandle: false,
          backgroundColor: Colors.transparent,
          builder: (context) => const PlayQueueSheet(),
        );
      },
    );
  }
}
