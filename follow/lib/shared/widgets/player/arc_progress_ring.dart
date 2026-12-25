import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:follow/core/l10n/l10n.dart';
import 'package:follow/core/theme/follow_theme_tokens.dart';
import 'package:follow/core/utils/duration_utils.dart';
import 'package:follow/core/utils/snackbar_helper.dart';
import 'package:follow/data/providers/audio_provider.dart';
import 'package:follow/shared/widgets/player/arc_track_switcher.dart';

const _halfSweep = 1.45;
const _touchBand = 24.0;

/// The length to show for a track: what the player reports, or what the
/// library says until the player knows better.
Duration effectiveTrackDuration(Duration? reported, int trackSeconds) =>
    reported != null && reported.inSeconds > 1
    ? reported
    : Duration(seconds: math.max(trackSeconds, 1));

/// The point on the progress curve at [fraction] of the song.
Offset progressPoint(RecordStageGeometry geometry, double fraction) {
  final angle = -_halfSweep + 2 * _halfSweep * fraction;
  return geometry.center +
      Offset(
        -geometry.progressRadius * math.cos(angle),
        geometry.progressRadius * math.sin(angle),
      );
}

/// The part of the song that lies nearest to [point].
double progressFractionAt(RecordStageGeometry geometry, Offset point) {
  final offset = point - geometry.center;
  final angle = math.atan2(offset.dy, -offset.dx);
  return ((angle + _halfSweep) / (2 * _halfSweep)).clamp(0.0, 1.0);
}

/// Playback progress on a curve around the record. Touching or dragging the
/// curve seeks when the finger lifts.
class ArcProgressRing extends ConsumerStatefulWidget {
  const ArcProgressRing({
    super.key,
    required this.trackSeconds,
    required this.seekPreview,
  });

  final int trackSeconds;

  /// The position under the finger while seeking, shared with the time label.
  final ValueNotifier<Duration?> seekPreview;

  @override
  ConsumerState<ArcProgressRing> createState() => _ArcProgressRingState();
}

class _ArcProgressRingState extends ConsumerState<ArcProgressRing> {
  Duration get _duration => effectiveTrackDuration(
    ref.read(playerDurationProvider).value,
    widget.trackSeconds,
  );

  void _preview(RecordStageGeometry geometry, Offset point) {
    widget.seekPreview.value = _duration * progressFractionAt(geometry, point);
  }

  Future<void> _commit() async {
    final target = widget.seekPreview.value;
    if (target == null) return;
    await _seek(target);
    if (mounted && widget.seekPreview.value == target) {
      widget.seekPreview.value = null;
    }
  }

  Future<void> _seek(Duration target) async {
    try {
      await ref.read(audioPlayerServiceProvider).seek(target);
    } catch (_) {
      if (!mounted) return;
      SnackBarHelper.showError(
        context,
        AppLocalizations.of(context).get('cannotSeekPlayback'),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final position = ref.watch(playerPositionProvider).value ?? Duration.zero;
    final buffered =
        ref.watch(playerBufferedPositionProvider).value ?? Duration.zero;
    final duration = effectiveTrackDuration(
      ref.watch(playerDurationProvider).value,
      widget.trackSeconds,
    );
    final tokens = context.followTokens;
    double fraction(Duration value) =>
        (value.inMilliseconds / duration.inMilliseconds).clamp(0.0, 1.0);
    Duration step(int seconds) {
      final target = position + Duration(seconds: seconds);
      if (target < Duration.zero) return Duration.zero;
      return target > duration ? duration : target;
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final geometry = RecordStageGeometry(constraints.biggest);
        return ValueListenableBuilder(
          valueListenable: widget.seekPreview,
          builder: (context, preview, _) => Semantics(
            container: true,
            slider: true,
            label: AppLocalizations.of(context).get('playbackPosition'),
            value: formatDuration(preview ?? position),
            increasedValue: formatDuration(step(10)),
            decreasedValue: formatDuration(step(-10)),
            onIncrease: () => _seek(step(10)),
            onDecrease: () => _seek(step(-10)),
            child: RawGestureDetector(
              gestures: {
                _ImmediatePanRecognizer:
                    GestureRecognizerFactoryWithHandlers<
                      _ImmediatePanRecognizer
                    >(_ImmediatePanRecognizer.new, (recognizer) {
                      recognizer
                        ..dragStartBehavior = DragStartBehavior.down
                        ..onStart = ((details) =>
                            _preview(geometry, details.localPosition))
                        ..onUpdate = ((details) =>
                            _preview(geometry, details.localPosition))
                        ..onEnd = ((_) => _commit())
                        ..onCancel = () => widget.seekPreview.value = null;
                    }),
              },
              child: RepaintBoundary(
                child: CustomPaint(
                  size: Size.infinite,
                  painter: _ProgressPainter(
                    geometry: geometry,
                    progress: fraction(preview ?? position),
                    buffered: fraction(buffered),
                    active: preview != null,
                    tokens: tokens,
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Takes the touch at once, so a seek is never mistaken for a track change.
class _ImmediatePanRecognizer extends PanGestureRecognizer {
  @override
  void addAllowedPointer(PointerDownEvent event) {
    super.addAllowedPointer(event);
    resolve(GestureDisposition.accepted);
  }
}

class _ProgressPainter extends CustomPainter {
  const _ProgressPainter({
    required this.geometry,
    required this.progress,
    required this.buffered,
    required this.active,
    required this.tokens,
  });

  final RecordStageGeometry geometry;
  final double progress;
  final double buffered;
  final bool active;
  final FollowThemeTokens tokens;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Rect.fromCircle(
      center: geometry.center,
      radius: geometry.progressRadius,
    );
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 5 * geometry.scale;
    // The song runs from the top of the record down its left side.
    void arc(double fraction, Color color) => canvas.drawArc(
      rect,
      math.pi + _halfSweep,
      -2 * _halfSweep * fraction,
      false,
      paint..color = color,
    );
    arc(1, tokens.outline);
    if (buffered > progress) {
      arc(buffered, Color.lerp(tokens.outline, tokens.plankEdge, 0.42)!);
    }
    if (progress > 0) arc(progress, tokens.brandPrimary);
    canvas.drawCircle(
      progressPoint(geometry, progress),
      (active ? 13 : 9) * geometry.scale,
      Paint()..color = tokens.textPrimary,
    );
  }

  /// Only the curve itself reacts to touch; the rest belongs to the arc.
  @override
  bool hitTest(Offset position) {
    final offset = position - geometry.center;
    final distance = offset.distance;
    if (distance < geometry.discRadius ||
        (distance - geometry.progressRadius).abs() > _touchBand) {
      return false;
    }
    return math.atan2(offset.dy, -offset.dx).abs() <= _halfSweep + 0.12;
  }

  @override
  bool shouldRepaint(_ProgressPainter oldDelegate) =>
      progress != oldDelegate.progress ||
      buffered != oldDelegate.buffered ||
      active != oldDelegate.active ||
      geometry.size != oldDelegate.geometry.size ||
      tokens != oldDelegate.tokens;
}
