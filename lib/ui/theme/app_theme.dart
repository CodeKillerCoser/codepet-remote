import 'package:flutter/material.dart';

import '../layout/app_layout.dart';
import 'app_semantics.dart';
import 'app_typography.dart';

/// One theme factory for all screens, overlays and system brightness modes.
/// Minimalist neutral tech aesthetic calibrated to the 6-layer UI system:
/// 90/8/2 neutral-to-signal balance, 3-weight Chinese typography, >=7:1
/// secondary body contrast, charcoal elevation ladder in dark mode, and
/// monotonic hover < selected < press interaction states.
abstract final class AppTheme {
  static final light = _build(Brightness.light);
  static final dark = _build(Brightness.dark);

  static ThemeData _build(Brightness brightness) {
    final dark = brightness == Brightness.dark;
    final scheme = ColorScheme.fromSeed(
      seedColor: const Color(0xFF0D9488),
      brightness: brightness,
      dynamicSchemeVariant: DynamicSchemeVariant.neutral,
    );
    final onSurface = dark ? const Color(0xFFEEF0F5) : const Color(0xFF111318);
    final drawerSurface = dark ? const Color(0xFF13161C) : Colors.white;
    final selectedTile = Color.alphaBlend(
      onSurface.withValues(alpha: dark ? .12 : .075),
      drawerSurface,
    );
    final colors = scheme.copyWith(
      primary: dark ? const Color(0xFFEEF0F5) : const Color(0xFF111318),
      onPrimary: dark ? const Color(0xFF0E1015) : Colors.white,
      primaryContainer: dark
          ? const Color(0xFF232834)
          : const Color(0xFFECEFF4),
      onPrimaryContainer: onSurface,
      secondary: dark ? const Color(0xFF2DD4BF) : const Color(0xFF0D9488),
      onSecondary: dark ? const Color(0xFF042F2E) : Colors.white,
      secondaryContainer: selectedTile,
      onSecondaryContainer: onSurface,
      surface: dark ? const Color(0xFF0E1015) : const Color(0xFFF7F8FA),
      surfaceContainerLowest: dark ? const Color(0xFF0E1015) : Colors.white,
      surfaceContainerLow: dark
          ? const Color(0xFF161920)
          : const Color(0xFFEFF1F5),
      surfaceContainer: dark
          ? const Color(0xFF1C2029)
          : const Color(0xFFE7EAF0),
      surfaceContainerHigh: dark
          ? const Color(0xFF252A36)
          : const Color(0xFFDFE3EA),
      surfaceContainerHighest: dark
          ? const Color(0xFF2E3443)
          : const Color(0xFFD5DAE3),
      onSurface: onSurface,
      // Calibrated >= 7:1 against both page canvas and elevated cards.
      onSurfaceVariant: dark
          ? const Color(0xFFA3ABB8)
          : const Color(0xFF4B5360),
      // Calibrated >= 4.5:1 for secondary icons and subtle labels.
      outline: dark ? const Color(0xFF7C8596) : const Color(0xFF6E7787),
      outlineVariant: dark
          ? const Color(0xFF262B37)
          : const Color(0xFFE4E7EE),
      error: dark ? const Color(0xFFF87171) : const Color(0xFFDC2626),
      onError: dark ? const Color(0xFF450A0A) : Colors.white,
      errorContainer: dark
          ? const Color(0xFF2A1518)
          : const Color(0xFFFEF2F2),
      onErrorContainer: dark
          ? const Color(0xFFFCA5A5)
          : const Color(0xFF991B1B),
      shadow: Colors.black,
    );
    final base = ThemeData(useMaterial3: true, colorScheme: colors);
    final cardColor = dark ? const Color(0xFF161920) : Colors.white;
    final hairlineBorder = colors.outlineVariant.withValues(
      alpha: dark ? .85 : .75,
    );
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(AppLayout.radius),
    );
    final cardShape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(AppLayout.cardRadius),
      side: BorderSide(color: hairlineBorder),
    );
    final pillShape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(AppLayout.fullRadius),
    );
    final text = AppTypography.apply(base.textTheme, colors.onSurfaceVariant);
    return base.copyWith(
      textTheme: text,
      primaryTextTheme: AppTypography.apply(
        base.primaryTextTheme,
        colors.onPrimary,
      ),
      extensions: [AppSemantics.forBrightness(brightness)],
      scaffoldBackgroundColor: colors.surface,
      splashFactory: InkSparkle.splashFactory,
      // Unified transparent interaction ladder: hover < selected < press.
      hoverColor: onSurface.withValues(alpha: dark ? .06 : .045),
      highlightColor: onSurface.withValues(alpha: dark ? .18 : .13),
      splashColor: onSurface.withValues(alpha: dark ? .14 : .09),
      drawerTheme: DrawerThemeData(
        backgroundColor: drawerSurface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.horizontal(
            right: Radius.circular(AppLayout.composerRadius),
          ),
        ),
        width: AppLayout.drawerMaxWidth,
      ),
      iconTheme: IconThemeData(
        color: colors.onSurfaceVariant,
        size: AppLayout.iconSize,
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: colors.surface,
        foregroundColor: colors.onSurface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: text.titleLarge,
        iconTheme: IconThemeData(
          color: colors.onSurfaceVariant,
          size: AppLayout.iconSize,
        ),
      ),
      cardTheme: CardThemeData(
        color: cardColor,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: cardShape,
      ),
      dividerTheme: DividerThemeData(
        color: hairlineBorder,
        thickness: .5,
        space: 1,
      ),
      listTileTheme: ListTileThemeData(
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
        minTileHeight: 52,
        horizontalTitleGap: 12,
        iconColor: colors.onSurfaceVariant,
        selectedColor: colors.onSecondaryContainer,
        selectedTileColor: colors.secondaryContainer,
        titleTextStyle: text.bodyLarge?.copyWith(fontWeight: FontWeight.w500),
        subtitleTextStyle: text.bodySmall,
        shape: shape,
      ),
      switchTheme: SwitchThemeData(
        trackOutlineColor: WidgetStateProperty.all(Colors.transparent),
        trackOutlineWidth: WidgetStateProperty.all(0),
        thumbColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return colors.onPrimary;
          }
          return dark ? const Color(0xFFD5DAE3) : Colors.white;
        }),
        trackColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.disabled)) {
            return colors.surfaceContainerHigh;
          }
          if (states.contains(WidgetState.selected)) {
            return colors.primary;
          }
          return dark ? const Color(0xFF2E3443) : const Color(0xFFCFD4DF);
        }),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: dark ? const Color(0xFF1C2029) : Colors.white,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 14,
          vertical: 12,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppLayout.radius),
          borderSide: BorderSide(color: hairlineBorder),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppLayout.radius),
          borderSide: BorderSide(color: hairlineBorder),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppLayout.radius),
          borderSide: BorderSide(color: colors.primary, width: 1.2),
        ),
        hintStyle: text.bodyLarge?.copyWith(color: colors.onSurfaceVariant),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: colors.primary,
          foregroundColor: colors.onPrimary,
          disabledBackgroundColor: colors.surfaceContainerHigh,
          disabledForegroundColor: colors.onSurfaceVariant.withValues(alpha: .55),
          elevation: 0,
          textStyle: text.labelLarge?.copyWith(fontWeight: FontWeight.w600),
          minimumSize: const Size(0, AppLayout.controlHeight),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
          shape: pillShape,
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: colors.onSurface,
          side: BorderSide(color: hairlineBorder),
          textStyle: text.labelLarge?.copyWith(fontWeight: FontWeight.w500),
          minimumSize: const Size(0, AppLayout.controlHeight),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          shape: pillShape,
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: colors.onSurface,
          textStyle: text.labelLarge?.copyWith(fontWeight: FontWeight.w500),
          minimumSize: const Size(0, AppLayout.controlHeight),
          shape: pillShape,
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(
          foregroundColor: colors.onSurfaceVariant,
          minimumSize: const Size(42, 42),
        ),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: dark ? const Color(0xFF1C2029) : Colors.white,
        surfaceTintColor: Colors.transparent,
        elevation: 6,
        shadowColor: colors.shadow.withValues(alpha: dark ? .5 : .12),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppLayout.radius),
          side: BorderSide(color: hairlineBorder),
        ),
        textStyle: text.bodyMedium,
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: dark ? const Color(0xFF181C24) : Colors.white,
        surfaceTintColor: Colors.transparent,
        elevation: 8,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppLayout.composerRadius),
          side: BorderSide(color: hairlineBorder),
        ),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: dark ? const Color(0xFF161920) : Colors.white,
        surfaceTintColor: Colors.transparent,
        showDragHandle: true,
        dragHandleColor: colors.outline.withValues(alpha: .45),
        dragHandleSize: const Size(36, 4),
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(AppLayout.composerRadius),
          ),
        ),
      ),
      chipTheme: base.chipTheme.copyWith(
        labelStyle: text.labelLarge,
        shape: pillShape,
        side: BorderSide(color: hairlineBorder),
        backgroundColor: cardColor,
        selectedColor: colors.secondaryContainer,
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: dark ? const Color(0xFF252A36) : const Color(0xFF181B22),
        contentTextStyle: text.bodyMedium?.copyWith(color: Colors.white),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppLayout.radius),
        ),
      ),
    );
  }
}
