import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Turns [child] like a record while [spinning], and stops where it is.
class Spinning extends StatefulWidget {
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
  State<Spinning> createState() => _SpinningState();
}

class _SpinningState extends State<Spinning>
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
  void didUpdateWidget(Spinning oldWidget) {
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
  Widget build(BuildContext context) => RepaintBoundary(
    child: RotationTransition(turns: _controller, child: widget.child),
  );
}

/// A small turning record, shown while waiting for the server.
class RecordSpinner extends StatelessWidget {
  const RecordSpinner({super.key, required this.disc, required this.lines});

  final Color disc;
  final Color lines;

  @override
  Widget build(BuildContext context) => Spinning(
    spinning: true,
    turn: const Duration(milliseconds: 1100),
    child: CustomPaint(
      size: const Size.square(24),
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
    final center = size.center(Offset.zero);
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
