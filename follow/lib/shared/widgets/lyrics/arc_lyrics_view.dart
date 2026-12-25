import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:follow/core/l10n/l10n.dart';
import 'package:follow/core/theme/follow_theme_tokens.dart';
import 'package:follow/core/utils/snackbar_helper.dart';
import 'package:follow/data/models/lyric_line.dart';
import 'package:follow/shared/widgets/loading/app_content_skeleton.dart';
import 'package:follow/shared/widgets/lyrics/lyrics_failure_view.dart';
import 'package:follow/shared/widgets/lyrics/timed_lyric_text.dart';
import 'package:follow/shared/widgets/states/app_state_kind.dart';
import 'package:follow/shared/widgets/states/app_state_view.dart';

/// Lyrics on a curve: the line being sung sits large in the middle and its
/// neighbours follow the curve away from it.
///
/// Dragging browses; letting go jumps the song to the nearest line. Tapping a
/// line jumps to it.
class ArcLyricsView extends StatelessWidget {
  const ArcLyricsView({
    super.key,
    required this.lyrics,
    required this.currentIndex,
    required this.playbackPosition,
    required this.onSeek,
    this.onRefresh,
  });

  final AsyncValue<List<LyricLine>> lyrics;

  /// The line being sung, or -1 before the first one.
  final int currentIndex;
  final Duration playbackPosition;
  final Future<void> Function(Duration) onSeek;
  final VoidCallback? onRefresh;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final textTheme = Theme.of(context).textTheme;
    return lyrics.when(
      loading: () => const Padding(
        padding: EdgeInsets.symmetric(horizontal: 32, vertical: 48),
        child: AppContentSkeleton(itemCount: 4, itemHeight: 20, spacing: 16),
      ),
      error: (_, _) => const LyricsFailureView(),
      data: (lines) {
        if (lines.isEmpty) {
          return AppStateView(
            kind: AppStateKind.noLyrics,
            title: l10n.get('noLyrics'),
            description: l10n.get('noLyricsDesc'),
            illustrationSize: 132,
            actionLabel: onRefresh == null ? null : l10n.get('refresh'),
            onAction: onRefresh,
          );
        }
        if (lines.first.instrumental) {
          return Center(
            child: Text(
              l10n.get('instrumentalTrack'),
              style: textTheme.titleLarge,
            ),
          );
        }
        if (lines.first.plainText) {
          return SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 24),
            child: Text(
              lines.first.text,
              style: textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w400,
                height: 1.6,
              ),
            ),
          );
        }
        return _LyricArc(
          lines: lines,
          currentIndex: currentIndex,
          playbackPosition: playbackPosition,
          onSeek: onSeek,
        );
      },
    );
  }
}

class _LyricArc extends StatefulWidget {
  const _LyricArc({
    required this.lines,
    required this.currentIndex,
    required this.playbackPosition,
    required this.onSeek,
  });

  final List<LyricLine> lines;
  final int currentIndex;
  final Duration playbackPosition;
  final Future<void> Function(Duration) onSeek;

  @override
  State<_LyricArc> createState() => _LyricArcState();
}

