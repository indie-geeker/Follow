import 'package:flutter/material.dart';
import 'package:follow/core/theme/follow_theme_tokens.dart';

const _line = 1.5;

/// How far from the left every tab stands, so they line up down a page.
const _tabInset = 12.0;

/// The colour for signing out, deleting, and things that went wrong.
Color alertColor(BuildContext context) {
  final tokens = context.followTokens;
  return Theme.of(context).brightness == Brightness.dark
      ? tokens.brandPrimary
      : tokens.error;
}

/// A card with a labelled tab on top, like the dividers in a record crate.
class Folder extends StatelessWidget {
  const Folder({
    super.key,
    required this.tab,
    required this.child,
    this.tabPadding = const EdgeInsets.fromLTRB(16, 7, 16, 6),
    this.lineColor,
  });

  final Widget tab;
  final Widget child;

  final EdgeInsets tabPadding;
  final Color? lineColor;

  @override
  Widget build(BuildContext context) {
    final tokens = context.followTokens;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      // Paints the tab last, so it covers the line below it.
      verticalDirection: VerticalDirection.up,
      children: [
        SizedBox(width: double.infinity, child: child),
        Padding(
          padding: const EdgeInsets.only(left: _tabInset),
          child: Transform.translate(
            offset: const Offset(0, _line),
            child: CustomPaint(
              painter: _TabPainter(
                fill: tokens.surface,
                line: lineColor ?? tokens.plankEdge,
              ),
              child: Padding(padding: tabPadding, child: tab),
            ),
          ),
        ),
      ],
    );
  }
}

/// The card below the tab: open at the sides, with a line along the top.
class FolderCard extends StatelessWidget {
  const FolderCard({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final tokens = context.followTokens;
    return Material(
      color: tokens.surface,
      clipBehavior: Clip.antiAlias,
      borderRadius: const BorderRadius.vertical(
        top: Radius.circular(4),
        bottom: Radius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ColoredBox(
            color: tokens.plankEdge,
            child: const SizedBox(height: _line),
          ),
          const SizedBox(height: 4),
          ...children,
          const SizedBox(height: 4),
        ],
      ),
    );
  }
}

class _TabPainter extends CustomPainter {
  const _TabPainter({required this.fill, required this.line});

  final Color fill;
  final Color line;

  @override
  void paint(Canvas canvas, Size size) {
    const radius = Radius.circular(10);
    canvas.drawRRect(
      RRect.fromRectAndCorners(
        Offset.zero & size,
        topLeft: radius,
        topRight: radius,
      ),
      Paint()..color = fill,
    );
    const inset = _line / 2;
    final right = size.width - inset;
    canvas.drawPath(
      Path()
        ..moveTo(inset, size.height)
        ..lineTo(inset, 10)
        ..arcToPoint(const Offset(10, inset), radius: radius)
        ..lineTo(size.width - 10, inset)
        ..arcToPoint(Offset(right, 10), radius: radius)
        ..lineTo(right, size.height),
      Paint()
        ..color = line
        ..style = PaintingStyle.stroke
        ..strokeWidth = _line,
    );
  }

  @override
  bool shouldRepaint(_TabPainter oldDelegate) =>
      fill != oldDelegate.fill || line != oldDelegate.line;
}
