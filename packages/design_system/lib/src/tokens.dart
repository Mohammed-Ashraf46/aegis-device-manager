import 'package:flutter/material.dart';

/// Design tokens shared by both apps so a device owner and an admin see the
/// same visual language.
abstract class AegisTokens {
  static const double radiusSm = 8;
  static const double radiusMd = 14;
  static const double radiusLg = 22;

  static const double spaceXs = 4;
  static const double spaceSm = 8;
  static const double spaceMd = 16;
  static const double spaceLg = 24;
  static const double spaceXl = 32;

  static const double minTouchTarget = 48;

  // Brand palette — deep indigo with a teal accent, tuned for both schemes.
  static const Color seed = Color(0xFF3B5BDB);
  static const Color accent = Color(0xFF12B886);
  static const Color warning = Color(0xFFF08C00);
  static const Color danger = Color(0xFFE03131);
  static const Color neutralSurface = Color(0xFFF6F7FB);
  static const Color neutralDarkSurface = Color(0xFF0F1115);
}
