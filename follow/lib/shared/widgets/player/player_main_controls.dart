import 'package:flutter/material.dart';
import 'package:follow/core/l10n/l10n.dart';
import 'package:follow/core/theme/follow_theme_tokens.dart';
import 'package:follow/core/theme/player_palette.dart';
import 'package:follow/shared/widgets/player/player_control_button.dart';
import 'package:follow/shared/widgets/player/player_mode_control.dart';

/// Transport row: previous, a dominant play/pause button, and next.
class PlayerMainControls extends StatelessWidget {
  final bool isPlaying;
  final bool isBuffering;
  final VoidCallback onPlayPause;
  final VoidCallback onPrevious;
  final VoidCallback onNext;
  final PlayerPalette? palette;

  /// Shrinks the row for short screens.
  final bool compact;

  const PlayerMainControls({
    super.key,
    required this.isPlaying,
    this.isBuffering = false,
    required this.onPlayPause,
    required this.onPrevious,
    required this.onNext,
    this.palette,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final brightness = Theme.of(context).brightness;
    final resolvedPalette =
        palette ??
        PlayerPalette.fallback(
          brightness: brightness,
          tokens: context.followTokens,
        );
    final playLabel = isBuffering
        ? l10n.get('loadingShort')
        : (isPlaying ? l10n.get('pause') : l10n.get('play'));
    final playSize = compact ? 60.0 : 72.0;
    final gap = SizedBox(width: compact ? 24 : 32);

    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        PlayerControlButton(
          icon: Icons.skip_previous_rounded,
          size: 36,
          padding: 10,
          filled: false,
          tooltip: l10n.get('previousTrack'),
          onPressed: onPrevious,
        ),
        gap,
        Tooltip(
          message: playLabel,
          child: Semantics(
            button: true,
            label: playLabel,
            child: GestureDetector(
              onTap: onPlayPause,
              child: SizedBox.square(
                dimension: playSize,
                child: DecoratedBox(
                  key: const ValueKey('player-primary-control'),
                  decoration: BoxDecoration(
                    color: resolvedPalette.primaryControl,
                    shape: BoxShape.circle,
                    boxShadow: [
                      BoxShadow(
                        color: resolvedPalette.glow.withValues(alpha: 0.36),
                        blurRadius: 20,
                        offset: const Offset(0, 6),
                      ),
                    ],
                  ),
                  child: isBuffering
                      ? Center(
                          child: SizedBox.square(
                            dimension: 28,
                            child: CircularProgressIndicator(
                              strokeWidth: 3,
                              color: resolvedPalette.onPrimaryControl,
                            ),
                          ),
                        )
                      : Icon(
                          isPlaying
                              ? Icons.pause_rounded
                              : Icons.play_arrow_rounded,
                          color: resolvedPalette.onPrimaryControl,
                          size: compact ? 34 : 42,
                        ),
                ),
              ),
            ),
          ),
        ),
        gap,
        PlayerControlButton(
          icon: Icons.skip_next_rounded,
          size: 36,
          padding: 10,
          filled: false,
          tooltip: l10n.get('nextTrack'),
          onPressed: onNext,
        ),
      ],
    );
  }
}

/// Play mode and queue at the edges, with room for [child] between them.
class PlayerSecondaryControls extends StatelessWidget {
  const PlayerSecondaryControls({
    super.key,
    required this.onShowQueue,
    this.child,
  });

  final VoidCallback onShowQueue;
  final Widget? child;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      const PlayerModeControl(),
      Expanded(child: Center(child: child)),
      PlayerControlButton(
        icon: Icons.queue_music_rounded,
        size: 24,
        filled: false,
        tooltip: AppLocalizations.of(context).get('currentPlayQueue'),
        onPressed: onShowQueue,
      ),
    ],
  );
}
