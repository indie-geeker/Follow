import 'package:flutter/material.dart';
import 'package:follow/core/network/cover_image_provider.dart';
import 'package:follow/core/theme/follow_theme_tokens.dart';
import 'package:follow/data/models/track.dart';

const trackCoverNetworkImageKey = ValueKey('track-cover-network-image');
const trackCoverPlaceholderKey = ValueKey('track-cover-placeholder');

class TrackCoverImage extends StatelessWidget {
  final Track? track;
  final double size;
  final BorderRadius? borderRadius;
  final BoxFit fit;
  final VoidCallback? onTap;
  final int? memCacheWidth;

  const TrackCoverImage({
    super.key,
    required this.track,
    required this.size,
    this.borderRadius,
    this.fit = BoxFit.cover,
    this.onTap,
    this.memCacheWidth,
  });

  @override
  Widget build(BuildContext context) {
    Widget image = _buildImage(context);

    Widget result = ClipRRect(
      borderRadius: borderRadius ?? BorderRadius.circular(6),
      child: image,
    );

    if (onTap != null) {
      result = GestureDetector(onTap: onTap, child: result);
    }

    return SizedBox.square(dimension: size, child: result);
  }

  Widget _buildImage(BuildContext context) {
    final provider = coverImageProviderForTrack(track);
    if (provider != null) {
      final resolvedProvider = memCacheWidth != null
          ? ResizeImage.resizeIfNeeded(memCacheWidth, null, provider)
          : provider;
      return Image(
        key: trackCoverNetworkImageKey,
        image: resolvedProvider,
        width: size,
        height: size,
        fit: fit,
        frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
          if (wasSynchronouslyLoaded || frame != null) return child;
          return _buildPlaceholder(context);
        },
        errorBuilder: (context, _, __) => _buildPlaceholder(context),
      );
    }
    return _buildPlaceholder(context);
  }

  Widget _buildPlaceholder(BuildContext context) {
    final tokens = context.followTokens;
    return Container(
      key: trackCoverPlaceholderKey,
      width: size,
      height: size,
      color: tokens.surfaceElevated,
      child: Icon(
        Icons.music_note,
        size: size * 0.5,
        color: tokens.textSecondary.withValues(alpha: 0.6),
      ),
    );
  }
}
