import 'package:flutter/material.dart';

import 'admin_palette.dart';

/// Ambient Red Cyberpunk backdrop: deep `#08090D` void canvas, controlled neon/electric
/// red corner ambient lighting, faint cyan accent depth, and a technical grid.
///
/// The decorative stack is isolated inside a [RepaintBoundary] so scrolling,
/// keyboard animations, and widget updates never re-rasterize the background.
class AmbientBackground extends StatelessWidget {
  const AmbientBackground({super.key, this.child});

  final Widget? child;

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        const Positioned.fill(
          child: RepaintBoundary(
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      AdminPalette.bgPrimary,
                      Color(0xFF0A0B11),
                      Color(0xFF0E0910),
                    ],
                  ),
                ),
                child: Stack(
                  children: [
                    Positioned(
                      top: -130,
                      right: -110,
                      child: _Glow(color: Color(0x2EFF1744), size: 380),
                    ),
                    Positioned(
                      bottom: -150,
                      left: -130,
                      child: _Glow(color: Color(0x26D50032), size: 420),
                    ),
                    Positioned(
                      top: 210,
                      left: -160,
                      child: _Glow(color: Color(0x1200E5FF), size: 280),
                    ),
                    Positioned.fill(child: GridOverlay()),
                  ],
                ),
              ),
            ),
          ),
        ),
        if (child != null) Positioned.fill(child: child!),
      ],
    );
  }
}

class _Glow extends StatelessWidget {
  const _Glow({required this.color, required this.size});

  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: DecoratedBox(
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: RadialGradient(
            colors: [color, Colors.transparent],
          ),
        ),
      ),
    );
  }
}

/// Fine technical grid overlay.
class GridOverlay extends StatelessWidget {
  const GridOverlay({super.key});

  @override
  Widget build(BuildContext context) {
    return CustomPaint(painter: _GridPainter());
  }
}

class _GridPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = AdminPalette.neonRed.withValues(alpha: 0.035)
      ..strokeWidth = 1;
    const step = 36.0;
    for (double x = 0; x <= size.width; x += step) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), paint);
    }
    for (double y = 0; y <= size.height; y += step) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
    }
  }

  @override
  bool shouldRepaint(covariant _GridPainter oldDelegate) => false;
}
