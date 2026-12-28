import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:follow/core/l10n/l10n.dart';
import 'package:follow/core/theme/follow_theme_tokens.dart';
import 'package:follow/data/models/track.dart';
import 'package:follow/data/providers/audio_provider.dart';
import 'package:follow/shared/widgets/player/record_disc.dart';
import 'package:follow/shared/widgets/player/tonearm.dart';

/// Queue indices in the order they play.
List<int> playOrderOf({
  required int queueLength,
  required PlayMode mode,
  required List<int> shuffledIndices,
}) {
  final shuffled =
      mode == PlayMode.shuffle &&
      shuffledIndices.length == queueLength &&
      shuffledIndices.every((index) => index >= 0 && index < queueLength);
  return shuffled
      ? shuffledIndices
      : List.generate(queueLength, (index) => index);
}

/// Where everything on the record stage sits, drawn on a 390 x 500 board that
/// is scaled to the space and held against its right edge.
@immutable
class RecordStageGeometry {
  RecordStageGeometry(this.size)
    : scale = math.min(size.width / 390, size.height / 500).clamp(0.3, 1.5);

  final Size size;
  final double scale;

  Offset get center =>
      Offset(size.width - 18 * scale, size.height * (290 / 500));
  double get discRadius => 138 * scale;
  Rect get discRect => Rect.fromCircle(center: center, radius: discRadius);
  double get progressRadius => 160 * scale;
  double get trackRadius => 262 * scale;

  /// Vertical drag distance that moves the arc by one track.
  double get dragStep => math.max(84 * scale, 52);

  static const _anglePerTrack = 0.352;

  Offset trackCenter(double distance) {
    final angle = distance * _anglePerTrack;
    return center +
        Offset(-trackRadius * math.cos(angle), trackRadius * math.sin(angle));
  }

  double trackSize(double distance) {
    final away = distance.abs();
    return scale *
        math.max(16, 84 - math.min(away, 1) * 26 - math.max(0, away - 1) * 12);
  }

  static double trackOpacity(double distance) =>
      ((visibleTracks - distance.abs()) / 0.5).clamp(0.0, 1.0);

  static const visibleTracks = 2.7;
}

/// The radii of the faint rings around a record of radius 138 * [scale]. The
/// second one, where the covers travel, carries the [pivot] of the tonearm.
///
/// The record of the queue lies closer to the pivot. So as the queue opens,
/// that ring stays with the pivot and the others are spaced around it.
List<double> recordRingRadii({
  required Offset center,
  required double scale,
  Offset? pivot,
  double open = 0,
}) {
  final onStage = [for (final radius in _ringRadii) radius * scale];
  if (pivot == null || open == 0) return onStage;
  final reach = (pivot - center).distance;
  final track = _ringRadii[1];
  final inQueue = [
    // Halfway to the ring that the record has in the queue.
    (reach + queueRecordRing * scale) / 2,
    reach,
    for (final radius in _ringRadii.skip(2)) reach * radius / track,
  ];
  return [
    for (var i = 0; i < onStage.length; i++)
      i == 1
          // On the stage the pivot is just inside of the ring.
          ? reach + (track - Tonearm.pivotDistance) * scale * (1 - open)
          : lerpDouble(onStage[i], inQueue[i], open)!,
  ];
}

const _ringRadii = [200.0, 262.0, 330.0, 410.0];

/// The radius of the ring close around the record in the queue, for a record
/// of radius 138.
const queueRecordRing = 159.0;

/// Draws the rings of [radii] around a record.
void paintRecordRings(
  Canvas canvas, {
  required Offset center,
  required List<double> radii,
  required FollowThemeTokens tokens,
  double opacity = 1,
}) {
  final paint = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 1.5;
  for (final (i, radius) in radii.indexed) {
    final color = i == 1
        // The covers travel on this one.
        ? Color.lerp(tokens.outline, tokens.plankEdge, 0.42)!
        : tokens.outline;
    canvas.drawCircle(
      center,
      radius,
      paint..color = color.withValues(alpha: opacity),
    );
  }
}

/// How visible the rest of the player is while its record glides away to the
/// queue; [open] runs from 0, on the player, to 1, in the queue.
double playerOpacityAt(double open) => math.max(0, 1 - open * 1.4);

/// The way of the record from the stage to its place in the queue. The queue
/// draws the record itself meanwhile, above the player.
class RecordGlide {
  const RecordGlide({
    required this.progress,
    required this.center,
    required this.radius,
  });

  /// From 0, on the stage, to 1, in the queue.
  final ValueListenable<double> progress;

  /// Where the record ends up, measured on the stage.
  final Offset center;
  final double radius;

