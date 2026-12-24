import 'dart:async';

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
    this.gap = 48,
    this.pixelsPerSecond = 32,
    this.pause = const Duration(seconds: 2),
  });

  final String text;
  final TextStyle? style;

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
    required this.child,
  });

  final double distance;
  final Duration pause;
  final Duration travel;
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
  Widget build(BuildContext context) => RepaintBoundary(
    child: ClipRect(
      child: AnimatedBuilder(
        animation: _offset,
        builder: (context, child) =>
            Transform.translate(offset: Offset(_offset.value, 0), child: child),
        child: OverflowBox(
          alignment: Alignment.centerLeft,
          maxWidth: double.infinity,
          fit: OverflowBoxFit.deferToChild,
          child: widget.child,
        ),
      ),
    ),
  );
}
