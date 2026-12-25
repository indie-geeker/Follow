import 'package:flutter/material.dart';
import 'package:follow/core/theme/follow_theme_tokens.dart';

/// An [Image.frameBuilder] that shows [placeholder] until the cover is there
/// and then fades the cover in over it.
///
/// A cover that is already in memory shows at once, so scrolling back over
/// known records does not make them blink.
ImageFrameBuilder fadeInCover({required Widget placeholder}) =>
    (context, child, frame, wasSynchronouslyLoaded) {
      if (wasSynchronouslyLoaded) return child;
      if (frame == null) return placeholder;
      if (MediaQuery.disableAnimationsOf(context)) return child;
      return _CoverFadeIn(placeholder: placeholder, child: child);
    };

class _CoverFadeIn extends StatefulWidget {
  const _CoverFadeIn({required this.placeholder, required this.child});

  final Widget placeholder;
  final Widget child;

  @override
  State<_CoverFadeIn> createState() => _CoverFadeInState();
}

class _CoverFadeInState extends State<_CoverFadeIn>
    with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(vsync: this)
    ..addStatusListener((status) {
      // The placeholder is covered now and the fade has nothing left to do.
      if (status == AnimationStatus.completed) setState(() {});
    });
  late final _opacity = CurvedAnimation(
    parent: _controller,
    curve: Curves.easeOut,
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_controller.isDismissed) {
      _controller
        ..duration = context.followTokens.motionStandard
        ..forward();
    }
  }

  @override
  void dispose() {
    _opacity.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_controller.isCompleted) return widget.child;
    return Stack(
      fit: StackFit.passthrough,
      children: [
        Positioned.fill(child: widget.placeholder),
        FadeTransition(opacity: _opacity, child: widget.child),
      ],
    );
  }
}
