import 'package:flutter/material.dart';
import 'package:follow/core/network/cover_image_provider.dart';
import 'package:follow/core/theme/follow_theme_tokens.dart';
import 'package:follow/core/theme/spine_colors.dart';
import 'package:follow/shared/widgets/cover_fade_in.dart';

const sleeveRadius = BorderRadius.all(Radius.circular(3));

/// Stands in for a missing cover, so the record can still be recognised.
class PlainSleeve extends StatelessWidget {
  const PlainSleeve({super.key, required this.title, required this.colors});

  final String title;
  final SpineColors colors;

  @override
  Widget build(BuildContext context) => Container(
    decoration: BoxDecoration(
      color: colors.background,
      borderRadius: sleeveRadius,
    ),
    padding: const EdgeInsets.all(10),
    alignment: Alignment.bottomLeft,
    child: MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.4,
      child: Text(
        title,
        maxLines: 3,
        overflow: TextOverflow.ellipsis,
        style: Theme.of(context).textTheme.labelLarge?.copyWith(
          color: colors.foreground,
          fontWeight: FontWeight.w500,
          height: 1.2,
        ),
      ),
    ),
  );
}

/// The cover at [coverUrl], or [placeholder] while there is none to show.
class SleeveImage extends StatelessWidget {
  const SleeveImage({
    super.key,
    required this.coverUrl,
    required this.size,
    required this.placeholder,
  });

  final String? coverUrl;
  final double size;
  final Widget placeholder;

  @override
  Widget build(BuildContext context) {
    final provider = coverImageProviderForUrl(coverUrl);
    if (provider == null) return placeholder;
    return Image(
      image: ResizeImage.resizeIfNeeded(
        (size * MediaQuery.devicePixelRatioOf(context)).round(),
        null,
        provider,
      ),
      width: size,
      height: size,
      fit: BoxFit.cover,
      excludeFromSemantics: true,
      frameBuilder: fadeInCover(placeholder: placeholder),
      errorBuilder: (_, _, _) => placeholder,
    );
  }
}

/// A square cover with a thin edge, so it shows against any page.
class SleeveCover extends StatelessWidget {
  const SleeveCover({
    super.key,
    required this.title,
    required this.coverUrl,
    required this.colors,
    required this.size,
  });

  final String title;
  final String? coverUrl;
  final SpineColors colors;
  final double size;

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    foregroundDecoration: BoxDecoration(
      borderRadius: sleeveRadius,
      border: Border.all(color: context.followTokens.outline, width: 1.5),
    ),
    child: ClipRRect(
      borderRadius: sleeveRadius,
      child: SleeveImage(
        coverUrl: coverUrl,
        size: size,
        placeholder: PlainSleeve(title: title, colors: colors),
      ),
    ),
  );
}

/// An album: its sleeve with the record showing at the right, as far out as
/// there is room for.
class AlbumSleeve extends StatelessWidget {
  const AlbumSleeve({
    super.key,
    required this.title,
    required this.coverUrl,
    required this.colors,
    required this.size,
    this.playing = false,
  });

  final String title;
  final String? coverUrl;

  /// The colour of the record's label, and of the sleeve without a cover.
  final SpineColors colors;
  final double size;
  final bool playing;

  @override
  Widget build(BuildContext context) {
    final tokens = context.followTokens;
    final inset = size * 4 / 118;
    final record = size - inset * 2;
    return LayoutBuilder(
      builder: (context, constraints) {
        final left = (constraints.maxWidth - record).clamp(
          inset,
          size * 51 / 118,
        );
        return SizedBox(
          width: left + record,
          height: size,
          child: Stack(
            children: [
              Positioned(
                left: left,
                top: inset,
                width: record,
                height: record,
                child: CustomPaint(
                  painter: _VinylPainter(
                    label: colors.background,
                    edge: playing ? tokens.brandPrimary : tokens.plankEdge,
                    tokens: tokens,
                  ),
                ),
              ),
              SleeveCover(
                title: title,
                coverUrl: coverUrl,
                colors: colors,
                size: size,
              ),
            ],
          ),
        );
      },
    );
  }
}

class _VinylPainter extends CustomPainter {
  const _VinylPainter({
    required this.label,
    required this.edge,
    required this.tokens,
  });

  final Color label;
  final Color edge;
  final FollowThemeTokens tokens;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final radius = size.height / 2;
    void disc(double share, Color color) =>
        canvas.drawCircle(center, radius * share, Paint()..color = color);
    disc(1, edge);
    disc(1 - 2 / radius, tokens.vinyl);
    disc(21 / 55, label);
    disc(4 / 55, FollowThemeTokens.spinePaper);
  }

  @override
  bool shouldRepaint(_VinylPainter oldDelegate) =>
      label != oldDelegate.label ||
      edge != oldDelegate.edge ||
      tokens != oldDelegate.tokens;
}

/// An artist: a round picture in a ring.
class ArtistDisc extends StatelessWidget {
  const ArtistDisc({
    super.key,
    required this.name,
    required this.coverUrl,
    required this.colors,
    required this.size,
    this.playing = false,
  });

  final String name;
  final String? coverUrl;
  final SpineColors colors;
  final double size;
  final bool playing;

  @override
  Widget build(BuildContext context) {
    final tokens = context.followTokens;
    final initial = name.trim().isEmpty ? '?' : name.trim().characters.first;
    return Container(
      width: size,
      height: size,
      padding: const EdgeInsets.all(5),
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: tokens.background,
        border: Border.all(
          color: playing ? tokens.brandPrimary : tokens.plankEdge,
          width: 2,
        ),
      ),
      child: ClipOval(
        child: SleeveImage(
          coverUrl: coverUrl,
          size: size - 14,
          placeholder: ColoredBox(
            color: colors.background,
            child: Center(
              child: Text(
                initial.toUpperCase(),
                textScaler: TextScaler.noScaling,
                style: Theme.of(context).textTheme.headlineLarge?.copyWith(
                  color: colors.foreground,
                  fontSize: size * 0.36,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