class _LyricArcState extends State<_LyricArc>
    with SingleTickerProviderStateMixin {
  static const _focusFontSize = 29.0;
  static const _restScale = 21 / 29;
  static const _radius = 420.0;

  /// From the right edge to the middle of the circle, which lies outside.
  static const _centerInset = -62.0;
  static const _textGap = 26.0;
  static const _minimumPitch = 66.0;
  static const _visibleLines = 3.8;

  /// The line in the middle; fractional while the curve moves.
  late final AnimationController _position = AnimationController.unbounded(
    vsync: this,
    value: math.max(0, widget.currentIndex).toDouble(),
  );
  bool _dragging = false;
  bool _seeking = false;

  Object? _layoutKey;
  List<double> _heights = const [];
  List<double> _centers = const [];

  int get _last => widget.lines.length - 1;

  @override
  void didUpdateWidget(_LyricArc oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.lines, widget.lines)) {
      _layoutKey = null;
      _dragging = false;
      _position.stop();
      _position.value = math.max(0, widget.currentIndex).toDouble();
    } else if (oldWidget.currentIndex != widget.currentIndex &&
        !_dragging &&
        !_seeking) {
      _moveTo(math.max(0, widget.currentIndex));
    }
  }

  @override
  void dispose() {
    _position.dispose();
    super.dispose();
  }

  TextStyle _style(BuildContext context) =>
      Theme.of(context).textTheme.titleLarge!.copyWith(
        fontSize: _focusFontSize,
        fontWeight: FontWeight.w500,
        height: 1.2,
        letterSpacing: -0.3,
      );

  /// Long lines wrap, so each line's height decides how far apart they sit.
  void _measure(BuildContext context, double width) {
    final scaler = MediaQuery.textScalerOf(context);
    final style = _style(context);
    final key = (width, scaler, style);
    if (_layoutKey == key) return;
    _layoutKey = key;
    final painter = TextPainter(
      textDirection: Directionality.of(context),
      textScaler: scaler,
      locale: Localizations.maybeLocaleOf(context),
    );
    final heights = [
      for (final line in widget.lines)
        (painter
              ..text = TextSpan(text: line.text, style: style)
              ..layout(maxWidth: width))
            .height,
    ];
    painter.dispose();
    _heights = heights;
    var center = 0.0;
    _centers = [
      0,
      for (var i = 1; i < heights.length; i++)
        center += math.max(
          _minimumPitch,
          (heights[i - 1] + heights[i]) * 0.44 + 20,
        ),
    ];
  }

  double _offsetOf(double position) {
    final clamped = position.clamp(0.0, _last.toDouble());
    final lower = clamped.floor();
    final upper = math.min(lower + 1, _last);
    return _centers[lower] +
        (_centers[upper] - _centers[lower]) * (clamped - lower);
  }

  double _positionOf(double offset) {
    if (offset <= 0) return 0;
    for (var i = 1; i <= _last; i++) {
      if (offset <= _centers[i]) {
        return i -
            1 +
            (offset - _centers[i - 1]) / (_centers[i] - _centers[i - 1]);
      }
    }
    return _last.toDouble();
  }

  Future<void> _moveTo(int target) async {
    if (MediaQuery.disableAnimationsOf(context)) {
      _position.value = target.toDouble();
      return;
    }
    final distance = (target - _position.value).abs();
    if (distance > 5) {
      _position.value = target + (target > _position.value ? -4.0 : 4.0);
    }
    try {
      await _position
          .animateTo(
            target.toDouble(),
            duration: const Duration(milliseconds: 320),
            curve: Curves.easeOutCubic,
          )
          .orCancel;
    } on TickerCanceled {
      // A newer move took over.
    }
  }

  Future<void> _jumpTo(int index) async {
    _seeking = true;
    final move = _moveTo(index);
    try {
      await widget.onSeek(widget.lines[index].timestamp);
    } catch (_) {
      if (mounted) {
        SnackBarHelper.showInfo(
          context,
          AppLocalizations.of(context).get('cannotSeekPlayback'),
          duration: const Duration(seconds: 4),
        );
      }
    }
    await move;
    if (!mounted) return;
    _seeking = false;
    // The seek may have landed elsewhere, or failed.
    if (!_dragging && widget.currentIndex != index) {
      _moveTo(math.max(0, widget.currentIndex));
    }
  }

  void _dragUpdate(DragUpdateDetails details) {
    if (!_dragging) return;
    final before = _position.value.round();
    _position.value = _positionOf(
      _offsetOf(_position.value) - details.delta.dy,
    );
    if (_position.value.round() != before) HapticFeedback.selectionClick();
  }

  void _dragEnd(double velocity) {
    if (!_dragging) return;
    _dragging = false;
    _jumpTo(
      _positionOf(
        _offsetOf(_position.value) - velocity * 0.15,
      ).round().clamp(0, _last),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.followTokens;
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = constraints.biggest;
        final middle = Offset(size.width - _centerInset, size.height / 2);
        double curveX(double dy) {
          final reach = math.min(dy.abs(), 380.0);
          return middle.dx - math.sqrt(_radius * _radius - reach * reach);
        }

        final textWidth = math.max(
          80.0,
          size.width - curveX(0) - _textGap - 16,
        );
        _measure(context, textWidth);
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onVerticalDragStart: (_) {
            _position.stop();
            _dragging = true;
          },
          onVerticalDragUpdate: _dragUpdate,
          onVerticalDragEnd: (details) =>
              _dragEnd(details.velocity.pixelsPerSecond.dy),
          onVerticalDragCancel: () {
            if (!_dragging) return;
            _dragging = false;
            _moveTo(math.max(0, widget.currentIndex));
          },
          child: Semantics(
            container: true,
            explicitChildNodes: true,
            label: AppLocalizations.of(context).get('lyrics'),
            child: ClipRect(
              child: CustomPaint(
                painter: _CurvePainter(middle, _radius, tokens),
                child: AnimatedBuilder(
                  animation: _position,
                  builder: (context, _) => Stack(
                    children: _buildLines(
                      context,
                      height: size.height,
                      middle: middle,
                      curveX: curveX,
                      textWidth: textWidth,
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  List<Widget> _buildLines(
    BuildContext context, {
    required double height,
    required Offset middle,
    required double Function(double dy) curveX,
    required double textWidth,
  }) {
    final l10n = AppLocalizations.of(context);
    final tokens = context.followTokens;
    final style = _style(context);
    final position = _position.value;
    final origin = _offsetOf(position);
    final restingDot = Color.lerp(tokens.outline, tokens.plankEdge, 0.42)!;
    final first = math.max(0, (position - _visibleLines).ceil());
    final last = math.min(_last, (position + _visibleLines).floor());

    return [
      for (var index = first; index <= last; index++)
        () {
          final line = widget.lines[index];
          final distance = (index - position).abs();
          final nearness = 1.0 - math.min<double>(distance, 1);
          // Nothing is lit while the song has not reached its first line.
          final lit = widget.currentIndex < 0 && !_dragging ? 0.0 : nearness;
          final dy = _centers[index] - origin;
          final dot = 9 + 11 * nearness;
          final scale = _restScale + (1 - _restScale) * nearness;
          // A line is all but gone by the time the page would cut through it.
          final room =
              math.min(middle.dy + dy, height - middle.dy - dy) -
              _heights[index] * scale / 2;
          final shown = math.min(
            (_visibleLines - distance) / 0.6,
            (room + 8) / 48,
          );
          // Tinted towards the page, which needs no layer to fade in.
          Color faded(Color color) =>
              Color.lerp(tokens.background, color, shown.clamp(0.0, 1.0))!;
          final color = faded(
            Color.lerp(tokens.textSecondary, tokens.textPrimary, lit)!,
          );
          return Positioned(
            key: ValueKey('arc-lyric-$index'),
            left: curveX(dy) - 16,
            top: middle.dy + dy,
            child: FractionalTranslation(
              translation: const Offset(0, -0.5),
              child: Semantics(
                container: true,
                button: true,
                selected: index == widget.currentIndex,
                label: l10n.format('seekToLyric', {'text': line.text}),
                excludeSemantics: true,
                onTap: () => _jumpTo(index),
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => _jumpTo(index),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 48),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        SizedBox(
                          width: 32,
                          child: Center(
                            child: Container(
                              width: dot + 12,
                              height: dot + 12,
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: tokens.background,
                                shape: BoxShape.circle,
                              ),
                              child: Container(
                                width: dot,
                                height: dot,
                                decoration: BoxDecoration(
                                  color: faded(
                                    Color.lerp(
                                      restingDot,
                                      tokens.brandPrimary,
                                      lit,
                                    )!,
                                  ),
                                  shape: BoxShape.circle,
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: _textGap - 16),
                        // Scaled rather than resized, so a line never wraps
                        // differently while it moves.
                        Transform.scale(
                          scale: scale,
                          alignment: Alignment.centerLeft,
                          child: SizedBox(
                            width: textWidth,
                            child: TimedLyricText(
                              lyric: line,
                              playbackPosition: widget.playbackPosition,
                              style: style.copyWith(color: color),
                              highlightedColor: tokens.textPrimary,
                              inactiveColor: tokens.textSecondary,
                              enableTimedHighlight:
                                  index == widget.currentIndex && !_dragging,
                              textAlign: TextAlign.start,
                            ),
                          ),
                        ),
                      ],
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

class _CurvePainter extends CustomPainter {
  const _CurvePainter(this.center, this.radius, this.tokens);

  final Offset center;
  final double radius;
  final FollowThemeTokens tokens;

  @override
  void paint(Canvas canvas, Size size) {
    final color = Color.lerp(tokens.outline, tokens.plankEdge, 0.42)!;
    final clear = color.withValues(alpha: 0);
    final fade = math.min(56 / size.height, 0.5);
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [clear, color, color, clear],
          stops: [0, fade, 1 - fade, 1],
        ).createShader(Offset.zero & size),
    );
  }

  @override
  bool shouldRepaint(_CurvePainter oldDelegate) =>
      center != oldDelegate.center ||
      radius != oldDelegate.radius ||
      tokens != oldDelegate.tokens;
}
