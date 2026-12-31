import 'package:flutter/material.dart';

import 'admin_palette.dart';

/// Material 3 dark theme for the Aegis Admin console.
///
/// Uses a transparent scaffold background so [AmbientBackground] provides the
/// `#08090D` canvas, ambient red lighting, and technical grid beneath every route.
abstract class AegisAdminTheme {
  static ThemeData build() {
    const scheme = ColorScheme.dark(
      primary: AdminPalette.neonRed,
      onPrimary: AdminPalette.textPrimary,
      primaryContainer: Color(0xFF3A0716),
      onPrimaryContainer: Color(0xFFFF8FA3),
      secondary: AdminPalette.cyan,
      onSecondary: Color(0xFF041E24),
      secondaryContainer: Color(0xFF072B33),
      onSecondaryContainer: AdminPalette.cyan,
      tertiary: AdminPalette.electricRed,
      onTertiary: AdminPalette.textPrimary,
      tertiaryContainer: Color(0xFF2D0511),
      onTertiaryContainer: Color(0xFFFF7A93),
      error: AdminPalette.neonRed,
      onError: AdminPalette.textPrimary,
      errorContainer: Color(0xFF3D0614),
      onErrorContainer: Color(0xFFFF9EB0),
      surface: AdminPalette.bgSecondary,
      onSurface: AdminPalette.textPrimary,
      surfaceContainerLowest: AdminPalette.bgPrimary,
      surfaceContainerLow: Color(0xFF0D0F15),
      surfaceContainer: AdminPalette.bgSecondary,
      surfaceContainerHigh: AdminPalette.bgElevated,
      surfaceContainerHighest: Color(0xFF1C202D),
      onSurfaceVariant: AdminPalette.textMuted,
      outline: Color(0xFF2A2F3D),
      outlineVariant: Color(0xFF1E222E),
      shadow: Colors.black,
      inverseSurface: AdminPalette.textPrimary,
      onInverseSurface: AdminPalette.bgPrimary,
      inversePrimary: AdminPalette.electricRed,
      surfaceTint: AdminPalette.neonRed,
      scrim: Colors.black,
    );

    final base = ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      colorScheme: scheme,
      scaffoldBackgroundColor: Colors.transparent,
      canvasColor: AdminPalette.bgPrimary,
      visualDensity: VisualDensity.standard,
      splashFactory: InkRipple.splashFactory,
      textSelectionTheme: TextSelectionThemeData(
        cursorColor: AdminPalette.neonRed,
        selectionColor: AdminPalette.neonRed.withValues(alpha: 0.28),
        selectionHandleColor: AdminPalette.neonRed,
      ),
    );

