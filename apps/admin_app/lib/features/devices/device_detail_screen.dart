import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:aegis_domain/aegis_domain.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/admin_api.dart';
import '../../data/remote_command.dart';
import '../../providers.dart';
import '../../theme/admin_palette.dart';
import '../../theme/glass.dart';
import '../../widgets/admin_widgets.dart';
import '../commands/command_result_screen.dart';

class _Detail {
  const _Detail(this.device, this.requests, this.files, this.audit, this.commands);
  final Device device;
  final List<SupportRequest> requests;
  final List<SharedFile> files;
  final List<AuditEvent> audit;
  final List<RemoteCommand> commands;
}

class DeviceDetailScreen extends ConsumerStatefulWidget {
  const DeviceDetailScreen({super.key, required this.deviceId});

  final String deviceId;

  @override
  ConsumerState<DeviceDetailScreen> createState() => _DeviceDetailScreenState();
}

class _DeviceDetailScreenState extends ConsumerState<DeviceDetailScreen>
    with WidgetsBindingObserver {
  _Detail? _detail;
  bool _initialLoading = true;
  bool _refreshing = false;
  bool _appResumed = true;
  Object? _error;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load(isInitial: true);
    _timer = Timer.periodic(const Duration(seconds: 5), (_) {
      if (!mounted || !_appResumed || _refreshing) return;
      if (ModalRoute.of(context)?.isCurrent != true) return;
      _load();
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

  Future<void> _load({bool isInitial = false}) async {
    if (_refreshing) return;
    _refreshing = true;
    if (isInitial && mounted) {
      setState(() {
        _initialLoading = true;
        _error = null;
      });
    }
    try {
      final api = ref.read(adminApiProvider);
      if (api == null) throw StateError('Backend not configured');
      final devices = await api.listDevices();
      final device = devices.firstWhere((d) => d.id == widget.deviceId);
      final results = await Future.wait([
        api.listRequests(widget.deviceId),
        api.listFiles(deviceId: widget.deviceId),
        api.listAudit(deviceId: widget.deviceId),
        api.listCommands(widget.deviceId),
      ]);
      if (!mounted) return;
      setState(() {
        _detail = _Detail(
          device,
          results[0] as List<SupportRequest>,
          results[1] as List<SharedFile>,
          results[2] as List<AuditEvent>,
          results[3] as List<RemoteCommand>,
        );
        _initialLoading = false;
        _error = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _initialLoading = false;
        if (_detail == null) _error = e;
      });
    } finally {
      _refreshing = false;
    }
  }

  Future<void> _sendCommand(String type) async {
    final api = ref.read(adminApiProvider);
    if (api == null) return;
    try {
      Map<String, dynamic> params = const {};
      switch (type) {
        case 'record_mic':
          params = {'seconds': 30};
        case 'show_message':
          final message = await _promptMessage();
          if (message == null) return;
          params = {'message': message};
        case 'set_wallpaper':
          final bytes = await _pickWallpaperImage();
          if (bytes == null) return;
          params = {'image_base64': base64Encode(bytes)};
      }
      await api.createCommand(
        deviceId: widget.deviceId,
        type: type,
        params: params,
      );
      await _load();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Dispatched: ${commandLabel(type)}')),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not dispatch command.')),
        );
      }
    }
  }

  Future<String?> _promptMessage() async {
    final controller = TextEditingController();
    final result = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Screen message'),
        content: TextField(
          controller: controller,
          maxLines: 3,
          maxLength: 500,
          decoration: const InputDecoration(
            hintText: 'Message shown on the device screen…',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text.trim()),
            child: const Text('Send'),
          ),
        ],
      ),
    );
    final text = result?.trim() ?? '';
    return text.isEmpty ? null : text;
  }

  Future<Uint8List?> _pickWallpaperImage() async {
    try {
      final picked = await FilePicker.platform.pickFiles(
        type: FileType.image,
        withData: true,
      );
      final file = picked?.files.first;
      return file?.bytes;
    } catch (_) {
      return null;
    }
  }

  void _openCommand(AdminApi api, RemoteCommand command) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => CommandResultScreen(
          api: api,
          deviceId: widget.deviceId,
          command: command,
        ),
      ),
    );
  }

  Future<void> _requestSupport() async {
    final api = ref.read(adminApiProvider);
    if (api == null) return;
    final type = await showModalBottomSheet<RequestType>(
      context: context,
      builder: (context) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.symmetric(vertical: 8),
          children: [
            const ListTile(
              title: Text('Request Support Session'),
              subtitle: Text('Device owner must explicitly approve before starting.'),
            ),
            const Divider(height: 1),
            for (final type in RequestType.values)
              ListTile(
                enabled: type.isAvailable,
                leading: Icon(
                  Icons.support_agent_outlined,
                  color: type.isAvailable ? AdminPalette.neonRed : AdminPalette.textMuted,
                ),
                title: Text(type.label),
                subtitle: type.isAvailable
                    ? const Text('Requires device-side consent')
                    : const Text('Not available in this build'),
                onTap: type.isAvailable ? () => Navigator.pop(context, type) : null,
              ),
          ],
        ),
      ),
    );
    if (type == null) return;
    try {
      await api.createRequest(deviceId: widget.deviceId, type: type);
      await _load();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Request could not be created.')),
        );
      }
    }
  }

  Future<void> _cancelRequest(SupportRequest request) async {
    final api = ref.read(adminApiProvider);
    if (api == null) return;
    try {
      await api.cancelRequest(request.id);
      await _load();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('The request could not be cancelled.')),
        );
      }
    }
  }

  Future<void> _revoke() async {
    final api = ref.read(adminApiProvider);
    if (api == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Revoke device access?'),
        content: const Text(
          'This device session will be terminated immediately and cannot start new sessions.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Revoke'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await api.revokeDevice(widget.deviceId);
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final api = ref.read(adminApiProvider);

    return Scaffold(
      appBar: AppBar(
        title: Row(
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: AdminPalette.neonRed.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: AdminPalette.neonRed.withValues(alpha: 0.35)),
              ),
              child: Text(
                'NODE',
                style: AdminMono.code(
                  context,
                  color: AdminPalette.neonRed,
                  size: 10.5,
                  weight: FontWeight.w700,
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                _detail?.device.publicLabel ?? 'Device Detail',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Refresh',
            onPressed: _load,
            icon: const Icon(Icons.refresh),
          ),
        ],
        bottom: const PreferredSize(
          preferredSize: Size.fromHeight(1),
          child: Divider(height: 1),
        ),
      ),
      body: _buildBody(api),
    );
  }

  Widget _buildBody(AdminApi? api) {
    if (_initialLoading && _detail == null) {
      return const AdminLoadingBlock(label: 'Loading endpoint telemetry…');
    }

    if (_error != null && _detail == null) {
      return AdminStatePlaceholder(
        icon: Icons.error_outline,
        title: 'Could not load device',
        message: 'It may have been removed, or you do not have access.',
        isError: true,
        action: OutlinedButton.icon(
          onPressed: () => _load(isInitial: true),
          icon: const Icon(Icons.refresh, size: 18),
          label: const Text('Retry'),
        ),
      );
    }

    final detail = _detail!;
    final device = detail.device;
    final now = DateTime.now();
    final status = device.statusAt(now);

    final (tone, statusLabel) = switch (status) {
      DeviceStatus.online => (AdminTone.online, 'ONLINE'),
      DeviceStatus.stale => (AdminTone.warning, 'STALE'),
      DeviceStatus.pending => (AdminTone.neutral, 'PENDING'),
      DeviceStatus.revoked => (AdminTone.danger, 'REVOKED'),
    };

    return RefreshIndicator(
      onRefresh: _load,
      color: AdminPalette.neonRed,
      backgroundColor: AdminPalette.bgSecondary,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 28),
        children: [
          AdminSectionCard(
            title: device.publicLabel,
            subtitle: '${device.platform.name.toUpperCase()} · ${device.id}',
            eyebrow: 'ENDPOINT STATUS',
            accentBorder: true,
            useBlur: false,
            trailing: AdminStatusChip(
              label: statusLabel,
              tone: tone,
              pulse: status == DeviceStatus.online,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  device.lastSeenAt == null
                      ? 'Last seen: never'
                      : 'Last seen: ${formatRelativeTime(device.lastSeenAt!, now)}',
                  style: AdminMono.code(context, color: AdminPalette.textMuted, size: 12),
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: status == DeviceStatus.revoked ? null : _requestSupport,
                        icon: const Icon(Icons.support_agent_outlined, size: 18),
                        label: const FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text('Request Support', maxLines: 1),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: status == DeviceStatus.revoked ? null : _revoke,
                        icon: const Icon(Icons.block, size: 18),
                        label: const Text('Revoke'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          AdminSectionCard(
            title: 'Device Telemetry',
            subtitle: 'Latest hardware and OS metadata reported by the endpoint.',
            eyebrow: 'TELEMETRY',
            child: device.deviceInfo.isEmpty
                ? const AdminStatePlaceholder(
                    icon: Icons.info_outline,
                    title: 'No telemetry yet',
                    message: 'Hardware details appear after the next device sync.',
                  )
                : Column(
                    children: [
                      for (final entry in device.deviceInfo.entries)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 6),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  _infoLabel(entry.key),
                                  style: const TextStyle(
                                    color: AdminPalette.textSecondary,
                                    fontSize: 13,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 12),
                              Flexible(
                                child: Text(
                                  '${entry.value}',
                                  textAlign: TextAlign.end,
                                  overflow: TextOverflow.ellipsis,
                                  style: AdminMono.code(
                                    context,
                                    color: AdminPalette.cyan,
                                    size: 12,
                                    weight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
          ),
          const SizedBox(height: 16),
          AdminSectionCard(
            title: 'Command Dispatch',
            subtitle: 'Queue a remote task or inspect recent execution results.',
            eyebrow: 'COMMANDS',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final spec in kCommands)
                      ActionChip(
                        avatar: Icon(
                          spec.icon,
                          size: 16,
                          color: status == DeviceStatus.revoked
                              ? AdminPalette.textMuted
                              : AdminPalette.neonRed,
                        ),
                        label: Text(spec.label),
                        onPressed: status == DeviceStatus.revoked
                            ? null
                            : () => _sendCommand(spec.type),
                      ),
                  ],
                ),
                const SizedBox(height: 18),
                const Divider(height: 1),
                const SizedBox(height: 12),
                Text(
                  'EXECUTION HISTORY (${detail.commands.length})',
                  style: AdminMono.code(
                    context,
                    color: AdminPalette.textMuted,
                    size: 10.5,
                    weight: FontWeight.w700,
                    letterSpacing: 1.0,
                  ),
                ),
                const SizedBox(height: 8),
                if (detail.commands.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 12),
                    child: Text(
                      'No commands dispatched yet.',
                      style: TextStyle(color: AdminPalette.textMuted, fontSize: 12.5),
                    ),
                  )
                else
                  for (final cmd in detail.commands.take(25))
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: GlassPanel(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                        radius: AdminPalette.radiusMd,
                        onTap: api == null ? null : () => _openCommand(api, cmd),
                        child: Row(
                          children: [
                            Icon(
                              _commandStatusIcon(cmd.status),
                              size: 18,
                              color: _commandStatusColor(cmd.status),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    commandLabel(cmd.type),
                                    style: const TextStyle(
                                      color: AdminPalette.textPrimary,
                                      fontWeight: FontWeight.w600,
                                      fontSize: 13.5,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    '${_commandStatusText(cmd.status)} · ${formatRelativeTime(cmd.createdAt, now)}',
                                    style: AdminMono.code(
                                      context,
                                      color: AdminPalette.textMuted,
                                      size: 11,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const Icon(Icons.chevron_right, color: AdminPalette.textMuted, size: 18),
                          ],
                        ),
                      ),
                    ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          AdminSectionCard(
            title: 'Support Requests',
            subtitle: 'Consent-gated session requests awaiting device approval.',
            eyebrow: 'CONSENT QUEUE',
            child: detail.requests.isEmpty
                ? const AdminStatePlaceholder(
                    icon: Icons.inbox_outlined,
                    title: 'No requests yet',
                    message: 'Create a consent-gated request using “Request Support”.',
                  )
                : Column(
                    children: [
                      for (final request in detail.requests)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 6),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      request.type.label,
                                      style: const TextStyle(
                                        color: AdminPalette.textPrimary,
                                        fontWeight: FontWeight.w600,
                                        fontSize: 13.5,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      '${request.state.name.toUpperCase()} · ${formatRelativeTime(request.createdAt, now)}',
                                      style: AdminMono.code(
                                        context,
                                        color: AdminPalette.textMuted,
                                        size: 11,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              if (request.state == RequestState.created ||
                                  request.state == RequestState.delivered)
                                IconButton(
                                  tooltip: 'Cancel request',
                                  icon: const Icon(Icons.close, size: 18),
                                  onPressed: () => _cancelRequest(request),
                                ),
                              _stateChip(request.state),
                            ],
                          ),
                        ),
                    ],
                  ),
          ),
          const SizedBox(height: 16),
          AdminSectionCard(
            title: 'Shared Files',
            subtitle: 'Objects explicitly registered for this endpoint.',
            eyebrow: 'FILES',
            child: detail.files.isEmpty
                ? const AdminStatePlaceholder(
                    icon: Icons.folder_off_outlined,
                    title: 'No shared files',
                    message: 'Upload a file from the Shared Files tab to share it here.',
                  )
                : Column(
                    children: [
                      for (final file in detail.files)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 6),
                          child: Row(
                            children: [
                              const Icon(
                                Icons.insert_drive_file_outlined,
                                color: AdminPalette.cyan,
                                size: 18,
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  file.displayName ?? file.storagePath,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: AdminPalette.textPrimary,
                                    fontSize: 13.5,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Text(
                                formatBytes(file.sizeBytes),
                                style: AdminMono.code(
                                  context,
                                  color: AdminPalette.textMuted,
                                  size: 11.5,
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
          ),
          const SizedBox(height: 16),
          AdminSectionCard(
            title: 'Audit Trail',
            subtitle: 'Latest ${detail.audit.length} immutable security events.',
            eyebrow: 'AUDIT LOG',
            child: detail.audit.isEmpty
                ? const AdminStatePlaceholder(
                    icon: Icons.history,
                    title: 'No audit events',
                    message: 'Activity for this endpoint appears here.',
                  )
                : Column(
                    children: [
                      for (final event in detail.audit.take(30))
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 5),
                          child: Row(
                            children: [
                              Icon(
                                event.outcome == AuditOutcomes.denied
                                    ? Icons.block
                                    : Icons.check_circle_outline,
                                size: 16,
                                color: event.outcome == AuditOutcomes.denied
                                    ? AdminPalette.neonRed
                                    : AdminPalette.cyan,
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  event.action,
                                  style: AdminMono.code(
                                    context,
                                    color: AdminPalette.textPrimary,
                                    size: 12,
                                  ),
                                ),
                              ),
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
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  static IconData _commandStatusIcon(String status) => switch (status) {
        'done' => Icons.check_circle_outline,
        'failed' => Icons.error_outline,
        'cancelled' => Icons.cancel_outlined,
        _ => Icons.hourglass_bottom,
      };

  static Color _commandStatusColor(String status) => switch (status) {
        'done' => AdminPalette.cyan,
        'failed' => AdminPalette.neonRed,
        'cancelled' => AdminPalette.textMuted,
        _ => AdminPalette.warning,
      };

  static String _commandStatusText(String status) => switch (status) {
        'pending' => 'PENDING',
        'running' => 'RUNNING',
        'done' => 'COMPLETED',
        'failed' => 'FAILED',
        'cancelled' => 'CANCELLED',
        _ => status.toUpperCase(),
      };

  Widget _stateChip(RequestState state) {
    final (tone, label) = switch (state) {
      RequestState.created => (AdminTone.info, 'CREATED'),
      RequestState.delivered => (AdminTone.warning, 'AWAITING'),
      RequestState.accepted => (AdminTone.online, 'ACCEPTED'),
      RequestState.rejected => (AdminTone.danger, 'REJECTED'),
      RequestState.expired => (AdminTone.neutral, 'EXPIRED'),
      RequestState.completed => (AdminTone.success, 'COMPLETED'),
      RequestState.failed => (AdminTone.danger, 'FAILED'),
    };
    return AdminStatusChip(label: label, tone: tone);
  }
}

String _infoLabel(String key) {
  return switch (key) {
    'model' => 'Model',
    'brand' || 'manufacturer' => 'Manufacturer',
    'android_version' => 'Android Version',
    'sdk_int' => 'SDK Level',
    'battery_level' => 'Battery Level',
    'battery_state' => 'Battery State',
    'is_physical' => 'Physical Device',
    'app_version' => 'Agent Version',
    'platform' => 'Platform',
    'device' => 'Device Codename',
    'collected_at' => 'Collected At',
    _ => key,
  };
}
