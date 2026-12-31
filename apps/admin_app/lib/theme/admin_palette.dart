import 'package:flutter/material.dart';

/// Red Cyberpunk & Hacker Terminal palette for the Aegis Admin console.
///
/// Scoped exclusively to `admin_app`; the device app uses `packages/design_system`.
abstract class AdminPalette {
  // --- Core backgrounds ---------------------------------------------------
  static const Color bgPrimary = Color(0xFF08090D);
  static const Color bgSecondary = Color(0xFF11131A);
  static const Color bgElevated = Color(0xFF161923);
  static const Color bgTerminal = Color(0xE60B0D13);

  // --- Glass surfaces & borders -------------------------------------------
  static const Color glass = Color(0xBF11131A); // 75% #11131A
  static const Color glassStrong = Color(0xD9141720);
  static const Color glassBorder = Color(0x26FFFFFF); // subtle crisp glass edge
  static const Color glassRedBorder = Color(0x47FF1744);
  static const Color glassHighlight = Color(0x0DFFFFFF);

  // --- Accents ------------------------------------------------------------
  static const Color neonRed = Color(0xFFFF1744);
  static const Color electricRed = Color(0xFFD50032);
  static const Color cyan = Color(0xFF00E5FF);

  // --- Semantic statuses --------------------------------------------------
  static const Color success = cyan;
  static const Color online = Color(0xFF00E676);
  static const Color warning = Color(0xFFFFAB00);
  static const Color danger = neonRed;
  static const Color info = cyan;

  // --- Typography colors --------------------------------------------------
  static const Color textPrimary = Color(0xFFF5F5F7);
  static const Color textSecondary = Color(0xFFB8BCC8);
  static const Color textMuted = Color(0xFF9297A5);

  // --- Radii & spacing tokens ---------------------------------------------
  static const double radiusSm = 8;
  static const double radiusMd = 12;
  static const double radiusLg = 16;
  static const double radiusXl = 20;

  // --- Gradients ----------------------------------------------------------
  static const LinearGradient redGradient = LinearGradient(
    colors: [neonRed, electricRed],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );

  static const LinearGradient heroTextGradient = LinearGradient(
    colors: [textPrimary, Color(0xFFFF8A9D), neonRed],
    begin: Alignment.centerLeft,
    end: Alignment.centerRight,
  );

  static const LinearGradient panelGradient = LinearGradient(
    colors: [Color(0xCC141721), Color(0xB80E1017)],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );
}

/// Monospace typography helpers for terminal, telemetry, and technical badges.
abstract class AdminMono {
  static const String stack = 'monospace';

  static TextStyle code(
    BuildContext context, {
    Color? color,
    FontWeight weight = FontWeight.w500,
    double? size,
    double? letterSpacing,
  }) =>
      TextStyle(
        fontFamily: stack,
        color: color ?? AdminPalette.textSecondary,
        fontWeight: weight,
        fontSize: size ?? 12.5,
        letterSpacing: letterSpacing ?? 0.5,
        height: 1.45,
      );
}
