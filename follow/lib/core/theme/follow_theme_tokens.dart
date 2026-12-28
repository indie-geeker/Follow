import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';

@immutable
class GlassSpec {
  const GlassSpec({
    required this.blurSigma,
    required this.fill,
    required this.border,
  });

  final double blurSigma;
  final Color fill;
  final Color border;

  static GlassSpec lerp(GlassSpec a, GlassSpec b, double t) => GlassSpec(
    blurSigma: lerpDouble(a.blurSigma, b.blurSigma, t)!,
    fill: Color.lerp(a.fill, b.fill, t)!,
    border: Color.lerp(a.border, b.border, t)!,
  );
}

@immutable
class FollowThemeTokens extends ThemeExtension<FollowThemeTokens> {
  const FollowThemeTokens({
    required this.background,
    required this.surface,
    required this.surfaceElevated,
    required this.textPrimary,
    required this.textSecondary,
    required this.brandPrimary,
    required this.onBrandPrimary,
    required this.brandSecondary,
    required this.auroraCyan,
    required this.success,
    required this.warning,
    required this.error,
    required this.info,
    required this.offline,
    required this.outline,
    required this.plank,
    required this.plankEdge,
    required this.plankLip,
    required this.vinyl,
    required this.glassLight,
    required this.glassStandard,
    required this.glassStrong,
    this.spacing = const [4, 8, 12, 16, 24, 32, 48],
    this.iconSizes = const [20, 24, 32],
    this.radiusInput = 12,
    this.radiusCard = 16,
    this.radiusPanel = 24,
    this.minimumTapTarget = 48,
    this.motionFast = const Duration(milliseconds: 160),
    this.motionStandard = const Duration(milliseconds: 240),
    this.motionPalette = const Duration(milliseconds: 360),
  });

  final Color background;
  final Color surface;
  final Color surfaceElevated;
  final Color textPrimary;
  final Color textSecondary;
  final Color brandPrimary;
  final Color onBrandPrimary;
  final Color brandSecondary;
  final Color auroraCyan;
  final Color success;
  final Color warning;
  final Color error;
  final Color info;
  final Color offline;

  /// Quiet rings and hairlines around covers, the dock and dividers.
  final Color outline;

  /// The shelf board that a row of records stands on, its lit top edge and the
  /// shaded lip below it.
  final Color plank;
  final Color plankEdge;
  final Color plankLip;

  /// The record itself, behind its label or cover.
  final Color vinyl;
  final GlassSpec glassLight;
  final GlassSpec glassStandard;
  final GlassSpec glassStrong;
  final List<double> spacing;
  final List<double> iconSizes;
  final double radiusInput;
  final double radiusCard;
  final double radiusPanel;
  final double minimumTapTarget;
  final Duration motionFast;
  final Duration motionStandard;
  final Duration motionPalette;

  static const light = FollowThemeTokens(
    background: Color(0xFFEDF4F3),
    surface: Color(0xFFFBFDFC),
    surfaceElevated: Color(0xFFDFEAEA),
    textPrimary: Color(0xFF08262E),
    textSecondary: Color(0xFF45616A),
    brandPrimary: Color(0xFFBA4122),
    onBrandPrimary: Color(0xFFFFFFFF),
    brandSecondary: Color(0xFFA35A12),
    auroraCyan: Color(0xFF2F7F8C),
    success: Color(0xFF18794E),
    warning: Color(0xFF9A6700),
    error: Color(0xFFA3123F),
    info: Color(0xFF276EF1),
    offline: Color(0xFF5A7078),
    outline: Color(0xFFC3D5D6),
    plank: Color(0xFFBAD0D2),
    plankEdge: Color(0xFF7BA1A7),
    plankLip: Color(0xFF9DBABE),
    vinyl: Color(0xFF08262E),
    glassLight: GlassSpec(
      blurSigma: 14,
      fill: Color(0xD9FBFDFC),
      border: Color(0xA6FFFFFF),
    ),
    glassStandard: GlassSpec(
      blurSigma: 20,
      fill: Color(0xCCFBFDFC),
      border: Color(0xB8FFFFFF),
    ),
    glassStrong: GlassSpec(
      blurSigma: 26,
      fill: Color(0xE0FBFDFC),
      border: Color(0xCCFFFFFF),
    ),
  );

