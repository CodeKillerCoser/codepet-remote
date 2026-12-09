import 'package:flutter/material.dart';

import 'app_typography.dart';

/// App-specific roles beyond Material's ColorScheme. Kept in ThemeData so
/// brightness changes and animated theme transitions update every consumer.
@immutable
class AppSemantics extends ThemeExtension<AppSemantics> {
  const AppSemantics({
    required this.success,
    required this.warning,
    required this.unread,
  });
  final Color success, warning, unread;

  factory AppSemantics.forBrightness(Brightness brightness) {
    final dark = brightness == Brightness.dark;
    return AppSemantics(
      success: dark ? const Color(0xFF34D399) : const Color(0xFF0E7A4B),
      warning: dark ? const Color(0xFFF5B747) : const Color(0xFFB45309),
      unread: dark ? const Color(0xFF38BDF8) : const Color(0xFF026AA2),
    );
  }

  @override
  AppSemantics copyWith({Color? success, Color? warning, Color? unread}) =>
      AppSemantics(
        success: success ?? this.success,
        warning: warning ?? this.warning,
        unread: unread ?? this.unread,
      );

  @override
  AppSemantics lerp(covariant AppSemantics? other, double t) => other == null
      ? this
      : AppSemantics(
          success: Color.lerp(success, other.success, t)!,
          warning: Color.lerp(warning, other.warning, t)!,
          unread: Color.lerp(unread, other.unread, t)!,
        );
}

extension AppThemeRoles on ThemeData {
  AppSemantics get semantics =>
      extension<AppSemantics>() ?? AppSemantics.forBrightness(brightness);

  /// Restrained CodePet teal accent for subtle brand indicators & icons.
  Color get brandAccent => brightness == Brightness.dark
      ? const Color(0xFF2DD4BF)
      : const Color(0xFF0D9488);

  /// Elevated grouped surface that sits cleanly above the page canvas.
  Color get elevatedSurface => brightness == Brightness.dark
      ? const Color(0xFF161920)
      : Colors.white;

  /// Higher-elevation floating surface for composer, sheets, and popovers.
  Color get floatingSurface => brightness == Brightness.dark
      ? const Color(0xFF1C2029)
      : Colors.white;

  /// Subtle neutral tint for icon badges, count badges, and soft tool rows.
  Color get badgeSurface => brightness == Brightness.dark
      ? colorScheme.surfaceContainerHigh
      : colorScheme.surfaceContainerLow;

  /// Unified borderless selected surface (strictly monotonic: hover < selected < press).
  Color get selectedSurface => colorScheme.secondaryContainer;

  Color get errorSurface => Color.alphaBlend(
    colorScheme.error.withValues(alpha: brightness == Brightness.dark ? .14 : .06),
    elevatedSurface,
  );
  Color get errorBorder =>
      colorScheme.error.withValues(alpha: brightness == Brightness.dark ? .26 : .18);
  Color get approvalSurface => Color.alphaBlend(
    semantics.warning.withValues(alpha: brightness == Brightness.dark ? .14 : .08),
    elevatedSurface,
  );
  Color get approvalBorder =>
      semantics.warning.withValues(alpha: brightness == Brightness.dark ? .28 : .22);
  Color get subtleBorder => colorScheme.outlineVariant.withValues(
    alpha: brightness == Brightness.dark ? .85 : .75,
  );
  Color get secondaryActionIcon =>
      colorScheme.onSurfaceVariant.withValues(alpha: .65);
  Color get selectedOutline =>
      colorScheme.primary.withValues(alpha: brightness == Brightness.dark ? .30 : .18);
  Color get overlayShadow => colorScheme.shadow.withValues(
    alpha: brightness == Brightness.dark ? .45 : .09,
  );
  Color get composerShadow => colorScheme.shadow.withValues(
    alpha: brightness == Brightness.dark ? .38 : .06,
  );
  Color get overlayOutline => colorScheme.outlineVariant;

  Color statusPillBackground(Color tone) => Color.alphaBlend(
    tone.withValues(alpha: brightness == Brightness.dark ? .15 : .10),
    elevatedSurface,
  );

  // Strictly 3 font weights across all roles: w400, w500, w600.
  TextStyle get statusLabel =>
      textTheme.labelMedium!.copyWith(fontWeight: FontWeight.w500);
  TextStyle get sectionHeader => textTheme.labelMedium!.copyWith(
    fontSize: AppTypography.sectionLabel,
    fontWeight: FontWeight.w600,
    letterSpacing: 0.1,
    color: colorScheme.onSurfaceVariant,
  );
  TextStyle get timestampText => textTheme.bodySmall!.copyWith(
    fontFeatures: const [FontFeature.tabularFigures()],
    color: colorScheme.onSurfaceVariant,
  );
  TextStyle get badgeText => textTheme.labelSmall!.copyWith(
    fontWeight: FontWeight.w500,
    fontFeatures: const [FontFeature.tabularFigures()],
    color: colorScheme.onSurfaceVariant,
  );
  TextStyle get pathText => textTheme.bodySmall!.copyWith(
    fontFamily: 'monospace',
    fontFeatures: const [FontFeature.tabularFigures()],
    color: colorScheme.onSurfaceVariant,
  );
  TextStyle get chatMessageBody => textTheme.bodyLarge!.copyWith(
    fontSize: AppTypography.chatBody,
    fontWeight: FontWeight.w400,
    height: 1.58,
    letterSpacing: -0.05,
    color: colorScheme.onSurface,
  );
  TextStyle get pillLabel => textTheme.labelMedium!.copyWith(
    fontSize: AppTypography.sectionLabel,
    fontWeight: FontWeight.w500,
  );
  TextStyle get trafficLabel =>
      textTheme.labelSmall!.copyWith(fontWeight: FontWeight.w600);
  TextStyle get trafficBody =>
      textTheme.bodySmall!.copyWith(fontWeight: FontWeight.w600);
  TextStyle get bodyEmphasis =>
      textTheme.bodyMedium!.copyWith(fontWeight: FontWeight.w500);
  TextStyle get bodyStrong =>
      textTheme.bodyMedium!.copyWith(fontWeight: FontWeight.w600);
  TextStyle get titleStrong =>
      textTheme.titleMedium!.copyWith(fontWeight: FontWeight.w600);
  TextStyle get titleRegular =>
      textTheme.titleMedium!.copyWith(fontWeight: FontWeight.w500);
  TextStyle get labelStrong =>
      textTheme.labelLarge!.copyWith(fontWeight: FontWeight.w600);
  TextStyle get codeText =>
      textTheme.bodyMedium!.copyWith(fontFamily: 'monospace', height: 1.48);
  TextStyle get toastText =>
      textTheme.bodyMedium!.copyWith(decoration: TextDecoration.none);
  TextStyle get errorText =>
      textTheme.bodyMedium!.copyWith(color: colorScheme.error);
  TextStyle get mutedText =>
      textTheme.bodyMedium!.copyWith(color: colorScheme.onSurfaceVariant);
  TextStyle get mutedCaption =>
      textTheme.bodySmall!.copyWith(color: colorScheme.onSurfaceVariant);
}

/// Shared rendering strengths, separate from layout dimensions.
abstract final class AppEffects {
  static const toastShadowOpacity = .14;
  static const toastSurfaceOpacity = .06;
  static const toastBorderOpacity = .24;
}
