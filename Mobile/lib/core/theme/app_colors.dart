import 'package:flutter/material.dart';

/// Centralized color tokens for Pro PC Remote's precision control-deck palette.
class AppColors {
  static const Color background = Color(0xFF0E1013);
  static const Color surface = Color(0xFF16191F);
  static const Color surfaceDark = Color(0xFF111318);

  static const Color primary = Color(0xFF3B82F6);
  static const Color secondary = Color(0xFFF59E0B);
  static const Color success = Color(0xFF22C55E);
  static const Color error = Color(0xFFEF4444);

  static const Color textPrimary = Color(0xFFF3F4F6);
  static const Color textSecondary = Color(0xFFB0B7C3);
  static const Color textMuted = Color(0xFF7D8593);
  static const Color textDark = Color(0xFF4B5563);

  static const Color borderLight = Color(0x14FFFFFF);
  static const Color borderMedium = Color(0x24FFFFFF);
  static const Color overlayLight = Color(0x0AFFFFFF);
  static const Color primaryOverlay = Color(0x293B82F6);
  static const Color secondaryOverlay = Color(0x29F59E0B);
}

@immutable
class AppPalette extends ThemeExtension<AppPalette> {
  final Color background;
  final Color surface;
  final Color surfaceInset;
  final Color primary;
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
    background: Color(0xFF0E1013),
    surface: Color(0xFF16191F),
    surfaceInset: Color(0xFF111318),
    primary: Color(0xFF3B82F6),
    secondary: Color(0xFFF59E0B),
    success: Color(0xFF22C55E),
    error: Color(0xFFEF4444),
    textPrimary: Color(0xFFF3F4F6),
    textSecondary: Color(0xFFB0B7C3),
    textMuted: Color(0xFF7D8593),
    textDisabled: Color(0xFF4B5563),
    border: Color(0x14FFFFFF),
    borderStrong: Color(0x24FFFFFF),
    overlay: Color(0x0AFFFFFF),
    primaryTint: Color(0x293B82F6),
  );

  static const AppPalette light = AppPalette(
    background: Color(0xFFF1F5F9),
    surface: Color(0xFFFFFFFF),
    surfaceInset: Color(0xFFE2E8F0),
    primary: Color(0xFF2563EB),
    secondary: Color(0xFFD97706),
    success: Color(0xFF16A34A),
    error: Color(0xFFDC2626),
    textPrimary: Color(0xFF0F172A),
    textSecondary: Color(0xFF475569),
    textMuted: Color(0xFF64748B),
    textDisabled: Color(0xFF94A3B8),
    border: Color(0x1A0F172A),
    borderStrong: Color(0x330F172A),
    overlay: Color(0x0A0F172A),
    primaryTint: Color(0x1F2563EB),
  );

  @override
  AppPalette copyWith({
    Color? background,
    Color? surface,
    Color? surfaceInset,
    Color? primary,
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
