import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:follow/core/theme/follow_theme_tokens.dart';

void main() {
  test('uses the approved light and dark semantic colors', () {
    expect(FollowThemeTokens.light.background, const Color(0xFFEDF4F3));
    expect(FollowThemeTokens.light.surface, const Color(0xFFFBFDFC));
    expect(FollowThemeTokens.light.surfaceElevated, const Color(0xFFDFEAEA));
    expect(FollowThemeTokens.light.textPrimary, const Color(0xFF08262E));
    expect(FollowThemeTokens.light.textSecondary, const Color(0xFF45616A));
    expect(FollowThemeTokens.light.brandPrimary, const Color(0xFFBA4122));
    expect(FollowThemeTokens.light.brandSecondary, const Color(0xFFA35A12));
    expect(FollowThemeTokens.light.auroraCyan, const Color(0xFF2F7F8C));

    expect(FollowThemeTokens.dark.background, const Color(0xFF08262E));
    expect(FollowThemeTokens.dark.surface, const Color(0xFF0F3640));
    expect(FollowThemeTokens.dark.surfaceElevated, const Color(0xFF17444F));
    expect(FollowThemeTokens.dark.textPrimary, const Color(0xFFF1EFE6));
    expect(FollowThemeTokens.dark.textSecondary, const Color(0xFFA9C0C2));
    expect(FollowThemeTokens.dark.brandPrimary, const Color(0xFFFF8A66));
    expect(FollowThemeTokens.dark.brandSecondary, const Color(0xFFFFB199));
    expect(FollowThemeTokens.dark.auroraCyan, const Color(0xFF5B94A0));
  });

  test('approved text and action pairs meet WCAG AA', () {
    for (final pair in <(Color, Color)>[
      (FollowThemeTokens.light.textPrimary, FollowThemeTokens.light.background),
      (
        FollowThemeTokens.light.onBrandPrimary,
        FollowThemeTokens.light.brandPrimary,
      ),
      (FollowThemeTokens.dark.textPrimary, FollowThemeTokens.dark.background),
      (
        FollowThemeTokens.dark.onBrandPrimary,
        FollowThemeTokens.dark.brandPrimary,
      ),
    ]) {
      expect(_contrastRatio(pair.$1, pair.$2), greaterThanOrEqualTo(4.5));
    }
    for (final tokens in [FollowThemeTokens.light, FollowThemeTokens.dark]) {
      for (final page in [tokens.background, tokens.surface]) {
        for (final color in [
          tokens.textSecondary,
          tokens.brandPrimary,
          tokens.error,
          tokens.offline,
        ]) {
          expect(_contrastRatio(color, page), greaterThanOrEqualTo(4.5));
        }
      }
    }
    for (final box in FollowThemeTokens.shelfBoxes) {
      expect(
        _contrastRatio(FollowThemeTokens.spinePaper, box),
        greaterThanOrEqualTo(4.5),
      );
    }
  });

  test('layout, icon, glass and motion tokens use the approved scales', () {
    final tokens = FollowThemeTokens.light;

    expect(tokens.spacing, const [4, 8, 12, 16, 24, 32, 48]);
    expect(tokens.radiusInput, 12);
    expect(tokens.radiusCard, 16);
    expect(tokens.radiusPanel, 24);
    expect(tokens.iconSizes, const [20, 24, 32]);
    expect(tokens.minimumTapTarget, 48);
    expect(tokens.glassLight.blurSigma, inInclusiveRange(12, 16));
    expect(tokens.glassStandard.blurSigma, inInclusiveRange(18, 24));
    expect(tokens.glassStrong.blurSigma, inInclusiveRange(24, 28));
    expect(tokens.motionFast, const Duration(milliseconds: 160));
    expect(tokens.motionStandard, const Duration(milliseconds: 240));
    expect(tokens.motionPalette, const Duration(milliseconds: 360));
  });

  test('copyWith and lerp preserve a complete animatable extension', () {
    final copied = FollowThemeTokens.light.copyWith(
      brandPrimary: const Color(0xFF123456),
    );
    final middle = FollowThemeTokens.light.lerp(FollowThemeTokens.dark, 0.5);

    expect(copied.brandPrimary, const Color(0xFF123456));
    expect(copied.background, FollowThemeTokens.light.background);
    expect(middle.background, isNot(FollowThemeTokens.light.background));
    expect(middle.glassStandard.blurSigma, greaterThan(0));
  });
}

double _contrastRatio(Color foreground, Color background) {
  final lighter = foreground.computeLuminance() > background.computeLuminance()
      ? foreground
      : background;
  final darker = identical(lighter, foreground) ? background : foreground;
  return (lighter.computeLuminance() + 0.05) /
      (darker.computeLuminance() + 0.05);
}
