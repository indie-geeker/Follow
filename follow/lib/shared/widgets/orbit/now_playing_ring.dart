import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:follow/core/l10n/l10n.dart';
import 'package:follow/core/theme/follow_theme_tokens.dart';
import 'package:follow/data/providers/audio_provider.dart';
import 'package:follow/shared/widgets/orbit/spinning.dart';
import 'package:follow/shared/widgets/track_cover_image.dart';

/// The song that is playing, as a small record inside its progress ring. The
/// record turns while it plays and stops where it is.
/// Takes no space while nothing is loaded.
class NowPlayingRing extends ConsumerWidget {
  const NowPlayingRing({
    super.key,
    required this.onTap,
    this.label,
    this.size = 48,
    this.coverSize = 34,
    this.strokeWidth = 3,
    this.turns,
  });

  final VoidCallback onTap;

  /// What a tap does; opening the player when left out.
  final String? label;
  final double size;
  final double coverSize;
  final double strokeWidth;

  /// Turns the record together with another one, instead of on its own.
  final Animation<double>? turns;

  /// The record inside the ring, whose rim shows around the cover.
  static double recordSizeFor(double coverSize) => coverSize + 2;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final track = ref.watch(currentTrackProvider);
    if (track == null) return const SizedBox.shrink();
    final label =
        this.label ??
        AppLocalizations.of(
          context,
        ).format('openPlayerNamed', {'title': track.title});

    final tokens = context.followTokens;
    final recordSize = recordSizeFor(coverSize);
    final labelSize = recordSize * 5 / 6;
    final record = Container(
      width: recordSize,
      height: recordSize,
      alignment: Alignment.center,
      decoration: BoxDecoration(shape: BoxShape.circle, color: tokens.vinyl),
      child: Stack(
        alignment: Alignment.center,
        children: [
          TrackCoverImage(
            track: track,
            size: labelSize,
            borderRadius: BorderRadius.circular(labelSize / 2),
          ),
          Container(
            width: recordSize * 0.14,
            height: recordSize * 0.14,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: tokens.background,
            ),
          ),
        ],
      ),
    );
    final turns = this.turns;

    return Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      onTap: onTap,
      child: Tooltip(
        message: label,
        child: InkResponse(
          onTap: onTap,
          radius: size / 2 + 2,
          child: SizedBox.square(
            dimension: size,
            child: Stack(
              alignment: Alignment.center,
              children: [
                Positioned.fill(
                  child: _ProgressRing(
                    trackSeconds: track.durationSeconds,
                    strokeWidth: strokeWidth,
                  ),
                ),
                if (turns != null)
                  RepaintBoundary(
                    child: RotationTransition(turns: turns, child: record),
                  )
                else
                  Spinning(
                    spinning: ref.watch(isPlayingProvider).value ?? false,
                    turn: const Duration(seconds: 6),
                    child: record,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ProgressRing extends ConsumerWidget {
  const _ProgressRing({required this.trackSeconds, required this.strokeWidth});

  final int trackSeconds;
  final double strokeWidth;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final position = ref.watch(playerPositionProvider).value ?? Duration.zero;
    final reported = ref.watch(playerDurationProvider).value;
    final duration = reported != null && reported.inSeconds > 1
        ? reported
        : Duration(seconds: math.max(trackSeconds, 1));
    final tokens = context.followTokens;
    return RepaintBoundary(
      child: CustomPaint(
        painter: _RingPainter(
          progress: (position.inMilliseconds / duration.inMilliseconds).clamp(
            0.0,
            1.0,
          ),
          track: tokens.outline,
          fill: tokens.brandPrimary,
          strokeWidth: strokeWidth,
        ),
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  const _RingPainter({
    required this.progress,
    required this.track,
    required this.fill,
    required this.strokeWidth,
  });

  final double progress;
  final Color track;
  final Color fill;
  final double strokeWidth;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = (Offset.zero & size).deflate(strokeWidth / 2 + 1);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round;
    canvas.drawOval(rect, paint..color = track);
    if (progress > 0) {
      canvas.drawArc(
        rect,
        -math.pi / 2,
        2 * math.pi * progress,
        false,
        paint..color = fill,
      );
    }
  }

  @override
  bool shouldRepaint(_RingPainter oldDelegate) =>
      progress != oldDelegate.progress ||
      track != oldDelegate.track ||
      fill != oldDelegate.fill ||
      strokeWidth != oldDelegate.strokeWidth;
}
