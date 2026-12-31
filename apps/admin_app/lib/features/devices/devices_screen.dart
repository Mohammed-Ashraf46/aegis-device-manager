import 'dart:async';

import 'package:aegis_domain/aegis_domain.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../data/admin_api.dart';
import '../../providers.dart';
import '../../theme/admin_palette.dart';
import '../../theme/glass.dart';
import '../../widgets/admin_widgets.dart';

class DevicesScreen extends ConsumerStatefulWidget {
  const DevicesScreen({super.key, this.isActive = true});

  final bool isActive;

  @override
  ConsumerState<DevicesScreen> createState() => _DevicesScreenState();
}

class _DevicesScreenState extends ConsumerState<DevicesScreen>
    with WidgetsBindingObserver {
  Timer? _timer;
  bool _appResumed = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _timer = Timer.periodic(const Duration(seconds: 10), (_) {
      if (!mounted || !widget.isActive || !_appResumed) return;
      if (ModalRoute.of(context)?.isCurrent != true) return;
      ref.invalidate(devicesProvider);
      ref.invalidate(workspaceProvider);
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _appResumed = state == AppLifecycleState.resumed;
  }

  @override
  void dispose() {
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> _refresh() async {
    await Future.wait([
      ref.refresh(devicesProvider.future),
      ref.refresh(workspaceProvider.future),
    ]).catchError((_) => const <Object>[]);
  }

  @override
  Widget build(BuildContext context) {
    final devices = ref.watch(devicesProvider);
    final workspace = ref.watch(workspaceProvider);
    final now = DateTime.now();

    final deviceList = devices.valueOrNull ?? const <Device>[];
    final onlineCount =
        deviceList.where((d) => d.statusAt(now) == DeviceStatus.online).length;
    final activeCount =
        deviceList.where((d) => d.statusAt(now) != DeviceStatus.revoked).length;
    final revokedCount = deviceList.length - activeCount;

    return RefreshIndicator(
      onRefresh: _refresh,
      color: AdminPalette.neonRed,
      backgroundColor: AdminPalette.bgSecondary,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 18, 16, 28),
        children: [
          if (devices.hasValue || workspace.hasValue) ...[
            _FleetSummaryRow(
              activeCount: workspace.valueOrNull?.deviceCount ?? activeCount,
              maxDevices: workspace.valueOrNull?.maxDevices ?? 10,
              onlineCount: onlineCount,
              revokedCount: revokedCount,
            ),
            const SizedBox(height: 16),
          ],
          workspace.when(
            loading: () => const AdminSectionCard(
              title: 'Workspace Enrollment Code',
              eyebrow: 'PROVISIONING',
              child: AdminLoadingBlock(label: 'Loading workspace code…'),
            ),
            error: (_, __) => AdminSectionCard(
              title: 'Workspace Enrollment Code',
              eyebrow: 'PROVISIONING',
              child: AdminBannerNote(
                message: 'Could not load workspace details. Pull down to retry.',
                tone: AdminTone.danger,
                icon: Icons.error_outline,
              ),
            ),
            data: (info) => _WorkspaceCard(info: info),
          ),
          const SizedBox(height: 20),
          devices.when(
            loading: () => const AdminLoadingBlock(label: 'Scanning enrolled devices…'),
            error: (_, __) => AdminStatePlaceholder(
              icon: Icons.error_outline,
              title: 'Failed to load devices',
              message: 'Verify your network connection and try again.',
              isError: true,
              action: OutlinedButton.icon(
                onPressed: () => ref.invalidate(devicesProvider),
                icon: const Icon(Icons.refresh, size: 18),
                label: const Text('Retry'),
              ),
            ),
            data: (list) {
              if (list.isEmpty) {
                return const GlassPanel(
                  child: AdminStatePlaceholder(
                    icon: Icons.devices_other_outlined,
                    title: 'No enrolled devices yet',
                    message:
                        'Install the device APK and complete onboarding permissions. '
                        'Devices register automatically using the workspace code above.',
                  ),
                );
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10, left: 2),
                    child: Row(
                      children: [
                        Text(
                          'ENROLLED ENDPOINTS (${list.length})',
                          style: AdminMono.code(
                            context,
                            color: AdminPalette.textMuted,
                            size: 11,
                            weight: FontWeight.w700,
                            letterSpacing: 1.1,
                          ),
                        ),
                        const Spacer(),
                        Text(
                          'AUTO-SYNC 10S',
                          style: AdminMono.code(
                            context,
                            color: AdminPalette.cyan,
                            size: 10,
                            weight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                  ),
                  for (final device in list)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: _DeviceTile(device: device),
                    ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

class _FleetSummaryRow extends StatelessWidget {
  const _FleetSummaryRow({
    required this.activeCount,
    required this.maxDevices,
    required this.onlineCount,
    required this.revokedCount,
  });

  final int activeCount;
  final int maxDevices;
  final int onlineCount;
  final int revokedCount;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: AdminMetricTile(
            label: 'Capacity',
            value: '$activeCount/$maxDevices',
            sublabel: 'Active slots',
            icon: Icons.memory_outlined,
            accent: AdminPalette.neonRed,
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: AdminMetricTile(
            label: 'Online',
            value: '$onlineCount',
            sublabel: 'Connected now',
            icon: Icons.sensors_outlined,
            accent: AdminPalette.online,
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: AdminMetricTile(
            label: 'Revoked',
            value: '$revokedCount',
            sublabel: 'Terminated',
            icon: Icons.block_outlined,
            accent: AdminPalette.textMuted,
          ),
        ),
      ],
    );
  }
}

class _WorkspaceCard extends ConsumerStatefulWidget {
  const _WorkspaceCard({required this.info});

  final WorkspaceInfo info;

  @override
  ConsumerState<_WorkspaceCard> createState() => _WorkspaceCardState();
}

class _WorkspaceCardState extends ConsumerState<_WorkspaceCard> {
  bool _rotating = false;
  bool _copied = false;

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: widget.info.enrollCode));
    if (!mounted) return;
    setState(() => _copied = true);
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Enrollment code copied to clipboard')),
    );
    Future<void>.delayed(const Duration(seconds: 2), () {
      if (mounted) setState(() => _copied = false);
    });
  }

  Future<void> _rotate() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Rotate enrollment code?'),
        content: const Text(
          'The previous code will immediately stop accepting new enrollments. '
          'Already linked devices remain connected.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Rotate code'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    final api = ref.read(adminApiProvider);
    if (api == null) return;
    setState(() => _rotating = true);
    try {
      await api.rotateWorkspaceCode();
      ref.invalidate(workspaceProvider);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Enrollment code rotated')),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not rotate enrollment code.')),
        );
      }
    } finally {
      if (mounted) setState(() => _rotating = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final info = widget.info;
    final ratio = info.maxDevices == 0
        ? 0.0
        : (info.deviceCount / info.maxDevices).clamp(0.0, 1.0);

    return AdminSectionCard(
      title: 'Auto-Enrollment Key',
      subtitle: 'Embedded in device APKs for zero-touch workspace provisioning.',
      eyebrow: 'WORKSPACE ACCESS',
      accentBorder: true,
      useBlur: false,
      trailing: AdminStatusChip(
        label: '${info.deviceCount}/${info.maxDevices} SLOTS',
        tone: info.isFull ? AdminTone.warning : AdminTone.success,
        pulse: !info.isFull,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: AdminPalette.bgPrimary.withValues(alpha: 0.78),
              borderRadius: BorderRadius.circular(AdminPalette.radiusMd),
              border: Border.all(color: AdminPalette.glassRedBorder),
            ),
            child: Row(
              children: [
                Expanded(
                  child: SelectableText(
                    info.formattedCode,
                    style: AdminMono.code(
                      context,
                      color: AdminPalette.textPrimary,
                      size: 24,
                      weight: FontWeight.w800,
                      letterSpacing: 4,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'Copy enrollment code',
                  onPressed: _copy,
                  icon: Icon(
                    _copied ? Icons.check_circle_outline : Icons.copy_outlined,
                    color: _copied ? AdminPalette.cyan : AdminPalette.textSecondary,
                    size: 20,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          ClipRRect(
            borderRadius: BorderRadius.circular(999),
            child: LinearProgressIndicator(
              value: ratio,
              minHeight: 5,
              backgroundColor: AdminPalette.bgPrimary,
              color: info.isFull ? AdminPalette.warning : AdminPalette.neonRed,
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Text(
                info.isFull ? 'Capacity limit reached' : 'Ready for device linking',
                style: TextStyle(
                  color: info.isFull ? AdminPalette.warning : AdminPalette.textMuted,
                  fontSize: 12,
                ),
              ),
              const Spacer(),
              TextButton.icon(
                onPressed: _rotating ? null : _rotate,
                icon: _rotating
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.refresh, size: 17),
                label: const Text('Rotate Code'),
              ),
            ],
          ),
          if (info.isFull) ...[
            const SizedBox(height: 8),
            const AdminBannerNote(
              message:
                  'Maximum active device limit reached (10 devices). Revoke an old device to free a slot.',
              tone: AdminTone.warning,
              icon: Icons.warning_amber_outlined,
            ),
          ],
        ],
      ),
    );
  }
}

class _DeviceTile extends StatelessWidget {
  const _DeviceTile({required this.device});

  final Device device;

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final status = device.statusAt(now);
    final info = device.deviceInfo;

    final subtitleParts = <String>[
      if (info['model'] != null) '${info['model']}',
      if (info['android_version'] != null) 'Android ${info['android_version']}',
      if (info['battery_level'] != null) 'Battery ${info['battery_level']}%',
    ];
    final specsLine = subtitleParts.isEmpty
        ? 'Platform: ${device.platform.name.toUpperCase()}'
        : subtitleParts.join(' · ');

    final (tone, statusLabel) = switch (status) {
      DeviceStatus.online => (AdminTone.online, 'ONLINE'),
      DeviceStatus.stale => (AdminTone.warning, 'STALE'),
      DeviceStatus.pending => (AdminTone.neutral, 'PENDING'),
      DeviceStatus.revoked => (AdminTone.danger, 'REVOKED'),
    };

    return GlassPanel(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      hoverable: true,
      borderColor: status == DeviceStatus.online
          ? AdminPalette.online.withValues(alpha: 0.25)
          : AdminPalette.glassBorder,
      onTap: () => context.push('/device/${device.id}'),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: tone.color.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(11),
              border: Border.all(color: tone.color.withValues(alpha: 0.34)),
            ),
            child: Icon(
              Icons.phone_android_outlined,
              size: 20,
              color: tone.color,
            ),
          ),
          const SizedBox(width: 13),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  device.publicLabel,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: AdminPalette.textPrimary,
                    fontWeight: FontWeight.w700,
                    fontSize: 14.5,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  specsLine,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: AdminPalette.textSecondary,
                    fontSize: 12,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  device.lastSeenAt == null
                      ? 'Last seen: never'
                      : 'Last seen: ${formatRelativeTime(device.lastSeenAt!, now)}',
                  style: AdminMono.code(
                    context,
                    color: AdminPalette.textMuted,
                    size: 11,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          AdminStatusChip(
            label: statusLabel,
            tone: tone,
            pulse: status == DeviceStatus.online,
          ),
          const SizedBox(width: 4),
          const Icon(Icons.chevron_right, color: AdminPalette.textMuted, size: 20),
        ],
      ),
    );
  }
}