    return base.copyWith(
      textTheme: _textTheme(base.textTheme),
      appBarTheme: const AppBarTheme(
        centerTitle: false,
        elevation: 0,
        scrolledUnderElevation: 0,
        backgroundColor: Colors.transparent,
        foregroundColor: AdminPalette.textPrimary,
        titleTextStyle: TextStyle(
          fontSize: 17,
          fontWeight: FontWeight.w700,
          color: AdminPalette.textPrimary,
          letterSpacing: -0.2,
        ),
        iconTheme: IconThemeData(color: AdminPalette.textSecondary),
      ),
      cardTheme: CardThemeData(
        elevation: 0,
        margin: EdgeInsets.zero,
        color: AdminPalette.glass,
        shadowColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AdminPalette.radiusLg),
          side: const BorderSide(color: AdminPalette.glassBorder),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: AdminPalette.bgSecondary,
        surfaceTintColor: Colors.transparent,
        elevation: 24,
        shadowColor: AdminPalette.neonRed.withValues(alpha: 0.16),
        actionsPadding: const EdgeInsets.fromLTRB(20, 4, 20, 18),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AdminPalette.radiusXl),
          side: BorderSide(color: AdminPalette.neonRed.withValues(alpha: 0.32)),
        ),
        titleTextStyle: const TextStyle(
          fontSize: 18,
          fontWeight: FontWeight.w700,
          color: AdminPalette.textPrimary,
        ),
        contentTextStyle: const TextStyle(
          fontSize: 14,
          color: AdminPalette.textMuted,
          height: 1.5,
        ),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: AdminPalette.bgSecondary,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          side: BorderSide(color: AdminPalette.neonRed.withValues(alpha: 0.3)),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: AdminPalette.bgPrimary.withValues(alpha: 0.72),
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
        hintStyle: const TextStyle(color: AdminPalette.textMuted, fontSize: 14),
        labelStyle: const TextStyle(color: AdminPalette.textMuted, fontSize: 14),
        floatingLabelStyle: const TextStyle(
          color: AdminPalette.neonRed,
          fontWeight: FontWeight.w600,
        ),
        prefixIconColor: AdminPalette.textMuted,
        suffixIconColor: AdminPalette.textMuted,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AdminPalette.radiusMd),
          borderSide: const BorderSide(color: AdminPalette.glassBorder),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AdminPalette.radiusMd),
          borderSide: const BorderSide(color: AdminPalette.glassBorder),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AdminPalette.radiusMd),
          borderSide: const BorderSide(color: AdminPalette.neonRed, width: 1.6),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AdminPalette.radiusMd),
          borderSide: const BorderSide(color: AdminPalette.neonRed),
        ),
        focusedErrorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AdminPalette.radiusMd),
          borderSide: const BorderSide(color: AdminPalette.neonRed, width: 1.8),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: AdminPalette.neonRed,
          foregroundColor: AdminPalette.textPrimary,
          disabledBackgroundColor: AdminPalette.bgElevated,
          disabledForegroundColor: AdminPalette.textMuted,
          minimumSize: const Size(88, 44),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
          elevation: 0,
          shadowColor: Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AdminPalette.radiusMd),
          ),
          textStyle: const TextStyle(
            fontWeight: FontWeight.w700,
            fontSize: 14,
            letterSpacing: 0.4,
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: AdminPalette.textPrimary,
          minimumSize: const Size(88, 44),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
          side: BorderSide(color: AdminPalette.neonRed.withValues(alpha: 0.45)),
          backgroundColor: AdminPalette.neonRed.withValues(alpha: 0.06),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AdminPalette.radiusMd),
          ),
          textStyle: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: AdminPalette.cyan,
          textStyle: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5),
        ),
      ),
      chipTheme: ChipThemeData(
        labelStyle: const TextStyle(
          color: AdminPalette.textPrimary,
          fontWeight: FontWeight.w600,
          fontSize: 12.5,
        ),
        backgroundColor: AdminPalette.bgElevated,
        side: const BorderSide(color: AdminPalette.glassBorder),
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(10)),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      ),
      navigationBarTheme: NavigationBarThemeData(
        height: 70,
        backgroundColor: AdminPalette.bgSecondary.withValues(alpha: 0.94),
        surfaceTintColor: Colors.transparent,
        indicatorColor: AdminPalette.neonRed.withValues(alpha: 0.16),
        indicatorShape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: AdminPalette.neonRed.withValues(alpha: 0.35)),
        ),
        labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
        labelTextStyle: WidgetStateProperty.resolveWith(
          (states) => TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w600,
            letterSpacing: 0.4,
            color: states.contains(WidgetState.selected)
                ? AdminPalette.neonRed
                : AdminPalette.textMuted,
          ),
        ),
        iconTheme: WidgetStateProperty.resolveWith(
          (states) => IconThemeData(
            size: 22,
            color: states.contains(WidgetState.selected)
                ? AdminPalette.neonRed
                : AdminPalette.textMuted,
          ),
        ),
      ),
      listTileTheme: const ListTileThemeData(
        contentPadding: EdgeInsets.symmetric(horizontal: 16, vertical: 4),
        iconColor: AdminPalette.textMuted,
        titleTextStyle: TextStyle(
          color: AdminPalette.textPrimary,
          fontWeight: FontWeight.w600,
          fontSize: 14.5,
        ),
        subtitleTextStyle: TextStyle(color: AdminPalette.textMuted, fontSize: 12.5),
      ),
      dividerTheme: const DividerThemeData(
        color: AdminPalette.glassBorder,
        thickness: 1,
        space: 1,
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: AdminPalette.bgElevated,
        contentTextStyle: const TextStyle(color: AdminPalette.textPrimary),
        actionTextColor: AdminPalette.cyan,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: AdminPalette.neonRed.withValues(alpha: 0.35)),
        ),
      ),
      progressIndicatorTheme: const ProgressIndicatorThemeData(
        color: AdminPalette.neonRed,
        linearTrackColor: AdminPalette.bgElevated,
        circularTrackColor: AdminPalette.bgElevated,
      ),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: AdminPalette.neonRed,
        foregroundColor: AdminPalette.textPrimary,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: Colors.white.withValues(alpha: 0.16)),
        ),
      ),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: AdminPalette.bgElevated,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: AdminPalette.glassBorder),
        ),
        textStyle: const TextStyle(color: AdminPalette.textPrimary, fontSize: 12),
      ),
    );
  }

  static TextTheme _textTheme(TextTheme base) {
    const primary = AdminPalette.textPrimary;
    const muted = AdminPalette.textMuted;
    return base
        .copyWith(
          headlineLarge: base.headlineLarge?.copyWith(
            color: primary,
            fontWeight: FontWeight.w800,
            letterSpacing: -1.1,
          ),
          headlineMedium: base.headlineMedium?.copyWith(
            color: primary,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.7,
          ),
          headlineSmall: base.headlineSmall?.copyWith(
            color: primary,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.4,
          ),
          titleLarge: base.titleLarge?.copyWith(color: primary, fontWeight: FontWeight.w700),
          titleMedium: base.titleMedium?.copyWith(color: primary, fontWeight: FontWeight.w700),
          titleSmall: base.titleSmall?.copyWith(color: primary, fontWeight: FontWeight.w700),
          bodyLarge: base.bodyLarge?.copyWith(color: primary),
          bodyMedium: base.bodyMedium?.copyWith(color: primary),
          bodySmall: base.bodySmall?.copyWith(color: muted, height: 1.45),
          labelLarge: base.labelLarge?.copyWith(color: primary, fontWeight: FontWeight.w700),
          labelMedium: base.labelMedium?.copyWith(color: muted),
          labelSmall: base.labelSmall?.copyWith(color: muted, letterSpacing: 0.5),
        )
        .apply(
          fontFamily: 'Roboto',
          bodyColor: primary,
          displayColor: primary,
        );
  }
}
