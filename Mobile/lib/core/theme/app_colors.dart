import 'package:flutter/material.dart';

/// Centralized color tokens for Pro PC Remote's monochrome slate palette.
class AppColors {
  static const Color background = Color(0xFF090A0D);
  static const Color surface = Color(0xFF14161C);
  static const Color surfaceDark = Color(0xFF101217);

  static const Color primary = Color(0xFFF4F4F5);
  static const Color onPrimary = Color(0xFF090A0D);
  static const Color secondary = Color(0xFFA1A1AA);
  static const Color success = Color(0xFF22C55E);
  static const Color error = Color(0xFFEF4444);

  static const Color textPrimary = Color(0xFFF4F4F5);
  static const Color textSecondary = Color(0xFFA1A1AA);
  static const Color textMuted = Color(0xFF71717A);
  static const Color textDark = Color(0xFF52525B);

  static const Color borderLight = Color(0x12FFFFFF);
  static const Color borderMedium = Color(0x24FFFFFF);
  static const Color overlayLight = Color(0x0AFFFFFF);
  static const Color primaryOverlay = Color(0x1AFFFFFF);
  static const Color secondaryOverlay = Color(0x1AA1A1AA);
}

@immutable
class AppPalette extends ThemeExtension<AppPalette> {
  final Color background;
  final Color surface;
  final Color surfaceInset;
  final Color primary;
  final Color onPrimary;
  final Color secondary;
  final Color success;
  final Color error;
  final Color textPrimary;
  final Color textSecondary;
  final Color textMuted;
  final Color textDisabled;
  final Color border;
  final Color borderStrong;
  final Color overlay;
  final Color primaryTint;

  const AppPalette({
    required this.background,
    required this.surface,
    required this.surfaceInset,
    required this.primary,
    required this.onPrimary,
    required this.secondary,
    required this.success,
    required this.error,
    required this.textPrimary,
    required this.textSecondary,
    required this.textMuted,
    required this.textDisabled,
    required this.border,
    required this.borderStrong,
    required this.overlay,
    required this.primaryTint,
  });

  static const AppPalette dark = AppPalette(
    background: Color(0xFF090A0D),
    surface: Color(0xFF14161C),
    surfaceInset: Color(0xFF1C1F27),
    primary: Color(0xFFF4F4F5),
    onPrimary: Color(0xFF090A0D),
    secondary: Color(0xFFA1A1AA),
    success: Color(0xFF22C55E),
    error: Color(0xFFEF4444),
    textPrimary: Color(0xFFF4F4F5),
    textSecondary: Color(0xFFA1A1AA),
    textMuted: Color(0xFF71717A),
    textDisabled: Color(0xFF52525B),
    border: Color(0x12FFFFFF),
    borderStrong: Color(0x24FFFFFF),
    overlay: Color(0x0AFFFFFF),
    primaryTint: Color(0x18FFFFFF),
  );

  static const AppPalette light = AppPalette(
    background: Color(0xFFF4F4F6),
    surface: Color(0xFFFFFFFF),
    surfaceInset: Color(0xFFEAECEF),
    primary: Color(0xFF18181B),
    onPrimary: Color(0xFFFFFFFF),
    secondary: Color(0xFF52525B),
    success: Color(0xFF16A34A),
    error: Color(0xFFDC2626),
    textPrimary: Color(0xFF09090B),
    textSecondary: Color(0xFF3F3F46),
    textMuted: Color(0xFF71717A),
    textDisabled: Color(0xFFA1A1AA),
    border: Color(0x1209090B),
    borderStrong: Color(0x2409090B),
    overlay: Color(0x0A09090B),
    primaryTint: Color(0x1218181B),
  );

  @override
  AppPalette copyWith({
    Color? background,
    Color? surface,
    Color? surfaceInset,
    Color? primary,
    Color? onPrimary,
    Color? secondary,
    Color? success,
    Color? error,
    Color? textPrimary,
    Color? textSecondary,
    Color? textMuted,
    Color? textDisabled,
    Color? border,
    Color? borderStrong,
    Color? overlay,
    Color? primaryTint,
  }) {
    return AppPalette(
      background: background ?? this.background,
      surface: surface ?? this.surface,
      surfaceInset: surfaceInset ?? this.surfaceInset,
      primary: primary ?? this.primary,
      onPrimary: onPrimary ?? this.onPrimary,
      secondary: secondary ?? this.secondary,
      success: success ?? this.success,
      error: error ?? this.error,
      textPrimary: textPrimary ?? this.textPrimary,
      textSecondary: textSecondary ?? this.textSecondary,
      textMuted: textMuted ?? this.textMuted,
      textDisabled: textDisabled ?? this.textDisabled,
      border: border ?? this.border,
      borderStrong: borderStrong ?? this.borderStrong,
      overlay: overlay ?? this.overlay,
      primaryTint: primaryTint ?? this.primaryTint,
    );
  }

  @override
  AppPalette lerp(covariant ThemeExtension<AppPalette>? other, double t) {
    if (other is! AppPalette) return this;
    return AppPalette(
      background: Color.lerp(background, other.background, t)!,
      surface: Color.lerp(surface, other.surface, t)!,
      surfaceInset: Color.lerp(surfaceInset, other.surfaceInset, t)!,
      primary: Color.lerp(primary, other.primary, t)!,
      onPrimary: Color.lerp(onPrimary, other.onPrimary, t)!,
      secondary: Color.lerp(secondary, other.secondary, t)!,
      success: Color.lerp(success, other.success, t)!,
      error: Color.lerp(error, other.error, t)!,
      textPrimary: Color.lerp(textPrimary, other.textPrimary, t)!,
      textSecondary: Color.lerp(textSecondary, other.textSecondary, t)!,
      textMuted: Color.lerp(textMuted, other.textMuted, t)!,
      textDisabled: Color.lerp(textDisabled, other.textDisabled, t)!,
      border: Color.lerp(border, other.border, t)!,
      borderStrong: Color.lerp(borderStrong, other.borderStrong, t)!,
      overlay: Color.lerp(overlay, other.overlay, t)!,
      primaryTint: Color.lerp(primaryTint, other.primaryTint, t)!,
    );
  }
}

extension AppPaletteContext on BuildContext {
  AppPalette get palette => Theme.of(this).extension<AppPalette>() ?? AppPalette.dark;
}
