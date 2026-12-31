import 'dart:async';

import 'package:flutter/material.dart';

import '../theme/admin_palette.dart';

/// Decorative Hacker Terminal panel (visual only — executes no system commands).
///
/// Features monospace typography, subtle cached scanlines, a live status pill,
/// animated line reveal, and an isolated blinking cursor inside [RepaintBoundary].
class DecorativeTerminal extends StatefulWidget {
  const DecorativeTerminal({
    super.key,
    this.title = 'SYS://AEGIS.CORE · MONITOR',
    this.height = 164,
  });

  final String title;
  final double height;

  @override
  State<DecorativeTerminal> createState() => _DecorativeTerminalState();
}

class _DecorativeTerminalState extends State<DecorativeTerminal> {
  static const List<String> _lines = [
    '\$ aegis-console --init --secure',
    '[OK] TLS session channel verified',
    '[OK] RLS policy guard: active',
    '[OK] Workspace telemetry online',
    '\$ aegis-monitor --stream',
    '› awaiting operator authentication...',
  ];

  int _visibleCount = 1;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(milliseconds: 650), (_) {
      if (!mounted) return;
      if (_visibleCount >= _lines.length) {
        _timer?.cancel();
        _timer = null;
        return;
      }
      setState(() => _visibleCount++);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: Container(
        height: widget.height,
        decoration: BoxDecoration(
          color: AdminPalette.bgTerminal,
          borderRadius: BorderRadius.circular(AdminPalette.radiusLg),
          border: Border.all(color: AdminPalette.glassRedBorder),
          boxShadow: [
            BoxShadow(
              color: AdminPalette.neonRed.withValues(alpha: 0.08),
              blurRadius: 20,
            ),
            const BoxShadow(
              color: Color(0x66000000),
              blurRadius: 16,
              offset: Offset(0, 8),
            ),
          ],
        ),
        clipBehavior: Clip.antiAlias,
        child: Stack(
          children: [
            const Positioned.fill(child: ScanlineOverlay()),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    color: AdminPalette.neonRed.withValues(alpha: 0.08),
                    border: const Border(
                      bottom: BorderSide(color: AdminPalette.glassBorder),
                    ),
                  ),
                  child: Row(
                    children: [
                      _Dot(color: AdminPalette.neonRed),
                      const SizedBox(width: 5),
                      _Dot(color: AdminPalette.warning),
                      const SizedBox(width: 5),
                      _Dot(color: AdminPalette.cyan),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          widget.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AdminMono.code(
                            context,
                            color: AdminPalette.textMuted,
                            size: 10.5,
                            weight: FontWeight.w700,
                          ),
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                        decoration: BoxDecoration(
                          color: AdminPalette.cyan.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(4),
                          border: Border.all(color: AdminPalette.cyan.withValues(alpha: 0.35)),
                        ),
                        child: Text(
                          'READY',
                          style: AdminMono.code(
                            context,
                            color: AdminPalette.cyan,
                            size: 9.5,
                            weight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        for (var i = 0; i < _visibleCount; i++)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 2),
                            child: Text(
                              _lines[i],
                              style: AdminMono.code(
                                context,
                                color: _lineColor(_lines[i]),
                                size: 11,
                              ),
                            ),
                          ),
                        Row(
                          children: [
                            Text(
                              '› ',
                              style: AdminMono.code(
                                context,
                                color: AdminPalette.neonRed,
                                size: 12,
                                weight: FontWeight.w700,
                              ),
                            ),
                            const _BlinkingCursor(),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  static Color _lineColor(String line) {
    if (line.startsWith('\$')) return AdminPalette.cyan;
    if (line.startsWith('[OK]')) return AdminPalette.textPrimary;
    return AdminPalette.textMuted;
  }
}

class _BlinkingCursor extends StatefulWidget {
  const _BlinkingCursor();

  @override
  State<_BlinkingCursor> createState() => _BlinkingCursorState();
}

class _BlinkingCursorState extends State<_BlinkingCursor> {
  bool _visible = true;
  int _toggles = 0;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(milliseconds: 550), (_) {
      if (!mounted) return;
      _toggles++;
      if (_toggles >= 24) {
        _timer?.cancel();
        _timer = null;
        if (!_visible) setState(() => _visible = true);
        return;
      }
      setState(() => _visible = !_visible);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: Opacity(
        opacity: _visible ? 1 : 0,
        child: Container(
          width: 7,
          height: 13,
          color: AdminPalette.neonRed,
        ),
      ),
    );
  }
}

class _Dot extends StatelessWidget {
  const _Dot({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 8,
      height: 8,
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.9),
        shape: BoxShape.circle,
      ),
    );
  }
}

/// Subtle cached CRT scanline overlay.
class ScanlineOverlay extends StatelessWidget {
  const ScanlineOverlay({super.key});

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: RepaintBoundary(
        child: CustomPaint(painter: _ScanlinePainter()),
      ),
    );
  }
}

class _ScanlinePainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = Colors.white.withValues(alpha: 0.018)
      ..strokeWidth = 1;
    for (double y = 0; y < size.height; y += 3) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
    }
  }

  @override
  bool shouldRepaint(covariant _ScanlinePainter oldDelegate) => false;
}