  Offset centerFrom(RecordStageGeometry geometry) =>
      Offset.lerp(geometry.center, center, progress.value)!;

  double scaleFrom(RecordStageGeometry geometry) =>
      1 + (radius / geometry.discRadius - 1) * progress.value;

  /// Takes what lies around the record along with it.
  Matrix4 transformFrom(RecordStageGeometry geometry) {
    final to = centerFrom(geometry);
    final scale = scaleFrom(geometry);
    return Matrix4.translationValues(to.dx, to.dy, 0)
      ..scaleByDouble(scale, scale, 1, 1)
      ..translateByDouble(-geometry.center.dx, -geometry.center.dy, 0, 1);
  }
}

/// The spinning record with the neighbouring covers on a curve beside it.
///
/// Dragging moves the covers along the curve. Letting go settles on the nearest
/// one and plays it; tapping a cover does the same.
class ArcTrackSwitcher extends StatefulWidget {
  const ArcTrackSwitcher({
    super.key,
    required this.tracks,
    required this.current,
    required this.isPlaying,
    required this.turns,
    required this.onSelect,
    required this.onPreview,
    required this.onTogglePlay,
    this.progressRing,
    this.glide,
  });

  /// Tracks in play order.
  final List<Track> tracks;

  /// Position of the playing track in [tracks].
  final int current;
  final bool isPlaying;

  /// Turns the record.
  final Animation<double> turns;
  final ValueChanged<int> onSelect;

  /// Reports the track nearest to the middle whenever it changes.
  final ValueChanged<int> onPreview;
  final VoidCallback onTogglePlay;
  final Widget? progressRing;
  final RecordGlide? glide;

  @override
  State<ArcTrackSwitcher> createState() => _ArcTrackSwitcherState();
}

