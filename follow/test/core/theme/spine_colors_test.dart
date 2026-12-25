import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:follow/core/theme/follow_theme_tokens.dart';
import 'package:follow/core/theme/player_palette.dart';
import 'package:follow/core/theme/spine_colors.dart';
import 'package:follow/data/models/track.dart';

List<int> _pixels(Map<Color, int> counts) => [
  for (final MapEntry(key: color, value: count) in counts.entries)
    for (var i = 0; i < count; i++) ...[
      (color.r * 255).round(),
      (color.g * 255).round(),
      (color.b * 255).round(),
      255,
    ],
];

void main() {
  test('every spine title reaches 4.5:1 for any cover colour', () {
    for (var hue = 0; hue < 360; hue += 15) {
      for (final saturation in [0.0, 0.3, 0.6, 1.0]) {
        for (var lightness = 0.0; lightness <= 1; lightness += 0.05) {
          final base = HSLColor.fromAHSL(
            1,
            hue.toDouble(),
            saturation,
            lightness.clamp(0, 1),
          ).toColor();
          final colors = SpineColors.from(base);
          expect(
            contrastRatio(colors.foreground, colors.background),
            greaterThanOrEqualTo(4.5),
            reason: 'hue $hue saturation $saturation lightness $lightness',
          );
        }
      }
    }
  });

  test('a nearly black cover still stands out from the dark page', () {
    final colors = SpineColors.from(Colors.black);
    expect(
      contrastRatio(colors.background, FollowThemeTokens.dark.background),
      greaterThan(1.3),
    );
  });

  test('the main colour is the strongest hue, not the muddy average', () {
    final color = dominantColor(
      _pixels({
        const Color(0xFFF47B20): 40,
        const Color(0xFF2F6DB0): 15,
        const Color(0xFFFFFFFF): 60,
      }),
    )!;
    expect(HSVColor.fromColor(color).hue, closeTo(26, 6));
  });

  test('black and white covers give a grey, empty data gives nothing', () {
    final color = dominantColor(
      _pixels({const Color(0xFF202020): 10, const Color(0xFFE0E0E0): 10}),
    )!;
    expect(HSVColor.fromColor(color).saturation, lessThan(0.05));
    expect(dominantColor(const []), isNull);
  });

  test('a cover is read once, and a failed one is tried again', () async {
    var reads = 0;
    final uri = Uri.parse('https://example.test/cover.jpg');
    final resolver = SpineColorResolver(
      readPixels: (_) async {
        reads++;
        if (reads == 1) throw StateError('offline');
        return _pixels({const Color(0xFF2F6DB0): 4});
      },
    );
    expect(await resolver.resolve(uri), isNull);
    expect(await resolver.resolve(uri), isNotNull);
    expect(await resolver.resolve(uri), isNotNull);
    expect(reads, 2);
  });

  test('a colour read before is there at once, without a fallback', () async {
    final container = ProviderContainer(
      overrides: [
        spineColorResolverProvider.overrideWithValue(
          SpineColorResolver(
            readPixels: (_) async => _pixels({const Color(0xFF2F6DB0): 4}),
          ),
        ),
      ],
    );
    addTearDown(container.dispose);
    final provider = spineColorsProvider('covers/a.jpg');

    final first = container.listen(provider, (_, _) {});
    expect(first.read().value, isNull);
    final colors = await container.read(provider.future);
    expect(colors, isNotNull);

    // The spine scrolls out of view, which lets go of its provider.
    first.close();
    await container.pump();
    expect(container.exists(provider), isFalse);
    expect(container.listen(provider, (_, _) {}).read().value, colors);
  });

  test('only the colours used last are remembered', () async {
    final resolver = SpineColorResolver(
      capacity: 2,
      readPixels: (_) async => _pixels({const Color(0xFF2F6DB0): 4}),
    );
    final [a, b, c] = [
      for (final name in ['a', 'b', 'c']) Uri.parse('https://x.test/$name'),
    ];
    await resolver.resolve(a);
    await resolver.resolve(b);
    // Looking at it counts as use.
    expect(resolver.known(a), isNotNull);
    await resolver.resolve(c);
    expect(resolver.known(b), isNull);
    expect(resolver.known(a), isNotNull);
    expect(resolver.known(c), isNotNull);
  });

  test('songs of one album share a fallback colour', () {
    const album = Album(id: 'album-1', title: 'Album');
    expect(
      fallbackSpineColors(
        const Track(id: 'a', title: 'A', album: album),
      ).background,
      fallbackSpineColors(
        const Track(id: 'b', title: 'B', album: album),
      ).background,
    );
  });
}
