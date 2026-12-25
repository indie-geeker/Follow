import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:follow/core/theme/follow_theme_tokens.dart';
import 'package:follow/core/theme/spine_colors.dart';
import 'package:follow/shared/widgets/orbit/record_shelf.dart';
import 'package:follow/shared/widgets/orbit/sleeve.dart';
import 'package:follow/shared/widgets/orbit/spinning.dart';

/// An open album: its record slides out of the sleeve and turns while one of
/// its songs plays.
class AlbumStage extends StatefulWidget {
  const AlbumStage({
    super.key,
    required this.title,
    required this.coverUrl,
    required this.colors,
    required this.current,
    required this.spinning,
    this.sleeveSize = 192,
    this.recordSize = 180,
    this.recordOffset = 132,
    this.coverOnLabel = false,
  });

  final String title;
  final String? coverUrl;
  final SpineColors colors;

  /// Whether a song of this album is loaded in the player.
  final bool current;
  final bool spinning;

  final double sleeveSize;
  final double recordSize;

  /// How far the record comes out, from the left edge of the sleeve.
  final double recordOffset;

  /// Whether the cover is on the record's label as well.
  final bool coverOnLabel;

  @override
  State<AlbumStage> createState() => _AlbumStageState();
}

class _AlbumStageState extends State<AlbumStage>
    with SingleTickerProviderStateMixin {
  late final _slide = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 550),
  );
  late final _out = CurvedAnimation(
    parent: _slide,
    curve: const Cubic(0.2, 0.9, 0.3, 1),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_slide.status == AnimationStatus.dismissed) {
      if (MediaQuery.disableAnimationsOf(context)) {
        _slide.value = 1;
      } else {
        _slide.forward();
      }
    }
  }

  @override
  void dispose() {
    _out.dispose();
    _slide.dispose();
    super.dispose();
  }

  Widget _label() {
    final size = widget.recordSize * 0.46;
    return Center(
      child: ClipOval(
        child: SleeveImage(
          coverUrl: widget.coverUrl,
          size: size,
          placeholder: const SizedBox.shrink(),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.followTokens;
    return Padding(
      padding: const EdgeInsets.only(top: 2),
      child: SizedBox(
        height: widget.sleeveSize,
        child: LayoutBuilder(
          builder: (context, constraints) {
            // On narrow phones the record stays a little further in.
            final offset = math.min(
              widget.recordOffset,
              constraints.maxWidth -
                  recordShelfPadding * 1.5 -
                  widget.recordSize,
            );
            return Stack(
              children: [
                AnimatedBuilder(
                  animation: _out,
                  builder: (context, child) => Positioned(
                    left: recordShelfPadding + offset * _out.value,
                    bottom: 0,
                    width: widget.recordSize,
                    height: widget.recordSize,
                    child: child!,
                  ),
                  child: Spinning(
                    spinning: widget.spinning,
                    turn: const Duration(seconds: 12),
                    child: VinylDisc(
                      label: widget.colors.background,
                      edge: widget.current
                          ? tokens.brandPrimary
                          : tokens.plankEdge,
                      child: widget.coverOnLabel ? _label() : null,
                    ),
                  ),
                ),
                Positioned(
                  left: recordShelfPadding,
                  top: 0,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: sleeveRadius,
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.4),
                          offset: const Offset(8, 0),
                          blurRadius: 18,
                        ),
                      ],
                    ),
                    child: SleeveCover(
                      title: widget.title,
                      coverUrl: widget.coverUrl,
                      colors: widget.colors,
                      size: widget.sleeveSize,
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// A record with grooves, and a sheen that makes its turning visible.
class VinylDisc extends StatelessWidget {
  const VinylDisc({
    super.key,
    required this.label,
    required this.edge,
    this.child,
  });

  final Color label;
  final Color edge;

  /// Lies on top of the record.
  final Widget? child;

  @override
  Widget build(BuildContext context) => CustomPaint(
    painter: _RecordPainter(
      label: label,
      edge: edge,
      tokens: context.followTokens,
    ),
    child: child,
  );
}

class _RecordPainter extends CustomPainter {
  const _RecordPainter({
    required this.label,
    required this.edge,
    required this.tokens,
  });

  final Color label;
  final Color edge;
  final FollowThemeTokens tokens;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final radius = size.shortestSide / 2;
    void disc(double radius, Color color) =>
        canvas.drawCircle(center, radius, Paint()..color = color);
    disc(radius, edge);
    disc(radius - 3, tokens.vinyl);
    final groove = Paint()
      ..style = PaintingStyle.stroke
      ..color = Colors.white.withValues(alpha: 0.07);
    for (var at = radius * 0.46; at < radius - 8; at += radius * 0.133) {
      canvas.drawCircle(center, at, groove);
    }
    final sheen = Colors.white.withValues(alpha: 0.09);
    final clear = Colors.white.withValues(alpha: 0);
    canvas.drawCircle(
      center,
      radius - 3,
      Paint()
        ..shader = SweepGradient(
          colors: [clear, sheen, clear, clear, sheen, clear, clear],
          stops: const [0.08, 0.12, 0.17, 0.5, 0.62, 0.67, 1],
          transform: const GradientRotation(-math.pi / 3),
        ).createShader(Rect.fromCircle(center: center, radius: radius)),
    );
    disc(radius * 0.36, label);
    disc(radius * 0.06, FollowThemeTokens.spinePaper);
  }

  @override
  bool shouldRepaint(_RecordPainter oldDelegate) =>
      label != oldDelegate.label ||
      edge != oldDelegate.edge ||
      tokens != oldDelegate.tokens;
}
