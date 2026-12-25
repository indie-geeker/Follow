import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:follow/core/network/cover_image_provider.dart';
import 'package:follow/core/network/media_url.dart';
import 'package:follow/core/theme/follow_theme_tokens.dart';
import 'package:follow/core/theme/player_palette.dart';
import 'package:follow/data/models/track.dart';

/// A spine's sleeve colour and a text colour that is readable on it.
@immutable
class SpineColors {
  const SpineColors({required this.background, required this.foreground});

  /// Keeps the hue of [base] and moves its lightness only as far as needed for
  /// the spine to show against the page and for its title to reach 4.5:1.
  factory SpineColors.from(Color base) {
    final hsl = HSLColor.fromColor(base.withValues(alpha: 1));
    final start = hsl.lightness.clamp(0.3, 0.86);
    final dark = start < 0.5;
    for (var step = 0; step <= 40; step++) {
      final lightness = (start + (dark ? -step : step) * 0.01).clamp(0.0, 1.0);
      final background = hsl.withLightness(lightness).toColor();
      final onInk = contrastRatio(FollowThemeTokens.spineInk, background);
      final onPaper = contrastRatio(FollowThemeTokens.spinePaper, background);
      if (math.max(onInk, onPaper) >= 4.5) {
        return SpineColors(
          background: background,
          foreground: onInk >= onPaper
              ? FollowThemeTokens.spineInk
              : FollowThemeTokens.spinePaper,
        );
      }
    }
    return const SpineColors(
      background: FollowThemeTokens.spinePaper,
      foreground: FollowThemeTokens.spineInk,
    );
  }

  final Color background;
  final Color foreground;
}

/// A number that stays the same for [value] on every run and device.
int stableHash(String value) {
  var hash = 17;
  for (final unit in value.codeUnits) {
    hash = (hash * 31 + unit) & 0x3FFFFFFF;
  }
  return hash;
}

/// The colour of a track with no readable cover: the same for a whole album.
SpineColors fallbackSpineColors(Track track) =>
    fallbackColorsFor(track.album?.id ?? track.artist?.id ?? track.id);

/// A colour that is always the same for one album, artist or track id.
SpineColors fallbackColorsFor(String id) {
  const colors = FollowThemeTokens.spineFallbacks;
  return SpineColors.from(colors[stableHash(id) % colors.length]);
}

/// The main colour of an image: the average of its strongest hue, or of the
/// whole image when it is close to black and white.
Color? dominantColor(List<int> rgba) {
  const bucketCount = 12;
  final weights = List.filled(bucketCount, 0.0);
  final sums = List.generate(bucketCount, (_) => [0.0, 0.0, 0.0]);
  final total = [0.0, 0.0, 0.0];
  var pixels = 0;

  for (var i = 0; i + 3 < rgba.length; i += 4) {
    if (rgba[i + 3] < 128) continue;
    final channels = [rgba[i], rgba[i + 1], rgba[i + 2]];
    pixels++;
    for (var c = 0; c < 3; c++) {
      total[c] += channels[c];
    }
    final hsv = HSVColor.fromColor(
      Color.fromARGB(255, channels[0], channels[1], channels[2]),
    );
    final weight = hsv.saturation * hsv.value;
    if (weight < 0.12) continue;
    final bucket = (hsv.hue / 360 * bucketCount).floor() % bucketCount;
    weights[bucket] += weight;
    for (var c = 0; c < 3; c++) {
      sums[bucket][c] += channels[c] * weight;
    }
  }
  if (pixels == 0) return null;

  var best = 0;
  for (var i = 1; i < bucketCount; i++) {
    if (weights[i] > weights[best]) best = i;
  }
  final colorful = weights[best] / pixels >= 0.03;
  final source = colorful ? sums[best] : total;
  final divisor = colorful ? weights[best] : pixels.toDouble();
  return Color.fromARGB(
    255,
    (source[0] / divisor).round(),
    (source[1] / divisor).round(),
    (source[2] / divisor).round(),
  );
}

typedef CoverPixelReader = Future<List<int>?> Function(Uri coverUri);

class SpineColorResolver {
  SpineColorResolver({CoverPixelReader? readPixels, this.capacity = 512})
    : _readPixels = readPixels ?? _readCoverPixels;

  final CoverPixelReader _readPixels;
  final int capacity;
  // Insertion order doubles as the order of last use.
  final _cache = <Uri, Future<SpineColors?>>{};
  final _known = <Uri, SpineColors>{};

  Future<SpineColors?> resolve(Uri coverUri) {
    final pending = _cache.remove(coverUri) ?? _load(coverUri);
    _cache[coverUri] = pending;
    if (_cache.length > capacity) {
      final oldest = _cache.keys.first;
      _cache.remove(oldest);
      _known.remove(oldest);
    }
    return pending;
  }

  /// The colour if it has been read before. Unlike [resolve] this answers at
  /// once, so a spine that comes back into view never shows another one first.
  SpineColors? known(Uri coverUri) {
    final colors = _known[coverUri];
    if (colors != null) _cache[coverUri] = _cache.remove(coverUri)!;
    return colors;
  }

  Future<SpineColors?> _load(Uri coverUri) async {
    try {
      final pixels = await _readPixels(coverUri);
      final color = pixels == null ? null : dominantColor(pixels);
      if (color != null) {
        final colors = SpineColors.from(color);
        // It may have been pushed out while it was being read.
        if (_cache.containsKey(coverUri)) _known[coverUri] = colors;
        return colors;
      }
    } catch (_) {
      // An unreadable cover keeps the fallback colour and is tried again later.
    }
    _cache.remove(coverUri);
    return null;
  }

  static Future<List<int>?> _readCoverPixels(Uri coverUri) async {
    // A tiny copy is enough for one colour and cheap for a whole rack.
    final stream = ResizeImage(
      coverImageProviderForUri(coverUri)!,
      width: 24,
      height: 24,
    ).resolve(ImageConfiguration.empty);
    final completer = Completer<ui.Image>();
    final listener = ImageStreamListener(
      (info, _) {
        if (completer.isCompleted) {
          info.dispose();
        } else {
          completer.complete(info.image);
        }
      },
      onError: (Object error, StackTrace? stackTrace) {
        if (!completer.isCompleted) completer.completeError(error, stackTrace);
      },
    );
    stream.addListener(listener);
    try {
      final image = await completer.future;
      final data = await image.toByteData();
      image.dispose();
      return data?.buffer.asUint8List();
    } finally {
      stream.removeListener(listener);
    }
  }
}

final spineColorResolverProvider = Provider<SpineColorResolver>(
  (ref) => SpineColorResolver(),
);

/// The spine colour taken from the cover at this address, or null without one.
final spineColorsProvider = FutureProvider.autoDispose
    .family<SpineColors?, String?>((ref, coverUrl) {
      final uri = resolveCoverUri(coverUrl);
      if (uri == null) return null;
      final resolver = ref.watch(spineColorResolverProvider);
      return resolver.known(uri) ?? resolver.resolve(uri);
    });
