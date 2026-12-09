import 'package:flutter/material.dart';

/// Explicit type scale shared by all Material components and semantic roles.
/// Strictly converged to 3 font weights (400 / 500 / 600) for crisp Chinese
/// rendering; Flutter's system TextScaler remains untouched.
abstract final class AppTypography {
  static const pageTitle = 20.0;
  static const title = 16.0;
  static const chatBody = 15.0;
  static const body = 14.0;
  static const largeBody = 16.0;
  static const sectionLabel = 13.0;
  static const caption = 12.0;
  static const compactLabel = 11.0;

  static TextTheme apply(TextTheme base, Color muted) => base.copyWith(
    displayLarge: base.displayLarge?.copyWith(
      fontSize: 57,
      fontWeight: FontWeight.w600,
      letterSpacing: -0.6,
    ),
    displayMedium: base.displayMedium?.copyWith(
      fontSize: 45,
      fontWeight: FontWeight.w600,
      letterSpacing: -0.4,
    ),
    displaySmall: base.displaySmall?.copyWith(
      fontSize: 36,
      fontWeight: FontWeight.w600,
      letterSpacing: -0.3,
    ),
    headlineLarge: base.headlineLarge?.copyWith(
      fontSize: 32,
      fontWeight: FontWeight.w600,
      letterSpacing: -0.4,
    ),
    headlineMedium: base.headlineMedium?.copyWith(
      fontSize: 28,
      fontWeight: FontWeight.w600,
      letterSpacing: -0.3,
    ),
    headlineSmall: base.headlineSmall?.copyWith(
      fontSize: 22,
      fontWeight: FontWeight.w600,
      letterSpacing: -0.35,
      height: 1.25,
    ),
    titleLarge: base.titleLarge?.copyWith(
      fontSize: pageTitle,
      fontWeight: FontWeight.w600,
      letterSpacing: -0.3,
      height: 1.25,
    ),
    titleMedium: base.titleMedium?.copyWith(
      fontSize: title,
      fontWeight: FontWeight.w600,
      letterSpacing: -0.2,
      height: 1.3,
    ),
    titleSmall: base.titleSmall?.copyWith(
      fontSize: body,
      fontWeight: FontWeight.w600,
      letterSpacing: -0.1,
      height: 1.35,
    ),
    bodyLarge: base.bodyLarge?.copyWith(
      fontSize: largeBody,
      fontWeight: FontWeight.w400,
      height: 1.45,
      letterSpacing: -0.1,
    ),
    bodyMedium: base.bodyMedium?.copyWith(
      fontSize: body,
      fontWeight: FontWeight.w400,
      height: 1.45,
    ),
    bodySmall: base.bodySmall?.copyWith(
      fontSize: caption,
      fontWeight: FontWeight.w400,
      height: 1.4,
      color: muted,
    ),
    labelLarge: base.labelLarge?.copyWith(
      fontSize: body,
      fontWeight: FontWeight.w500,
    ),
    labelMedium: base.labelMedium?.copyWith(
      fontSize: caption,
      fontWeight: FontWeight.w500,
    ),
    labelSmall: base.labelSmall?.copyWith(
      fontSize: compactLabel,
      fontWeight: FontWeight.w500,
    ),
  );
}
