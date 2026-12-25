import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:follow/core/l10n/l10n.dart';
import 'package:follow/core/theme/follow_theme_tokens.dart';

enum OrbitDockIcon { home, library, downloads, settings }

@immutable
class OrbitDockItem {
  const OrbitDockItem({required this.icon, required this.label});

  final OrbitDockIcon icon;
  final String label;
}

/// How far the dock's edge sinks from the middle to either side.
const _dockSagitta = 35.0;
const _dockContentHeight = 78.0;
const _dockMinimumHeight = 92.0;
const _itemHeight = 56.0;
const _itemTopGap = 14.0;

/// Distance from the top of the dock to its curved edge at [x].
///
/// The circle grows with the width, so the curve stays shallow everywhere.
double orbitDockEdge(double x, double width) {
  if (width <= 0) return 0;
  final half = width / 2;
  final radius =
      (half * half + _dockSagitta * _dockSagitta) / (2 * _dockSagitta);
  final dx = (x - half).clamp(-half, half);
  return radius - math.sqrt(radius * radius - dx * dx);
}

/// The bottom navigation bar: a shallow curve with the outer items set lower.
class OrbitDock extends StatelessWidget {
  const OrbitDock({
    super.key,
    required this.items,
    required this.selectedIndex,
    required this.onSelected,
  });

  final List<OrbitDockItem> items;
  final int selectedIndex;
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context) {
    final tokens = context.followTokens;
    final bottomInset = MediaQuery.viewPaddingOf(context).bottom;
    final height = math.max(
      _dockContentHeight + bottomInset,
      _dockMinimumHeight,
    );

    return Semantics(
      container: true,
      explicitChildNodes: true,
      label: AppLocalizations.of(context).get('mainNavigation'),
      child: SizedBox(
        height: height,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final width = constraints.maxWidth;
            // Four items sit slightly inside equal columns, as on the design.
            final step = width * 0.2445;
            final first = width / 2 - step * (items.length - 1) / 2;
            final itemWidth = math.min(step, 120.0);
            return ClipPath(
              // Also keeps taps in the two empty corners off the dock.
              clipper: const _DockClipper(),
              child: Material(
                color: tokens.surface,
                child: CustomPaint(
                  foregroundPainter: _DockEdgePainter(tokens.outline),
                  child: Stack(
                    children: [
                      for (final (index, item) in items.indexed)
                        Positioned(
                          left: first + step * index - itemWidth / 2,
                          top:
                              orbitDockEdge(first + step * index, width) +
                              _itemTopGap,
                          width: itemWidth,
                          height: _itemHeight,
                          child: _DockButton(
                            item: item,
                            selected: index == selectedIndex,
                            onTap: () => onSelected(index),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _DockButton extends StatelessWidget {
  const _DockButton({
    required this.item,
    required this.selected,
    required this.onTap,
  });

  final OrbitDockItem item;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = context.followTokens;
    final color = selected ? tokens.brandPrimary : tokens.textSecondary;
    return Semantics(
      button: true,
      selected: selected,
      child: InkResponse(
        onTap: onTap,
        radius: 40,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            CustomPaint(
              size: const Size.square(23),
              painter: _DockIconPainter(item.icon, color),
            ),
            const SizedBox(height: 3),
            Text(
              item.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textScaler: MediaQuery.textScalerOf(
                context,
              ).clamp(maxScaleFactor: 1.25),
              style: Theme.of(context).textTheme.labelLarge?.copyWith(
                color: color,
                fontWeight: FontWeight.w500,
                height: 1.3,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

Path _dockEdgePath(Size size) {
  final radius =
      (size.width * size.width / 4 + _dockSagitta * _dockSagitta) /
      (2 * _dockSagitta);
  return Path()
    ..moveTo(0, _dockSagitta)
    ..arcToPoint(
      Offset(size.width, _dockSagitta),
      radius: Radius.circular(radius),
    );
}

class _DockClipper extends CustomClipper<Path> {
  const _DockClipper();

  @override
  Path getClip(Size size) => _dockEdgePath(size)
    ..lineTo(size.width, size.height)
    ..lineTo(0, size.height)
    ..close();

  @override
  bool shouldReclip(_DockClipper oldClipper) => false;
}

class _DockEdgePainter extends CustomPainter {
  const _DockEdgePainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) => canvas.drawPath(
    _dockEdgePath(size),
    Paint()
      ..style = PaintingStyle.stroke
      // Half of the stroke falls outside the clip.
      ..strokeWidth = 3
      ..color = color,
  );

  @override
  bool shouldRepaint(_DockEdgePainter oldDelegate) =>
      color != oldDelegate.color;
}

/// The four line icons of the design, drawn on a 24-unit grid.
class _DockIconPainter extends CustomPainter {
  const _DockIconPainter(this.icon, this.color);

  final OrbitDockIcon icon;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 24);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.8
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..color = color;
    final path = Path();
    void line(double x1, double y1, double x2, double y2) => path
      ..moveTo(x1, y1)
      ..lineTo(x2, y2);

    switch (icon) {
      case OrbitDockIcon.home:
        path.addPolygon(const [
          Offset(4, 11),
          Offset(12, 4),
          Offset(20, 11),
          Offset(20, 20),
          Offset(15, 20),
          Offset(15, 14),
          Offset(9, 14),
          Offset(9, 20),
          Offset(4, 20),
        ], true);
      case OrbitDockIcon.library:
        line(5, 4, 5, 20);
        line(9.5, 4, 9.5, 20);
        line(14, 4.6, 19, 19.6);
      case OrbitDockIcon.downloads:
        line(12, 4, 12, 15);
        path.addPolygon(const [
          Offset(7.5, 11),
          Offset(12, 15.5),
          Offset(16.5, 11),
        ], false);
        line(5, 20, 19, 20);
      case OrbitDockIcon.settings:
        line(4, 8, 13, 8);
        line(17, 8, 20, 8);
        line(4, 16, 7, 16);
        line(11, 16, 20, 16);
        path
          ..addOval(Rect.fromCircle(center: const Offset(15, 8), radius: 2))
          ..addOval(Rect.fromCircle(center: const Offset(9, 16), radius: 2));
    }
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(_DockIconPainter oldDelegate) =>
      icon != oldDelegate.icon || color != oldDelegate.color;
}
