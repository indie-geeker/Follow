import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:follow/core/theme/follow_theme_tokens.dart';
import 'package:follow/shared/widgets/orbit/record_shelf.dart';

const _boxWidth = 196.0;
const _boxSide = 9.0;
const _boxOpening = 21.0;

/// Objects may touch neither the box nor the edge of the screen.
const _objectMargin = 10.0;
const _narrowestObject = 28.0;
const _widestGroup = 420.0;

/// An object that stands beside a box, at its size on the design.
typedef _ShelfObject = ({String name, double width, double height});

const _objects = <({_ShelfObject left, _ShelfObject right})>[
  (
    left: (name: 'speaker', width: 62, height: 104),
    right: (name: 'plant', width: 81, height: 89),
  ),
  (
    left: (name: 'headphones', width: 70, height: 102),
    right: (name: 'cassettes', width: 66, height: 96),
  ),
  (
    left: (name: 'radio', width: 72, height: 114),
    right: (name: 'cactus', width: 52, height: 101),
  ),
];

/// What stands on a shelf without records: an open, empty storage box that
/// says why, between two things from a listening corner.
class ListeningShelf extends StatelessWidget {
  const ListeningShelf({
    super.key,
    required this.look,
    required this.height,
    required this.text,
    this.actionLabel,
    this.onAction,
    this.emphasized = false,
  });

  /// Picks the box colour and the objects. Any number will do.
  final int look;

  /// As tall as the records would be. Grows with large text.
  final double height;
  final String text;
  final String? actionLabel;
  final VoidCallback? onAction;

  /// For the one action on the page that comes first.
  final bool emphasized;

  @override
  Widget build(BuildContext context) {
    const boxes = FollowThemeTokens.shelfBoxes;
    final objects = _objects[look % _objects.length];
    final growth = (MediaQuery.textScalerOf(context).scale(15) / 15).clamp(
      1.0,
      2.0,
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final boxWidth = math.min(
          _boxWidth * growth,
          width - recordShelfPadding * 2,
        );
        final group = math.min(width, math.max(_widestGroup, boxWidth));
        final room = (group - boxWidth) / 2 - _objectMargin * 2;
        Widget side(_ShelfObject object) => Expanded(
          child: room < _narrowestObject
              ? const SizedBox.shrink()
              : Center(
                  heightFactor: 1,
                  child: SvgPicture.asset(
                    'assets/illustrations/shelf_${object.name}.svg',
                    width: math.min(object.width, room),
                    height: object.height * math.min(1, room / object.width),
                    excludeFromSemantics: true,
                  ),
                ),
        );
        return Center(
          heightFactor: 1,
          child: SizedBox(
            width: group,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                side(objects.left),
                _StorageBox(
                  width: boxWidth,
                  minHeight: height,
                  color: boxes[look % boxes.length],
                  text: text,
                  actionLabel: actionLabel,
                  onAction: onAction,
                  emphasized: emphasized,
                ),
                side(objects.right),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _StorageBox extends StatelessWidget {
  const _StorageBox({
    required this.width,
    required this.minHeight,
    required this.color,
    required this.text,
    required this.actionLabel,
    required this.onAction,
    required this.emphasized,
  });

  final double width;
  final double minHeight;
  final Color color;
  final String text;
  final String? actionLabel;
  final VoidCallback? onAction;
  final bool emphasized;

  @override
  Widget build(BuildContext context) {
    // The box keeps its own colours in both themes, like a record sleeve.
    const paper = FollowThemeTokens.dark;
    final textTheme = Theme.of(context).textTheme;
    final label = actionLabel;
    return CustomPaint(
      painter: _StorageBoxPainter(color),
      child: Container(
        width: width,
        constraints: BoxConstraints(minHeight: minHeight),
        padding: const EdgeInsets.fromLTRB(
          _boxSide + 3,
          _boxOpening + 5,
          _boxSide + 3,
          4,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(
              text,
              textAlign: TextAlign.center,
              style: textTheme.bodyMedium?.copyWith(
                fontSize: 15,
                height: 19 / 15,
                color: FollowThemeTokens.spinePaper,
              ),
            ),
            if (label != null) ...[
              const SizedBox(height: 5),
              FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: emphasized
                      ? paper.brandPrimary
                      : paper.textPrimary,
                  foregroundColor: FollowThemeTokens.spineInk,
                  minimumSize: const Size(0, 42),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 18,
                    vertical: 6,
                  ),
                  shape: const StadiumBorder(),
                  // Still 48 tall to the finger.
                  tapTargetSize: MaterialTapTargetSize.padded,
                  textStyle: textTheme.titleMedium?.copyWith(
                    height: 1.3,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                onPressed: onAction,
                child: Text(label, textAlign: TextAlign.center),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// An open box seen from slightly above: the rim, the dark inside, the front.
class _StorageBoxPainter extends CustomPainter {
  const _StorageBoxPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final Size(width: w, height: h) = size;
    final light = Color.lerp(color, FollowThemeTokens.spinePaper, 0.14)!;
    final shade = Color.lerp(color, FollowThemeTokens.spineInk, 0.35)!;
    final paint = Paint();
    void shape(List<Offset> points, Color fill) =>
        canvas.drawPath(Path()..addPolygon(points, true), paint..color = fill);

    shape([
      const Offset(14, 0),
      Offset(w - 14, 0),
      Offset(w, _boxOpening),
      const Offset(0, _boxOpening),
    ], light);
    shape([
      const Offset(19, 4),
      Offset(w - 19, 4),
      Offset(w - _boxSide, _boxOpening),
      const Offset(_boxSide, _boxOpening),
    ], FollowThemeTokens.dark.vinyl);
    shape([
      const Offset(19, 4),
      Offset(w - 19, 4),
      Offset(w - 16, 9),
      const Offset(16, 9),
    ], shade);
    canvas
      ..drawRect(Rect.fromLTRB(0, _boxOpening, w, h), paint..color = color)
      ..drawRect(
        Rect.fromLTRB(0, _boxOpening, _boxSide, h),
        paint..color = shade,
      )
      ..drawRect(Rect.fromLTRB(w - _boxSide, _boxOpening, w, h), paint)
      ..drawRect(Rect.fromLTWH(0, _boxOpening, w, 3), paint..color = light);
  }

  @override
  bool shouldRepaint(_StorageBoxPainter oldDelegate) =>
      color != oldDelegate.color;
}
