import 'package:flutter/material.dart';

import '../theme/admin_palette.dart';
import '../theme/glass.dart';

/// Semantic status pill styled for the Red Cyberpunk console.
class AdminStatusChip extends StatelessWidget {
  const AdminStatusChip({
    super.key,
    required this.label,
    required this.tone,
    this.icon,
    this.pulse = false,
  });

  final String label;
  final AdminTone tone;
  final IconData? icon;
  final bool pulse;

  @override
  Widget build(BuildContext context) {
    final color = tone.color;
    return Semantics(
      label: 'Status: $label',
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: color.withValues(alpha: 0.42)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (pulse) ...[
              _PulseDot(color: color),
              const SizedBox(width: 6),
            ] else if (icon != null) ...[
              Icon(icon, size: 13, color: color),
              const SizedBox(width: 5),
            ],
            Text(
              label,
              style: TextStyle(
                color: color,
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.4,
                height: 1.15,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

enum AdminTone { neutral, success, online, warning, danger, info }

extension AdminToneColor on AdminTone {
  Color get color => switch (this) {
        AdminTone.neutral => AdminPalette.textMuted,
        AdminTone.success => AdminPalette.cyan,
        AdminTone.online => AdminPalette.online,
        AdminTone.warning => AdminPalette.warning,
        AdminTone.danger => AdminPalette.neonRed,
        AdminTone.info => AdminPalette.cyan,
      };
}

class _PulseDot extends StatelessWidget {
  const _PulseDot({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 7,
      height: 7,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: color,
        boxShadow: [
          BoxShadow(
            color: color.withValues(alpha: 0.55),
            blurRadius: 6,
            spreadRadius: 0.5,
          ),
        ],
      ),
    );
  }
}

/// Primary glass section card with optional eyebrow tag, subtitle, and trailing widget.
class AdminSectionCard extends StatelessWidget {
  const AdminSectionCard({
    super.key,
    required this.title,
    required this.child,
    this.subtitle,
    this.trailing,
    this.eyebrow,
    this.accentBorder = false,
    this.useBlur = false,
    this.padding = const EdgeInsets.all(18),
  });

  final String title;
  final String? subtitle;
  final Widget? trailing;
  final Widget child;
  final String? eyebrow;
  final bool accentBorder;
  final bool useBlur;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    return GlassPanel(
      padding: padding,
      useBlur: useBlur,
      glow: accentBorder,
      borderColor: accentBorder ? AdminPalette.glassRedBorder : AdminPalette.glassBorder,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (eyebrow != null) ...[
            Row(
              children: [
                Container(
                  width: 6,
                  height: 6,
                  decoration: const BoxDecoration(
                    color: AdminPalette.neonRed,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 7),
                Text(
                  eyebrow!.toUpperCase(),
                  style: AdminMono.code(
                    context,
                    color: AdminPalette.neonRed,
                    size: 10.5,
                    weight: FontWeight.w700,
                    letterSpacing: 1.1,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
          ],
          if (title.isNotEmpty) ...[
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: const TextStyle(
                          color: AdminPalette.textPrimary,
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                          letterSpacing: -0.2,
                        ),
                      ),
                      if (subtitle != null) ...[
                        const SizedBox(height: 3),
                        Text(
                          subtitle!,
                          style: const TextStyle(
                            color: AdminPalette.textMuted,
                            fontSize: 12.5,
                            height: 1.4,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                if (trailing != null) ...[
                  const SizedBox(width: 12),
                  trailing!,
                ],
              ],
            ),
            const SizedBox(height: 14),
          ],
          child,
        ],
      ),
    );
  }
}

/// Compact futuristic KPI / metric tile used on dashboard & device detail screens.
class AdminMetricTile extends StatelessWidget {
  const AdminMetricTile({
    super.key,
    required this.label,
    required this.value,
    required this.icon,
    this.accent = AdminPalette.neonRed,
    this.sublabel,
  });

  final String label;
  final String value;
  final IconData icon;
  final Color accent;
  final String? sublabel;

  @override
  Widget build(BuildContext context) {
    return GlassPanel(
      padding: const EdgeInsets.all(14),
      radius: AdminPalette.radiusMd,
      borderColor: accent.withValues(alpha: 0.28),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 15, color: accent),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  label.toUpperCase(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AdminMono.code(
                    context,
                    color: AdminPalette.textMuted,
                    size: 10,
                    weight: FontWeight.w700,
                    letterSpacing: 0.9,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: AdminPalette.textPrimary,
              fontSize: 22,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.6,
              fontFamily: sublabel != null ? null : AdminMono.stack,
            ),
          ),
          if (sublabel != null) ...[
            const SizedBox(height: 2),
            Text(
              sublabel!,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: AdminPalette.textMuted, fontSize: 11.5),
            ),
          ],
        ],
      ),
    );
  }
}

/// Consistent empty / error / offline placeholder.
class AdminStatePlaceholder extends StatelessWidget {
  const AdminStatePlaceholder({
    super.key,
    required this.icon,
    required this.title,
    required this.message,
    this.action,
    this.isError = false,
  });

  final IconData icon;
  final String title;
  final String message;
  final Widget? action;
  final bool isError;

  @override
  Widget build(BuildContext context) {
    final color = isError ? AdminPalette.neonRed : AdminPalette.textMuted;
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 36, horizontal: 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.10),
                shape: BoxShape.circle,
                border: Border.all(color: color.withValues(alpha: 0.35)),
              ),
              child: Icon(icon, size: 30, color: color),
            ),
            const SizedBox(height: 16),
            Text(
              title,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: AdminPalette.textPrimary,
                fontSize: 15.5,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 6),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 340),
              child: Text(
                message,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: AdminPalette.textMuted,
                  fontSize: 13,
                  height: 1.5,
                ),
              ),
            ),
            if (action != null) ...[
              const SizedBox(height: 18),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 220),
                child: action!,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Sleek cyberpunk loading indicator.
class AdminLoadingBlock extends StatelessWidget {
  const AdminLoadingBlock({super.key, this.label = 'Loading…'});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 36, horizontal: 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(
              width: 28,
              height: 28,
              child: CircularProgressIndicator(
                strokeWidth: 2.4,
                color: AdminPalette.neonRed,
              ),
            ),
            const SizedBox(height: 14),
            Text(
              label.toUpperCase(),
              style: AdminMono.code(
                context,
                color: AdminPalette.textMuted,
                size: 11,
                letterSpacing: 1.0,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Banner alert for errors, warnings, and system notices.
class AdminBannerNote extends StatelessWidget {
  const AdminBannerNote({
    super.key,
    required this.message,
    this.tone = AdminTone.info,
    this.icon = Icons.info_outline,
  });

  final String message;
  final AdminTone tone;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final color = tone.color;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(AdminPalette.radiusMd),
        border: Border.all(color: color.withValues(alpha: 0.36)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: color),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: const TextStyle(
                color: AdminPalette.textPrimary,
                fontSize: 12.5,
                height: 1.45,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