  static const dark = FollowThemeTokens(
    background: Color(0xFF08262E),
    surface: Color(0xFF0F3640),
    surfaceElevated: Color(0xFF17444F),
    textPrimary: Color(0xFFF1EFE6),
    textSecondary: Color(0xFFA9C0C2),
    brandPrimary: Color(0xFFFF8A66),
    onBrandPrimary: Color(0xFF08262E),
    brandSecondary: Color(0xFFFFB199),
    auroraCyan: Color(0xFF5B94A0),
    success: Color(0xFF5FD3A2),
    warning: Color(0xFFF5C451),
    error: Color(0xFFFFA3B5),
    info: Color(0xFF8BB8FF),
    offline: Color(0xFF9DB3B6),
    outline: Color(0xFF2C5A65),
    plank: Color(0xFF245662),
    plankEdge: Color(0xFF5B94A0),
    plankLip: Color(0xFF0F3640),
    vinyl: Color(0xFF04161B),
    glassLight: GlassSpec(
      blurSigma: 14,
      fill: Color(0x800F3640),
      border: Color(0x2EFFFFFF),
    ),
    glassStandard: GlassSpec(
      blurSigma: 20,
      fill: Color(0x940F3640),
      border: Color(0x3DFFFFFF),
    ),
    glassStrong: GlassSpec(
      blurSigma: 26,
      fill: Color(0xAD0F3640),
      border: Color(0x52FFFFFF),
    ),
  );

  /// Record spines keep their own colours in both themes, like real sleeves.
  /// These stand in when a track has no cover to take a colour from.
  static const spineFallbacks = <Color>[
    Color(0xFF2F6DB0),
    Color(0xFF8CCBF2),
    Color(0xFFF3A6B7),
    Color(0xFF8DB26A),
    Color(0xFF434BA8),
    Color(0xFFF47B20),
    Color(0xFF1F6B5F),
    Color(0xFFF1D9A6),
    Color(0xFFF2D14E),
  ];

  /// The made-up records on the invitation pages: four to the left of the
  /// cover and four to its right, each from the cover outwards. The small
  /// discs on the login page take their colours from here too.
  static const loginSpines = <Color>[
    Color(0xFF1F6B5F),
    Color(0xFFF2C14E),
    Color(0xFF2F6DB0),
    Color(0xFFE8432E),
    Color(0xFF8792F0),
    Color(0xFF8DB26A),
    Color(0xFFF47B20),
    Color(0xFFF1D9A6),
  ];

  /// The storage boxes on Home's empty shelves, the same in both themes. Text
  /// on them is [spinePaper].
  static const shelfBoxes = <Color>[
    Color(0xFF2F6683),
    Color(0xFF96365A),
    Color(0xFF6D4590),
  ];
  static const spineInk = Color(0xFF08262E);
  static const spinePaper = Color(0xFFFFFFFF);

  @override
  FollowThemeTokens copyWith({
    Color? background,
    Color? surface,
    Color? surfaceElevated,
    Color? textPrimary,
    Color? textSecondary,
    Color? brandPrimary,
    Color? onBrandPrimary,
    Color? brandSecondary,
    Color? auroraCyan,
    Color? success,
    Color? warning,
    Color? error,
    Color? info,
    Color? offline,
    Color? outline,
    Color? plank,
    Color? plankEdge,
    Color? plankLip,
    Color? vinyl,
    GlassSpec? glassLight,
    GlassSpec? glassStandard,
    GlassSpec? glassStrong,
    List<double>? spacing,
    List<double>? iconSizes,
    double? radiusInput,
    double? radiusCard,
    double? radiusPanel,
    double? minimumTapTarget,
    Duration? motionFast,
    Duration? motionStandard,
    Duration? motionPalette,
  }) => FollowThemeTokens(
    background: background ?? this.background,
    surface: surface ?? this.surface,
    surfaceElevated: surfaceElevated ?? this.surfaceElevated,
    textPrimary: textPrimary ?? this.textPrimary,
    textSecondary: textSecondary ?? this.textSecondary,
    brandPrimary: brandPrimary ?? this.brandPrimary,
    onBrandPrimary: onBrandPrimary ?? this.onBrandPrimary,
    brandSecondary: brandSecondary ?? this.brandSecondary,
    auroraCyan: auroraCyan ?? this.auroraCyan,
    success: success ?? this.success,
    warning: warning ?? this.warning,
    error: error ?? this.error,
    info: info ?? this.info,
    offline: offline ?? this.offline,
    outline: outline ?? this.outline,
    plank: plank ?? this.plank,
    plankEdge: plankEdge ?? this.plankEdge,
    plankLip: plankLip ?? this.plankLip,
    vinyl: vinyl ?? this.vinyl,
    glassLight: glassLight ?? this.glassLight,
    glassStandard: glassStandard ?? this.glassStandard,
    glassStrong: glassStrong ?? this.glassStrong,
    spacing: spacing ?? this.spacing,
    iconSizes: iconSizes ?? this.iconSizes,
    radiusInput: radiusInput ?? this.radiusInput,
    radiusCard: radiusCard ?? this.radiusCard,
    radiusPanel: radiusPanel ?? this.radiusPanel,
    minimumTapTarget: minimumTapTarget ?? this.minimumTapTarget,
    motionFast: motionFast ?? this.motionFast,
    motionStandard: motionStandard ?? this.motionStandard,
    motionPalette: motionPalette ?? this.motionPalette,
  );

