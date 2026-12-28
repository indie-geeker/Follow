import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';
import 'package:follow/core/theme/follow_theme_tokens.dart';

/// The angles of the arm with its needle on the record, and swung off it.
/// Clockwise in radians, from where the needle is on the record of the player.
typedef TonearmTurns = ({double playing, double resting});

/// The arm of the record player: its needle lies on the record while
/// [onRecord], and swings off it otherwise. It is rigid and its pivot never
/// moves; for the queue it only turns to where the record is there.
class Tonearm extends StatelessWidget {
  const Tonearm({
    super.key,
    required this.onRecord,
    this.inQueue = _onStage,
    this.open = 0,
  });

  final bool onRecord;
  final TonearmTurns inQueue;

  /// How far the queue is open, from 0 to 1.
  final double open;

  static const TonearmTurns _onStage = (
    playing: 0,
    resting: 25 * math.pi / 180,
  );

  /// Its place beside a record of radius 138 with its middle at the origin.
  static const _place = Rect.fromLTRB(-92, -276, 4, -56);
  static const _pivot = Offset(-20, -254);

  /// The tip of the needle, measured from the pivot.
  @visibleForTesting
  static const needle = Offset(-57, 186.4);

  /// How far the pivot is from the middle of a record of radius 138.
  static final pivotDistance = _pivot.distance;

  static Offset pivotFor(Offset recordCenter, double recordRadius) =>
      recordCenter + _pivot * (recordRadius / 138);

  static Rect rectFor(Offset recordCenter, double recordRadius) {
    final scale = recordRadius / 138;
    return (recordCenter + _place.topLeft * scale) & (_place.size * scale);
  }

  /// The angles in the queue, whose record is at [record], of a player with
  /// its record at [stage]. The needle comes down on the upper part of the
  /// record, which the sheet leaves free, and swings off over its top.
  static TonearmTurns turnsInQueue({
    required Rect stage,
    required Rect record,
  }) {
    final scale = stage.width / 276;
    final radius = record.width / 2 / scale;
    final center = (record.center - stage.center) / scale - _pivot;
    final away = center.distance;
    final reach = needle.distance;

    // The turn that puts the needle this far from the middle of the record.
    double turnTo(double distance) {
      final cosine =
          (away * away + reach * reach - distance * distance) /
          (2 * away * reach);
      return center.direction +
          math.acos(cosine.clamp(-1.0, 1.0)) -
          needle.direction;
    }

    return (playing: turnTo(radius * 0.66), resting: turnTo(radius * 1.4));
  }

  /// The angle on the way from off the record, 0, to on it, 1.
  @visibleForTesting
  double turnAt(double down) {
    double among(TonearmTurns turns) =>
        lerpDouble(turns.resting, turns.playing, down)!;
    return lerpDouble(among(_onStage), among(inQueue), open)!;
  }

  @override
  Widget build(BuildContext context) {
    final pivot = _pivot - _place.topLeft;
    return IgnorePointer(
      child: TweenAnimationBuilder<double>(
        tween: Tween(end: onRecord ? 1 : 0),
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 450),
        curve: Curves.easeInOut,
        builder: (context, down, child) => Transform.rotate(
          angle: turnAt(down),
          alignment: Alignment(
            pivot.dx / _place.width * 2 - 1,
            pivot.dy / _place.height * 2 - 1,
          ),
          child: child,
        ),
        // The record beside it turns on every frame.
        child: RepaintBoundary(
          child: CustomPaint(
            size: Size.infinite,
            painter: _TonearmPainter(context.followTokens),
          ),
        ),
      ),
    );
  }
}

class _TonearmPainter extends CustomPainter {
  const _TonearmPainter(this.tokens);

  final FollowThemeTokens tokens;

  @override
  void paint(Canvas canvas, Size size) {
    final pivot = Tonearm._pivot - Tonearm._place.topLeft;
    // A light arm with a darker edge shows on the page and on any cover.
    final dark = tokens.background.computeLuminance() < 0.5;
    final edge = dark ? tokens.plankEdge : tokens.textSecondary;
    final metal = dark ? tokens.textPrimary : tokens.surfaceElevated;
    final joint = Color.lerp(tokens.outline, tokens.plankEdge, 0.42)!;
    Paint line(Color color, double width) => Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = width
      ..color = color;

    canvas
      ..scale(size.width / Tonearm._place.width)
      ..translate(pivot.dx, pivot.dy);
    final arm = Path()
      ..cubicTo(2, 52, -14, 66, -28, 98)
      ..cubicTo(-42, 130, -42, 134, -46, 150);
    canvas
      ..drawPath(arm, line(edge, 9))
      ..drawPath(arm, line(metal, 4.5));

    canvas
      ..save()
      ..translate(-46, 148)
      ..rotate(0.28);
    final head = RRect.fromRectAndRadius(
      const Rect.fromLTWH(-8, -2, 16, 34),
      const Radius.circular(4),
    );
    canvas
      ..drawLine(
        const Offset(0, 33),
        const Offset(0, 40),
        line(tokens.brandPrimary, 4),
      )
      ..drawRRect(head, Paint()..color = metal)
      ..drawRRect(head, line(edge, 2.5))
      ..drawLine(const Offset(0, 8), const Offset(0, 18), line(edge, 2.5))
      ..restore();

    canvas
      ..drawCircle(Offset.zero, 20, Paint()..color = tokens.surface)
      ..drawCircle(Offset.zero, 20, line(joint, 2))
      ..drawCircle(Offset.zero, 10, Paint()..color = metal)
      ..drawCircle(Offset.zero, 10, line(edge, 3));
  }

  @override
  bool shouldRepaint(_TonearmPainter oldDelegate) =>
      tokens != oldDelegate.tokens;
}
