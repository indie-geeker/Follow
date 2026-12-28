import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:follow/core/l10n/l10n.dart';
import 'package:follow/core/theme/follow_theme_tokens.dart';
import 'package:follow/shared/widgets/lyrics/lyrics_peek.dart';
import 'package:follow/shared/widgets/player/player_control_button.dart';
import 'package:follow/shared/widgets/player/player_mode_control.dart';

const playerPlayButtonKey = ValueKey('player-primary-control');
const playerLyricsToggleKey = ValueKey('player-visual-mode-toggle');

/// Playback buttons along the top of a wide circle that rises from the bottom
/// of the screen, with the line being sung below them; it opens the lyrics.
class OrbitPlayerControls extends StatelessWidget {
  const OrbitPlayerControls({
    super.key,
    required this.isPlaying,
    required this.isBuffering,
    required this.showingLyrics,
    required this.onPlayPause,
    required this.onPrevious,
    required this.onNext,
    required this.onShowQueue,
    required this.onToggleLyrics,
    this.paintPanel = true,
  });

  final bool isPlaying;
  final bool isBuffering;
  final bool showingLyrics;
  final VoidCallback onPlayPause;
  final VoidCallback onPrevious;
  final VoidCallback onNext;
  final VoidCallback onShowQueue;
  final VoidCallback onToggleLyrics;

  /// Draws the circle. Off where the controls share the width with the record.
  final bool paintPanel;

  static const height = 136.0;
  static const _maxWidth = 480.0;
  static const _sideButton = 56.0;
  static const _lyricsInset = 32.0;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final tokens = context.followTokens;
    final playLabel = l10n.get(
      isBuffering
          ? 'loadingShort'
          : isPlaying
          ? 'pause'
          : 'play',
    );

    return SizedBox(
      height: height,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final fullWidth = constraints.maxWidth;
          final width = math.min(fullWidth, _maxWidth);
          final play = math.min(84.0, width * 0.215);
          final radius = fullWidth * 4 / 3;
          double drop(double dx) =>
              radius - math.sqrt(radius * radius - dx * dx);

          Widget side(double fraction, Widget child) {
            final dx = width * fraction;
            return Positioned(
              left: fullWidth / 2 + dx - _sideButton / 2,
              top: 42 + drop(dx) - _sideButton / 2,
              width: _sideButton,
              height: _sideButton,
              child: Center(child: child),
            );
          }

          return CustomPaint(
            painter: paintPanel ? _PanelPainter(radius, tokens) : null,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                side(
                  -0.397,
                  PlayerModeControl(
                    activeColor: tokens.brandPrimary,
                    padding: 16,
                  ),
                ),
                side(
                  -0.213,
                  PlayerControlButton(
                    icon: Icons.skip_previous_rounded,
                    size: 32,
                    filled: false,
                    tooltip: l10n.get('previousTrack'),
                    onPressed: onPrevious,
                  ),
                ),
                Positioned(
                  left: (fullWidth - play) / 2,
                  top: 42 - play / 2,
                  width: play,
                  height: play,
                  child: Tooltip(
                    message: playLabel,
                    excludeFromSemantics: true,
                    child: Semantics(
                      container: true,
                      button: true,
                      label: playLabel,
                      child: Material(
                        key: playerPlayButtonKey,
                        color: tokens.brandPrimary,
                        shape: const CircleBorder(),
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          onTap: onPlayPause,
                          child: Center(
                            child: isBuffering
                                ? SizedBox.square(
                                    dimension: 28,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 3,
                                      color: tokens.onBrandPrimary,
                                    ),
                                  )
                                : Icon(
                                    isPlaying
                                        ? Icons.pause_rounded
                                        : Icons.play_arrow_rounded,
                                    size: play * 0.48,
                                    color: tokens.onBrandPrimary,
                                  ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                side(
                  0.213,
                  PlayerControlButton(
                    icon: Icons.skip_next_rounded,
                    size: 32,
                    filled: false,
                    tooltip: l10n.get('nextTrack'),
                    onPressed: onNext,
                  ),
                ),
                side(
                  0.397,
                  PlayerControlButton(
                    icon: Icons.queue_music_rounded,
                    size: 24,
                    padding: 16,
                    filled: false,
                    tooltip: l10n.get('currentPlayQueue'),
                    onPressed: onShowQueue,
                  ),
                ),
                Positioned(
                  left: (fullWidth - width) / 2 + _lyricsInset,
                  right: (fullWidth - width) / 2 + _lyricsInset,
                  bottom: 0,
                  height: 48,
                  // With the lyrics open above, their lines are not repeated.
                  child: showingLyrics
                      ? Center(
                          child: Semantics(
                            container: true,
                            selected: true,
                            child: TextButton(
                              key: playerLyricsToggleKey,
                              onPressed: onToggleLyrics,
                              style: TextButton.styleFrom(
                                minimumSize: const Size(100, 48),
                                foregroundColor: tokens.brandPrimary,
                                textStyle: Theme.of(context)
                                    .textTheme
                                    .titleMedium
                                    ?.copyWith(
                                      fontSize: 16,
                                      fontWeight: FontWeight.w500,
                                    ),
                              ),
                              child: Text(l10n.get('lyrics'), maxLines: 1),
                            ),
                          ),
                        )
                      : LyricsPeek(
                          key: playerLyricsToggleKey,
                          onTap: onToggleLyrics,
                        ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _PanelPainter extends CustomPainter {
  const _PanelPainter(this.radius, this.tokens);

  final double radius;
  final FollowThemeTokens tokens;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, 42 + radius);
    canvas
      ..drawCircle(center, radius, Paint()..color = tokens.surface)
      ..drawCircle(
        center,
        radius,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5
          ..color = tokens.outline,
      );
  }

  @override
  bool shouldRepaint(_PanelPainter oldDelegate) =>
      radius != oldDelegate.radius || tokens != oldDelegate.tokens;
}
