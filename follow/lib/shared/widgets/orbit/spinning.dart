import 'dart:math' as math;

import 'package:flutter/material.dart';

/// How long the large record takes for one turn.
const recordTurn = Duration(seconds: 16);

/// Gives [builder] the turns of a record that runs while [spinning].
class SpinBuilder extends StatefulWidget {
  const SpinBuilder({
    super.key,
    required this.spinning,
    required this.turn,
    required this.builder,
  });

  final bool spinning;

  /// How long one turn takes.
  final Duration turn;
  final Widget Function(BuildContext context, Animation<double> turns) builder;

  @override
  State<SpinBuilder> createState() => _SpinBuilderState();
}

class _SpinBuilderState extends State<SpinBuilder>
    with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(
    vsync: this,
    duration: widget.turn,
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _update();
  }

  @override
  void didUpdateWidget(SpinBuilder oldWidget) {
    super.didUpdateWidget(oldWidget);
    _update();
  }

  void _update() {
    final spins = widget.spinning && !MediaQuery.disableAnimationsOf(context);
    if (spins && !_controller.isAnimating) {
      _controller.repeat();
    } else if (!spins && _controller.isAnimating) {
      _controller.stop();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _controller);
}

/// Turns [child] like a record while [spinning], and stops where it is.
class Spinning extends StatelessWidget {
  const Spinning({
    super.key,
    required this.spinning,
    required this.turn,
    required this.child,
  });

  final bool spinning;

  /// How long one turn takes.
  final Duration turn;
  final Widget child;

  @override
  Widget build(BuildContext context) => SpinBuilder(
    spinning: spinning,
    turn: turn,
    builder: (_, turns) => RepaintBoundary(
      child: RotationTransition(turns: turns, child: child),
    ),
  );
}

/// A small turning record, shown while waiting for the server.
class RecordSpinner extends StatelessWidget {
  const RecordSpinner({
    super.key,
    required this.disc,
    required this.lines,
    this.size = 24,
  });

  final Color disc;
  final Color lines;
  final double size;

  @override
  Widget build(BuildContext context) => Spinning(
    spinning: true,
    turn: const Duration(milliseconds: 1100),
    child: CustomPaint(
      size: Size.square(size),
      painter: _RecordPainter(disc: disc, lines: lines),
    ),
  );
}

class _RecordPainter extends CustomPainter {
  const _RecordPainter({required this.disc, required this.lines});

  final Color disc;
  final Color lines;

  @override
  void paint(Canvas canvas, Size size) {
    // Drawn on a 24-unit grid.
    canvas.scale(size.width / 24);
    const center = Offset(12, 12);
    canvas.drawCircle(center, 11, Paint()..color = disc);
    final groove = Rect.fromCircle(center: center, radius: 7.5);
    final line = Paint()
      ..color = lines
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.8
      ..strokeCap = StrokeCap.round;
    canvas
      ..drawArc(groove, -math.pi / 2, math.pi / 2, false, line)
      ..drawArc(groove, math.pi / 2, math.pi / 2, false, line)
      ..drawCircle(center, 3, Paint()..color = lines);
  }

  @override
  bool shouldRepaint(_RecordPainter oldDelegate) =>
      disc != oldDelegate.disc || lines != oldDelegate.lines;
}