class _ArcTrackSwitcherState extends State<ArcTrackSwitcher>
    with SingleTickerProviderStateMixin {
  static const _overshoot = 0.35;
  static const _flickVelocity = 320.0;

  /// The track position in the middle; fractional while the arc moves.
  late final AnimationController _position = AnimationController.unbounded(
    vsync: this,
    value: widget.current.toDouble(),
  )..addListener(_reportNearest);
  late int _nearest = widget.current;
  bool _dragging = false;
  double _dragOrigin = 0;

  /// The track the user picked, until the arc has settled on it.
  int? _picked;

  int get _last => math.max(0, widget.tracks.length - 1);

  @override
  void didUpdateWidget(ArcTrackSwitcher oldWidget) {
    super.didUpdateWidget(oldWidget);
    final sameTracks = listEquals(
      [for (final track in oldWidget.tracks) track.id],
      [for (final track in widget.tracks) track.id],
    );
    if (!sameTracks) {
      // Positions no longer mean the same songs, so a running move is void.
      _dragging = false;
      _picked = null;
      _position.stop();
      _position.value = widget.current.toDouble();
    } else if (oldWidget.current != widget.current && !_dragging) {
      // Something else chose a song, which overrules a pick still under way.
      _picked = null;
      _settleOn(widget.current);
    }
  }

  @override
  void dispose() {
    // Leaving mid-move, for the lyrics say, still plays what was picked.
    final picked = _picked;
    if (picked != null && picked != widget.current) {
      final onSelect = widget.onSelect;
      scheduleMicrotask(() => onSelect(picked));
    }
    _picked = null;
    _position.dispose();
    super.dispose();
  }

  void _reportNearest() {
    final nearest = _position.value.round().clamp(0, _last);
    if (nearest == _nearest) return;
    _nearest = nearest;
    if (_dragging) HapticFeedback.selectionClick();
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      // A new queue can move the arc while the page is building.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.onPreview(_nearest);
      });
    } else {
      widget.onPreview(nearest);
    }
  }

  /// Completes with false when another move took over.
  Future<bool> _settleOn(int target) async {
    final distance = (target - _position.value).abs();
    if (distance < 0.001) return true;
    if (MediaQuery.disableAnimationsOf(context)) {
      _position.value = target.toDouble();
      return true;
    }
    // A far jump, such as a pick from the queue, shows only its last steps.
    if (distance > 4) {
      _position.value = target + (target > _position.value ? -3.0 : 3.0);
    }
    try {
      await _position
          .animateTo(
            target.toDouble(),
            duration: Duration(
              milliseconds: 260 + (60 * math.min(4, distance)).round(),
            ),
            curve: Curves.easeOutCubic,
          )
          .orCancel;
      return true;
    } on TickerCanceled {
      return false;
    }
  }

  Future<void> _pick(int target) async {
    _picked = target;
    if (!await _settleOn(target) || !mounted || _picked != target) return;
    _picked = null;
    if (target != widget.current) widget.onSelect(target);
  }

  void _dragStart(DragStartDetails details) {
    _picked = null;
    _position.stop();
    _dragging = true;
    _dragOrigin = _position.value;
  }

  void _dragUpdate(DragUpdateDetails details, double step) {
    if (!_dragging) return;
    _position.value = (_position.value - details.delta.dy / step).clamp(
      -_overshoot,
      _last + _overshoot,
    );
  }

  void _dragEnd(double velocity) {
    if (!_dragging) return;
    _dragging = false;
    var target = _position.value.round();
    // A quick flick means the next track even when it was short.
    if (target == _dragOrigin.round() && velocity.abs() > _flickVelocity) {
      target += velocity < 0 ? 1 : -1;
    }
    _pick(target.clamp(0, _last));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final geometry = RecordStageGeometry(constraints.biggest);
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onVerticalDragStart: _dragStart,
          onVerticalDragUpdate: (details) =>
              _dragUpdate(details, geometry.dragStep),
          onVerticalDragEnd: (details) =>
              _dragEnd(details.velocity.pixelsPerSecond.dy),
          onVerticalDragCancel: () => _dragEnd(0),
          child: Semantics(
            container: true,
            explicitChildNodes: true,
            label: l10n.get('switchTrack'),
            child: AnimatedBuilder(
              animation: Listenable.merge([_position, widget.glide?.progress]),
              builder: (context, _) {
                final glide = widget.glide;
                final open = glide?.progress.value ?? 0;
                return Stack(
                  clipBehavior: Clip.none,
                  children: [
                    if (widget.progressRing != null)
                      Positioned.fill(
                        child: Opacity(
                          opacity: playerOpacityAt(open),
                          child: Transform(
                            transform:
                                glide?.transformFrom(geometry) ??
                                Matrix4.identity(),
                            child: widget.progressRing,
                          ),
                        ),
                      ),
                    Positioned.fromRect(
                      rect: geometry.discRect,
                      child: Opacity(
                        opacity: open > 0 ? 0 : 1,
                        child: RecordDisc(
                          track: widget.tracks[_nearest.clamp(0, _last)],
                          size: geometry.discRadius * 2,
                          turns: widget.turns,
                          isPlaying: widget.isPlaying,
                          onTogglePlay: widget.onTogglePlay,
                        ),
                      ),
                    ),
                    Positioned.fromRect(
                      rect: Tonearm.rectFor(
                        geometry.center,
                        geometry.discRadius,
                      ),
                      child: Opacity(
                        opacity: open > 0 ? 0 : 1,
                        child: Tonearm(onRecord: widget.isPlaying),
                      ),
                    ),
                    ..._buildTracks(context, geometry, playerOpacityAt(open)),
                  ],
                );
              },
            ),
          ),
        );
      },
    );
  }

  List<Widget> _buildTracks(
    BuildContext context,
    RecordStageGeometry geometry,
    double opacity,
  ) {
    final l10n = AppLocalizations.of(context);
    final tokens = context.followTokens;
    final position = _position.value;
    const reach = RecordStageGeometry.visibleTracks;
    final indices = [
      for (
        var index = math.max(0, (position - reach).ceil());
        index <= math.min(_last, (position + reach).floor());
        index++
      )
        index,
      // Nearest last, so it lies on top.
    ]..sort((a, b) => (b - position).abs().compareTo((a - position).abs()));

    return [
      for (final index in indices)
        () {
          final distance = index - position;
          final size = geometry.trackSize(distance);
          final frame = size + 14 * geometry.scale;
          final hit = math.max(frame, 44.0);
          final playing = index == widget.current;
          final title = widget.tracks[index].title;
          return Positioned.fromRect(
            key: ValueKey('arc-track-$index'),
            rect: Rect.fromCircle(
              center: geometry.trackCenter(distance),
              radius: hit / 2,
            ),
            child: Semantics(
              container: true,
              button: true,
              selected: playing,
              label: playing
                  ? l10n.format('nowPlayingNamed', {'title': title})
                  : l10n.format('playNamed', {'title': title}),
              excludeSemantics: true,
              onTap: () => _pick(index),
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => _pick(index),
                child: Center(
                  child: Opacity(
                    opacity:
                        opacity * RecordStageGeometry.trackOpacity(distance),
                    child: Container(
                      width: frame,
                      height: frame,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: tokens.background,
                        border: Border.all(
                          color: distance.abs() < 0.5
                              ? tokens.brandPrimary
                              : tokens.outline,
                          width: 2 * geometry.scale,
                        ),
                      ),
                      child: RoundCover(
                        track: widget.tracks[index],
                        size: size,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
        }(),
    ];
  }
}
