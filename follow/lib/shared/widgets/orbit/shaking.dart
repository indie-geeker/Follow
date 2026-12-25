import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Shakes [child] briefly each time [count] changes.
class Shaking extends StatefulWidget {
  const Shaking({super.key, required this.count, required this.child});

  final int count;
  final Widget child;

  @override
  State<Shaking> createState() => _ShakingState();
}

class _ShakingState extends State<Shaking> with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 400),
  );

  @override
  void didUpdateWidget(Shaking oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.count != oldWidget.count &&
        !MediaQuery.disableAnimationsOf(context)) {
      _controller.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _controller,
    builder: (context, child) => Transform.translate(
      offset: Offset(-7 * math.sin(_controller.value * math.pi * 4), 0),
      child: child,
    ),
    child: widget.child,
  );
}
