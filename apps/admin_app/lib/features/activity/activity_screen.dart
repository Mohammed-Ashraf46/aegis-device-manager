import 'package:aegis_domain/aegis_domain.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../providers.dart';
import '../../theme/admin_palette.dart';
import '../../theme/glass.dart';
import '../../widgets/admin_widgets.dart';

class ActivityScreen extends ConsumerWidget {
  const ActivityScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final audit = ref.watch(auditProvider);

    return audit.when(
      loading: () => const AdminLoadingBlock(label: 'Streaming audit events…'),
      error: (_, __) => AdminStatePlaceholder(
        icon: Icons.error_outline,
        title: 'Could not load activity log',
        message: 'Verify your network connection and try again.',
        isError: true,
        action: OutlinedButton.icon(
          onPressed: () => ref.invalidate(auditProvider),
          icon: const Icon(Icons.refresh, size: 18),
          label: const Text('Retry'),
        ),
      ),
      data: (events) {
        if (events.isEmpty) {
          return const AdminStatePlaceholder(
            icon: Icons.receipt_long_outlined,
            title: 'No audit events yet',
            message: 'Enrollments, commands, requests, and file events appear here.',
          );
        }

        final now = DateTime.now();

        return RefreshIndicator(
          onRefresh: () async {
            await ref.refresh(auditProvider.future).catchError((_) => const <AuditEvent>[]);
          },
          color: AdminPalette.neonRed,
          backgroundColor: AdminPalette.bgSecondary,
          child: ListView.builder(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 28),
            itemCount: events.length + 1,
            itemBuilder: (context, index) {
              if (index == 0) {
                return Padding(
                  padding: const EdgeInsets.only(bottom: 12, left: 2),
                  child: Text(
                    'SECURITY AUDIT STREAM (${events.length})',
                    style: AdminMono.code(
                      context,
                      color: AdminPalette.textMuted,
                      size: 11,
                      weight: FontWeight.w700,
                      letterSpacing: 1.1,
                    ),
                  ),
                );
              }
              final event = events[index - 1];
              final denied = event.outcome == AuditOutcomes.denied;
              final errored = event.outcome == AuditOutcomes.error;
              final tone = (denied || errored) ? AdminTone.danger : AdminTone.success;
              final color = tone.color;

              return Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: GlassPanel(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                  radius: AdminPalette.radiusMd,
                  borderColor: (denied || errored)
                      ? AdminPalette.glassRedBorder
                      : AdminPalette.glassBorder,
                  child: Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(7),
                        decoration: BoxDecoration(
                          color: color.withValues(alpha: 0.12),
                          shape: BoxShape.circle,
                          border: Border.all(color: color.withValues(alpha: 0.36)),
                        ),
                        child: Icon(
                          denied || errored ? Icons.block : Icons.check_circle_outline,
                          size: 16,
                          color: color,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              event.action,
                              style: AdminMono.code(
                                context,
                                color: AdminPalette.textPrimary,
                                size: 13,
                                weight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              formatRelativeTime(event.createdAt, now),
                              style: AdminMono.code(
                                context,
                                color: AdminPalette.textMuted,
                                size: 11,
                              ),
                            ),
                          ],
                        ),
                      ),
                      AdminStatusChip(
                        label: event.outcome.toUpperCase(),
                        tone: tone,
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        );
      },
    );
  }
}
