import 'dart:ui';

import 'package:flutter/material.dart';

import 'admin_palette.dart';

/// Translucent glass panel with refined gradient, crisp border, controlled red glow,
/// optional backdrop blur, and optional hover lift.
class GlassPanel extends StatefulWidget {
  const GlassPanel({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(18),
    this.radius = AdminPalette.radiusLg,
    this.borderColor,
    this.hoverable = false,
    this.glow = false,
    this.useBlur = false,
    this.onTap,
  });

  final Widget child;
  final EdgeInsets padding;
  final double radius;
  final Color? borderColor;
  final bool hoverable;
  final bool glow;

  /// Backdrop blur is enabled selectively on hero/modal containers so long
  /// scrollable lists maintain smooth 60 FPS performance.
  final bool useBlur;
  final VoidCallback? onTap;

  @override
  State<GlassPanel> createState() => _GlassPanelState();
}

class _GlassPanelState extends State<GlassPanel> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final hovered = (widget.hoverable || widget.onTap != null) && _hover;
    final border = hovered
        ? AdminPalette.neonRed.withValues(alpha: 0.55)
        : (widget.borderColor ?? AdminPalette.glassBorder);

    Widget content = Container(
      decoration: BoxDecoration(
        gradient: AdminPalette.panelGradient,
        borderRadius: BorderRadius.circular(widget.radius),
        border: Border.all(
          color: border,
          width: hovered ? 1.2 : 1,
        ),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: widget.onTap != null
            ? InkWell(
                onTap: widget.onTap,
                borderRadius: BorderRadius.circular(widget.radius),
                splashColor: AdminPalette.neonRed.withValues(alpha: 0.12),
                highlightColor: AdminPalette.neonRed.withValues(alpha: 0.06),
                child: Padding(padding: widget.padding, child: widget.child),
              )
            : Padding(padding: widget.padding, child: widget.child),
      ),
    );

    if (widget.useBlur) {
      content = ClipRRect(
        borderRadius: BorderRadius.circular(widget.radius),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
          child: content,
        ),
      );
    }

    return MouseRegion(
      onEnter: (widget.hoverable || widget.onTap != null)
          ? (_) => setState(() => _hover = true)
          : null,
      onExit: (widget.hoverable || widget.onTap != null)
          ? (_) => setState(() => _hover = false)
          : null,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOut,
        transform: hovered ? Matrix4.translationValues(0, -1.5, 0) : Matrix4.identity(),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(widget.radius),
          boxShadow: [
            if (widget.glow || hovered)
              BoxShadow(
                color: AdminPalette.neonRed.withValues(alpha: hovered ? 0.18 : 0.09),
                blurRadius: hovered ? 24 : 18,
                spreadRadius: 0,
              ),
            const BoxShadow(
              color: Color(0x66000000),
              blurRadius: 20,
              offset: Offset(0, 10),
            ),
          ],
        ),
        child: content,
      ),
    );
  }
}

/// One-shot smooth fade + upward slide entrance animation for cards and screens.
class FadeSlideIn extends StatefulWidget {
  const FadeSlideIn({
    super.key,
    required this.child,
    this.delay = Duration.zero,
    this.duration = const Duration(milliseconds: 320),
    this.offsetY = 12,
  });

  final Widget child;
  final Duration delay;
  final Duration duration;
  final double offsetY;

  @override
  State<FadeSlideIn> createState() => _FadeSlideInState();
}

class _FadeSlideInState extends State<FadeSlideIn> with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: widget.duration,
  );
  late final Animation<double> _opacity = CurvedAnimation(
    parent: _controller,
    curve: Curves.easeOutCubic,
  );
  late final Animation<Offset> _slide = Tween<Offset>(
    begin: Offset(0, widget.offsetY),
    end: Offset.zero,
  ).animate(CurvedAnimation(parent: _controller, curve: Curves.easeOutCubic));

  @override
  void initState() {
    super.initState();
    if (widget.delay == Duration.zero) {
      _controller.forward();
    } else {
      Future<void>.delayed(widget.delay, () {
        if (mounted) _controller.forward();
      });
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, child) => Opacity(
        opacity: _opacity.value,
        child: Transform.translate(offset: _slide.value, child: child),
      ),
      child: widget.child,
    );
  }
}
