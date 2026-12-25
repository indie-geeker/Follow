import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:follow/core/l10n/l10n.dart';
import 'package:follow/core/theme/follow_theme_tokens.dart';
import 'package:follow/data/models/track.dart';
import 'package:follow/data/providers/audio_provider.dart';
import 'package:follow/shared/widgets/track_cover_image.dart';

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
  double get coverRadius => 124 * scale;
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
    required this.onSelect,
    required this.onPreview,
    required this.onTogglePlay,
    this.progressRing,
  });

  /// Tracks in play order.
  final List<Track> tracks;

  /// Position of the playing track in [tracks].
  final int current;
  final bool isPlaying;
  final ValueChanged<int> onSelect;

  /// Reports the track nearest to the middle whenever it changes.
  final ValueChanged<int> onPreview;
  final VoidCallback onTogglePlay;
  final Widget? progressRing;

  @override
  State<ArcTrackSwitcher> createState() => _ArcTrackSwitcherState();
}

class _ArcTrackSwitcherState extends State<ArcTrackSwitcher>
    with TickerProviderStateMixin {
  static const _overshoot = 0.35;
  static const _flickVelocity = 320.0;

  /// The track position in the middle; fractional while the arc moves.
  late final AnimationController _position = AnimationController.unbounded(
    vsync: this,
    value: widget.current.toDouble(),
  )..addListener(_reportNearest);
  late final AnimationController _spin = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 16),
  );
  late int _nearest = widget.current;
  bool _dragging = false;
  double _dragOrigin = 0;

  /// The track the user picked, until the arc has settled on it.
  int? _picked;

  int get _last => math.max(0, widget.tracks.length - 1);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _updateSpin();
  }

  @override
  void didUpdateWidget(ArcTrackSwitcher oldWidget) {
    super.didUpdateWidget(oldWidget);
    _updateSpin();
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
    _spin.dispose();
    super.dispose();
  }

  void _updateSpin() {
    final spins = widget.isPlaying && !MediaQuery.disableAnimationsOf(context);
    if (spins && !_spin.isAnimating) {
      _spin.repeat();
    } else if (!spins && _spin.isAnimating) {
      _spin.stop();
    }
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
              animation: _position,
              builder: (context, _) => Stack(
                clipBehavior: Clip.none,
                children: [
                  if (widget.progressRing != null)
                    Positioned.fill(child: widget.progressRing!),
                  _buildRecord(context, geometry),
                  ..._buildTracks(context, geometry),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildRecord(BuildContext context, RecordStageGeometry geometry) {
    final tokens = context.followTokens;
    final l10n = AppLocalizations.of(context);
    final track = widget.tracks[_nearest.clamp(0, _last)];
    return Positioned.fromRect(
      rect: Rect.fromCircle(
        center: geometry.center,
        radius: geometry.discRadius,
      ),
      child: Semantics(
        container: true,
        button: true,
        label: l10n.get(widget.isPlaying ? 'pause' : 'play'),
        excludeSemantics: true,
        onTap: widget.onTogglePlay,
        // Round to the touch too: the progress curve passes its corners.
        child: ClipOval(
          child: GestureDetector(
            onTap: widget.onTogglePlay,
            child: DecoratedBox(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: tokens.vinyl,
              ),
              child: Center(
                child: RepaintBoundary(
                  child: RotationTransition(
                    turns: _spin,
                    child: _RoundCover(
                      track: track,
                      size: geometry.coverRadius * 2,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _buildTracks(
    BuildContext context,
    RecordStageGeometry geometry,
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
                    opacity: RecordStageGeometry.trackOpacity(distance),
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
                      child: _RoundCover(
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

class _RoundCover extends StatelessWidget {
  const _RoundCover({required this.track, required this.size});

  final Track track;
  final double size;

  @override
  Widget build(BuildContext context) => TrackCoverImage(
    track: track,
    size: size,
    borderRadius: BorderRadius.circular(size / 2),
    // One decoded size per cover, whatever its place on the arc.
    memCacheWidth: size > 130 ? 744 : 252,
  );
}
