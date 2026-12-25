import 'package:flutter/material.dart';
import 'package:follow/core/theme/follow_theme_tokens.dart';
import 'package:follow/shared/widgets/orbit/record_shelf.dart';
import 'package:follow/shared/widgets/orbit/sleeve.dart';

/// A row of made-up records above the steps of joining a server, across the
/// whole width.
class InvitationRack extends StatelessWidget {
  const InvitationRack({super.key, required this.middle});

  /// Stands between the records, as a square of [middleSize].
  final Widget middle;

  static const _height = 126.0;
  static const middleSize = 118.0;
  static const _spineWidth = 39.0;
  static const _gap = 4.0;

  /// From the middle outwards.
  static const _leftHeights = [106.0, 124.0, 112.0, 114.0];
  static const _rightHeights = [118.0, 108.0, 122.0, 110.0];

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: Column(
      children: [
        SizedBox(
          height: _height,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final side = (constraints.maxWidth - middleSize) / 2;
              final count = (side / (_spineWidth + _gap)).ceil().clamp(0, 40);
              const colors = FollowThemeTokens.loginSpines;
              return ClipRect(
                child: OverflowBox(
                  maxWidth: double.infinity,
                  alignment: Alignment.bottomCenter,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.end,
                    spacing: _gap,
                    children: [
                      for (var i = count - 1; i >= 0; i--)
                        _Spine(
                          color: colors[i % 4],
                          height: _leftHeights[i % 4],
                        ),
                      SizedBox.square(dimension: middleSize, child: middle),
                      for (var i = 0; i < count; i++)
                        _Spine(
                          color: colors[4 + i % 4],
                          height: _rightHeights[i % 4],
                        ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
        const ShelfPlank(),
      ],
    ),
  );
}

class _Spine extends StatelessWidget {
  const _Spine({required this.color, required this.height});

  final Color color;
  final double height;

  @override
  Widget build(BuildContext context) {
    final band = ColoredBox(
      color: FollowThemeTokens.spineInk.withValues(alpha: 0.2),
    );
    return ClipRRect(
      borderRadius: const BorderRadius.vertical(top: Radius.circular(3)),
      child: ColoredBox(
        color: color,
        child: SizedBox(
          width: InvitationRack._spineWidth,
          height: height,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(height: 14, child: band),
              const Spacer(),
              SizedBox(height: 12, child: band),
            ],
          ),
        ),
      ),
    );
  }
}

/// Room between the records for one that is still to come.
class EmptySlot extends StatelessWidget {
  const EmptySlot({super.key});

  @override
  Widget build(BuildContext context) {
    final tokens = context.followTokens;
    return CustomPaint(
      painter: _EmptySlotPainter(
        edge: tokens.plankEdge,
        mark: tokens.textSecondary,
      ),
    );
  }
}

class _EmptySlotPainter extends CustomPainter {
  const _EmptySlotPainter({required this.edge, required this.mark});

  final Color edge;
  final Color mark;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;
    final right = size.width - 1;
    _drawDashed(
      canvas,
      Path()
        ..moveTo(1, size.height)
        ..lineTo(1, 4)
        ..arcToPoint(const Offset(4, 1), radius: const Radius.circular(3))
        ..lineTo(right - 3, 1)
        ..arcToPoint(Offset(right, 4), radius: const Radius.circular(3))
        ..lineTo(right, size.height),
      paint..color = edge,
    );
    final center = size.center(Offset.zero);
    paint.color = mark;
    _drawDashed(
      canvas,
      Path()..addOval(Rect.fromCircle(center: center, radius: 35)),
      paint,
    );
    paint
      ..strokeWidth = 2.5
      ..strokeCap = StrokeCap.round;
    canvas
      ..drawLine(
        center - const Offset(9, 0),
        center + const Offset(9, 0),
        paint,
      )
      ..drawLine(
        center - const Offset(0, 9),
        center + const Offset(0, 9),
        paint,
      );
  }

  void _drawDashed(Canvas canvas, Path path, Paint paint) {
    for (final metric in path.computeMetrics()) {
      for (var at = 0.0; at < metric.length; at += 11) {
        canvas.drawPath(metric.extractPath(at, at + 5), paint);
      }
    }
  }

  @override
  bool shouldRepaint(_EmptySlotPainter oldDelegate) =>
      edge != oldDelegate.edge || mark != oldDelegate.mark;
}

/// A record for the server called [name], which drops into its place.
class ServerSleeve extends StatelessWidget {
  const ServerSleeve({super.key, required this.name});

  final String name;

  @override
  Widget build(BuildContext context) {
    // Sleeves keep their own colours in both themes.
    const paper = FollowThemeTokens.dark;
    final trimmed = name.trim();
    final sleeve = Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: paper.textPrimary,
        borderRadius: sleeveRadius,
      ),
      foregroundDecoration: BoxDecoration(
        borderRadius: sleeveRadius,
        border: Border.all(color: context.followTokens.outline, width: 1.5),
      ),
      child: CustomPaint(
        painter: _GroovesPainter(paper.brandPrimary),
        child: Align(
          alignment: Alignment.bottomLeft,
          child: Padding(
            padding: const EdgeInsets.only(left: 12, bottom: 4),
            child: Text(
              trimmed.isEmpty ? '' : trimmed.characters.first.toUpperCase(),
              textScaler: TextScaler.noScaling,
              style: Theme.of(context).textTheme.displayLarge?.copyWith(
                fontSize: 64,
                height: 70 / 64,
                fontWeight: FontWeight.w600,
                color: FollowThemeTokens.spineInk,
              ),
            ),
          ),
        ),
      ),
    );
    if (MediaQuery.disableAnimationsOf(context)) return sleeve;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 500),
      curve: Curves.easeOutCubic,
      builder: (context, value, child) => Opacity(
        opacity: value,
        child: Transform.translate(
          offset: Offset(0, -22 * (1 - value)),
          child: child,
        ),
      ),
      child: sleeve,
    );
  }
}

class _GroovesPainter extends CustomPainter {
  const _GroovesPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 9;
    for (final radius in const [34.0, 56.0, 78.0]) {
      canvas.drawCircle(size.topRight(Offset.zero), radius, paint);
    }
  }

  @override
  bool shouldRepaint(_GroovesPainter oldDelegate) => color != oldDelegate.color;
}