  @override
  FollowThemeTokens lerp(covariant FollowThemeTokens? other, double t) {
    if (other == null) return this;
    return FollowThemeTokens(
      background: Color.lerp(background, other.background, t)!,
      surface: Color.lerp(surface, other.surface, t)!,
      surfaceElevated: Color.lerp(surfaceElevated, other.surfaceElevated, t)!,
      textPrimary: Color.lerp(textPrimary, other.textPrimary, t)!,
      textSecondary: Color.lerp(textSecondary, other.textSecondary, t)!,
      brandPrimary: Color.lerp(brandPrimary, other.brandPrimary, t)!,
      onBrandPrimary: Color.lerp(onBrandPrimary, other.onBrandPrimary, t)!,
      brandSecondary: Color.lerp(brandSecondary, other.brandSecondary, t)!,
      auroraCyan: Color.lerp(auroraCyan, other.auroraCyan, t)!,
      success: Color.lerp(success, other.success, t)!,
      warning: Color.lerp(warning, other.warning, t)!,
      error: Color.lerp(error, other.error, t)!,
      info: Color.lerp(info, other.info, t)!,
      offline: Color.lerp(offline, other.offline, t)!,
      outline: Color.lerp(outline, other.outline, t)!,
      plank: Color.lerp(plank, other.plank, t)!,
      plankEdge: Color.lerp(plankEdge, other.plankEdge, t)!,
      plankLip: Color.lerp(plankLip, other.plankLip, t)!,
      vinyl: Color.lerp(vinyl, other.vinyl, t)!,
      glassLight: GlassSpec.lerp(glassLight, other.glassLight, t),
      glassStandard: GlassSpec.lerp(glassStandard, other.glassStandard, t),
      glassStrong: GlassSpec.lerp(glassStrong, other.glassStrong, t),
      spacing: t < 0.5 ? spacing : other.spacing,
      iconSizes: t < 0.5 ? iconSizes : other.iconSizes,
      radiusInput: lerpDouble(radiusInput, other.radiusInput, t)!,
      radiusCard: lerpDouble(radiusCard, other.radiusCard, t)!,
      radiusPanel: lerpDouble(radiusPanel, other.radiusPanel, t)!,
      minimumTapTarget: lerpDouble(
        minimumTapTarget,
        other.minimumTapTarget,
        t,
      )!,
      motionFast: _lerpDuration(motionFast, other.motionFast, t),
      motionStandard: _lerpDuration(motionStandard, other.motionStandard, t),
      motionPalette: _lerpDuration(motionPalette, other.motionPalette, t),
    );
  }
}

Duration _lerpDuration(Duration a, Duration b, double t) => Duration(
  microseconds: lerpDouble(a.inMicroseconds, b.inMicroseconds, t)!.round(),
);

extension FollowThemeTokensContext on BuildContext {
  FollowThemeTokens get followTokens =>
      Theme.of(this).extension<FollowThemeTokens>() ??
      (Theme.of(this).brightness == Brightness.dark
          ? FollowThemeTokens.dark
          : FollowThemeTokens.light);
}
