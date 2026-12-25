import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show OverflowBoxFit;

/// Single-line text that scrolls in a loop when it does not fit.
///
/// Text that fits stays still, and so does everything when the system asks for
/// reduced motion, where the overflow is ellipsized instead.
class MarqueeText extends StatelessWidget {
  const MarqueeText(
    this.text, {
    super.key,
    this.style,
    this.background,
    this.gap = 48,
    this.pixelsPerSecond = 32,
    this.pause = const Duration(seconds: 2),
  });

  final String text;
  final TextStyle? style;

  /// The colour behind the text. With it, moving text fades out at both ends
  /// instead of being cut off within a letter.
  final Color? background;

  /// Space between the end of the text and its next repetition.
  final double gap;
  final double pixelsPerSecond;

  /// Rest at the start of every loop, so the beginning can be read.
  final Duration pause;

  @override
  Widget build(BuildContext context) {
    final label = Text(
      text,
      style: style,
      maxLines: 1,
      softWrap: false,
      overflow: TextOverflow.ellipsis,
    );
    if (MediaQuery.disableAnimationsOf(context)) return label;

    return LayoutBuilder(
      builder: (context, constraints) {
        final painter = TextPainter(
          text: TextSpan(
            text: text,
            style: DefaultTextStyle.of(context).style.merge(style),
          ),
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
          locale: Localizations.maybeLocaleOf(context),
          maxLines: 1,
        )..layout();
        final textWidth = painter.width;
        painter.dispose();
        if (textWidth <= constraints.maxWidth) return label;

        final distance = textWidth + gap;
        final travel = Duration(
          milliseconds: (distance / pixelsPerSecond * 1000).ceil(),
        );
        return Semantics(
          label: text,
          excludeSemantics: true,
          child: SizedBox(
            width: constraints.maxWidth,
            child: _MarqueeLoop(
              // A new text or size starts over from the beginning.
              key: ValueKey((text, distance, pause, travel)),
              distance: distance,
              pause: pause,
              travel: travel,
              background: background,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                textDirection: TextDirection.ltr,
                children: [
                  label,
                  SizedBox(width: gap),
                  label,
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _MarqueeLoop extends StatefulWidget {
  const _MarqueeLoop({
    super.key,
    required this.distance,
    required this.pause,
    required this.travel,
    required this.background,
    required this.child,
  });

  final double distance;
  final Duration pause;
  final Duration travel;
  final Color? background;
  final Widget child;

  @override
  State<_MarqueeLoop> createState() => _MarqueeLoopState();
}

class _MarqueeLoopState extends State<_MarqueeLoop>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _offset;

  @override
  void initState() {
    super.initState();
    final total = widget.pause + widget.travel;
    _controller = AnimationController(vsync: this, duration: total);
    _offset = _controller.drive(
      Tween<double>(begin: 0, end: -widget.distance).chain(
        CurveTween(
          curve: Interval(
            widget.pause.inMicroseconds / total.inMicroseconds,
            1,
          ),
        ),
      ),
    );
    unawaited(_controller.repeat());
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final background = widget.background;
    return RepaintBoundary(
      child: ClipRect(
        child: CustomPaint(
          foregroundPainter: background == null
              ? null
              : _EndFadePainter(background, _offset, widget.distance),
          child: AnimatedBuilder(
            animation: _offset,
            builder: (context, child) => Transform.translate(
              offset: Offset(_offset.value, 0),
              child: child,
            ),
            child: OverflowBox(
              alignment: Alignment.centerLeft,
              maxWidth: double.infinity,
              fit: OverflowBoxFit.deferToChild,
              child: widget.child,
            ),
          ),
        ),
      ),
    );
  }
}

class _EndFadePainter extends CustomPainter {
  _EndFadePainter(this.background, this.offset, this.distance)
    : super(repaint: offset);

  static const _extent = 24.0;

  final Color background;
  final Animation<double> offset;
  final double distance;

  @override
  void paint(Canvas canvas, Size size) {
    // At rest, and as a loop closes, the first letter stands at the left edge
    // and stays fully readable.
    final moved = math.min(-offset.value, distance + offset.value);
    final clear = background.withValues(alpha: 0);
    final share = math.min(_extent / size.width, 0.5);
    final rect = Offset.zero & size;
    // One gradient for both ends, as each one costs time on every frame.
    canvas.drawRect(
      rect,
      Paint()
        ..shader = LinearGradient(
          colors: [
            background.withValues(alpha: (moved / _extent).clamp(0.0, 1.0)),
            clear,
            clear,
            background,
          ],
          stops: [0, share, 1 - share, 1],
        ).createShader(rect),
    );
  }

  @override
  bool shouldRepaint(_EndFadePainter oldDelegate) =>
      background != oldDelegate.background ||
      offset != oldDelegate.offset ||
      distance != oldDelegate.distance;
}
