import 'package:flutter/material.dart';
import 'package:follow/core/l10n/l10n.dart';
import 'package:follow/core/theme/follow_theme_tokens.dart';
import 'package:follow/core/theme/player_palette.dart';
import 'package:follow/shared/widgets/player/player_control_button.dart';
import 'package:follow/shared/widgets/player/player_mode_control.dart';

/// Main playback controls row including mode, prev, play/pause and next.
class PlayerMainControls extends StatelessWidget {
  final bool isPlaying;
  final bool isBuffering;
  final VoidCallback onPlayPause;
  final VoidCallback onPrevious;
  final VoidCallback onNext;
  final VoidCallback onShowQueue;
  final PlayerPalette? palette;

  const PlayerMainControls({
    super.key,
    required this.isPlaying,
    this.isBuffering = false,
    required this.onPlayPause,
    required this.onPrevious,
    required this.onNext,
    required this.onShowQueue,
    this.palette,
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
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: SizedBox(
        width: double.infinity,
        height: 56,
        child: Row(
          children: [
            const Expanded(child: Center(child: PlayerModeControl())),
            Expanded(
              child: Center(
                child: PlayerControlButton(
                  icon: Icons.skip_previous_rounded,
                  size: 24,
                  tooltip: l10n.get('previousTrack'),
                  onPressed: onPrevious,
                ),
              ),
            ),
            Expanded(
              child: Center(
                child: Tooltip(
                  message: isBuffering
                      ? l10n.get('loadingShort')
                      : (isPlaying ? l10n.get('pause') : l10n.get('play')),
                  child: Semantics(
                    button: true,
                    label: isBuffering
                        ? l10n.get('loadingShort')
                        : (isPlaying ? l10n.get('pause') : l10n.get('play')),
                    child: GestureDetector(
                      onTap: isBuffering ? null : onPlayPause,
                      child: SizedBox(
                        width: 56,
                        height: 56,
                        child: DecoratedBox(
                          key: const ValueKey('player-primary-control'),
                          decoration: BoxDecoration(
                            color: resolvedPalette.primaryControl,
                            shape: BoxShape.circle,
                            boxShadow: [
                              BoxShadow(
                                color: resolvedPalette.glow.withValues(
                                  alpha: 0.36,
                                ),
                                blurRadius: 16,
                                offset: const Offset(0, 6),
                              ),
                            ],
                          ),
                          child: isBuffering
                              ? Center(
                                  child: SizedBox(
                                    width: 24,
                                    height: 24,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2.5,
                                      color: resolvedPalette.onPrimaryControl,
                                    ),
                                  ),
                                )
                              : Icon(
                                  isPlaying
                                      ? Icons.pause_rounded
                                      : Icons.play_arrow_rounded,
                                  color: resolvedPalette.onPrimaryControl,
                                  size: 30,
                                ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            Expanded(
              child: Center(
                child: PlayerControlButton(
                  icon: Icons.skip_next_rounded,
                  size: 24,
                  tooltip: l10n.get('nextTrack'),
                  onPressed: onNext,
                ),
              ),
            ),
            Expanded(
              child: Center(
                child: PlayerControlButton(
                  icon: Icons.queue_music_rounded,
                  size: 24,
                  tooltip: l10n.get('currentPlayQueue'),
                  onPressed: onShowQueue,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
