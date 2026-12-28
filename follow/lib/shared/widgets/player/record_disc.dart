import 'package:flutter/material.dart';
import 'package:follow/core/l10n/l10n.dart';
import 'package:follow/core/theme/follow_theme_tokens.dart';
import 'package:follow/data/models/track.dart';
import 'package:follow/shared/widgets/track_cover_image.dart';

/// The playing record, with the cover on it turned by [turns]. A tap pauses it
/// or lets it go on.
class RecordDisc extends StatelessWidget {
  const RecordDisc({
    super.key,
    required this.track,
    required this.size,
    required this.turns,
    required this.isPlaying,
    required this.onTogglePlay,
  });

  final Track track;
  final double size;
  final Animation<double> turns;
  final bool isPlaying;
  final VoidCallback onTogglePlay;

  static const _coverPart = 124 / 138;

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    button: true,
    label: AppLocalizations.of(context).get(isPlaying ? 'pause' : 'play'),
    excludeSemantics: true,
    onTap: onTogglePlay,
    // Round to the touch too: the progress curve passes its corners.
    child: ClipOval(
      child: GestureDetector(
        onTap: onTogglePlay,
        child: Container(
          width: size,
          height: size,
          alignment: Alignment.center,
          color: context.followTokens.vinyl,
          child: RepaintBoundary(
            child: RotationTransition(
              turns: turns,
              child: RoundCover(track: track, size: size * _coverPart),
            ),
          ),
        ),
      ),
    ),
  );
}

class RoundCover extends StatelessWidget {
  const RoundCover({super.key, required this.track, required this.size});

  final Track track;
  final double size;

  @override
  Widget build(BuildContext context) => TrackCoverImage(
    track: track,
    size: size,
    borderRadius: BorderRadius.circular(size / 2),
    // One decoded size per cover, whatever its place on the player.
    memCacheWidth: size > 130 ? 744 : 252,
  );
}
