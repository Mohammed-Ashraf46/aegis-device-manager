import 'dart:async';

import 'package:aegis_design_system/aegis_design_system.dart';
import 'package:aegis_domain/aegis_domain.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/device_info.dart';
import '../../core/device_theme.dart';
import '../../core/engine_channel.dart';
import '../../core/secret_code.dart';
import '../../providers.dart';

/// Device status: connection, pending requests, shared files and audit history.
/// Everything here is authorised by the device session token — the device app
/// has no Supabase account of its own.
class DeviceScreen extends ConsumerStatefulWidget {
  const DeviceScreen({super.key});

  @override
  ConsumerState<DeviceScreen> createState() => _DeviceScreenState();
}

class _DeviceScreenState extends ConsumerState<DeviceScreen> {
  bool _loading = true;
  bool _refreshing = false;
  String? _error;
  Device? _device;
  List<SupportRequest> _requests = const [];
  List<SharedFile> _files = const [];
  List<AuditEvent> _audit = const [];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _refresh());
  }

  Future<void> _refresh() async {
    if (_refreshing) return;
    _refreshing = true;
    final api = ref.read(deviceApiProvider);
    final token = await ref.read(deviceTokenProvider.future);
    if (api == null || token == null) {
      _refreshing = false;
      if (mounted) {
        setState(() {
          _device = null;
          _loading = false;
        });
      }
      return;
    }
    if (mounted) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final device = await api
          .fetchSelf(token)
          .timeout(const Duration(seconds: 12));
      if (!mounted) return;
      if (device == null) {
        setState(() => _device = null);
        return;
      }
      final results = await Future.wait([
        api.listRequests(token),
        api.listSharedFiles(token),
        api.listAudit(token),
      ]).timeout(const Duration(seconds: 15));
      if (!mounted) return;
      setState(() {
        _device = device;
        _requests = results[0] as List<SupportRequest>;
        _files = results[1] as List<SharedFile>;
        _audit = results[2] as List<AuditEvent>;
      });
    } catch (_) {
      if (mounted) setState(() => _error = 'مش عارفين نوصل للسيرفر دلوقتي.');
    } finally {
      _refreshing = false;
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _heartbeat() async {
    final api = ref.read(deviceApiProvider);
    final device = _device;
    final token = await ref.read(deviceTokenProvider.future);
    if (api == null || device == null || token == null) return;
    try {
      final info = await DeviceInfoCollector.collect();
      await api.heartbeat(device.id, token);
      await api.updateInfo(token, info);
      await _refresh();
    } catch (_) {
      if (mounted) setState(() => _error = 'مقدرناش نبعت التحديث.');
    }
  }

  Future<void> _disconnect() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('تفصل الجهاز عن الأدمن؟'),
          content: const Text('الجهاز هيقف عن المزامنة، وهتحتاج تربطه تاني.'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('إلغاء'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              style: FilledButton.styleFrom(backgroundColor: DevicePalette.danger),
              child: const Text('افصل'),
            ),
          ],
        ),
      ),
    );
    if (confirmed != true) return;
    final store = ref.read(keyStoreProvider);
    await store.delete('aegis.device.token');
    await store.delete(SecretCode.setupKey);
    // Also clear the native engine's session and stop its background sync so
    // the device truly stops polling after a disconnect.
    await EngineChannel.clearSession();
    ref.invalidate(deviceTokenProvider);
  }

  Future<void> _transition(SupportRequest request, RequestState next) async {
    final api = ref.read(deviceApiProvider);
    final token = await ref.read(deviceTokenProvider.future);
    if (api == null || token == null) return;
    try {
      await api.transitionRequest(request.id, token, next);
      await _refresh();
    } catch (_) {
      if (mounted) setState(() => _error = 'مقدرناش نحدّث الطلب.');
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading && _device == null) {
      return const DeviceLoadingView(label: 'جاري تحميل حالة الجهاز…');
    }

    if (_device == null) {
      return RefreshIndicator(
        onRefresh: _refresh,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          children: [
            SizedBox(
              height: MediaQuery.of(context).size.height * 0.68,
              child: DeviceEmptyView(
                icon: _error != null ? Icons.wifi_off_rounded : Icons.phonelink_off_rounded,
                title: _error != null ? 'تعذّر الاتصال بالسيرفر' : 'الجهاز لسه مش مربوط',
                message: _error ?? 'خلص شاشة الصلاحيات وهيربط نفسه تلقائيًا.',
                isError: _error != null,
                action: FilledButton.icon(
                  onPressed: _refresh,
                  icon: const Icon(Icons.refresh_rounded),
                  label: const Text('تحديث'),
                ),
              ),
            ),
          ],
        ),
      );
    }

    final device = _device!;
    final status = device.statusAt(DateTime.now());
    final pending = _requests.where((r) => r.state == RequestState.delivered).toList();
    final scheme = Theme.of(context).colorScheme;

    final specChips = [
      if (device.deviceInfo['brand'] != null || device.deviceInfo['model'] != null)
        '${device.deviceInfo['brand'] ?? ''} ${device.deviceInfo['model'] ?? ''}'.trim(),
      if (device.deviceInfo['android_version'] != null)
        'أندرويد ${device.deviceInfo['android_version']}',
      if (device.deviceInfo['battery_level'] != null)
        'بطارية ${device.deviceInfo['battery_level']}%',
    ].where((s) => s.isNotEmpty).toList();

    return Directionality(
      textDirection: TextDirection.rtl,
      child: RefreshIndicator(
        onRefresh: _refresh,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 28),
          children: [
            SectionCard(
              title: device.publicLabel,
              subtitle: device.lastSeenAt == null
                  ? 'لسه متصلش'
                  : 'آخر ظهور ${formatRelativeTime(device.lastSeenAt!, DateTime.now())}',
              trailing: StatusChip(
                label: switch (status) {
                  DeviceStatus.online => 'متصل',
                  DeviceStatus.stale => 'بره النت',
                  DeviceStatus.pending => 'معلّق',
                  DeviceStatus.revoked => 'مفصول',
                },
                tone: switch (status) {
                  DeviceStatus.online => StatusTone.success,
                  DeviceStatus.stale => StatusTone.warning,
                  DeviceStatus.pending => StatusTone.neutral,
                  DeviceStatus.revoked => StatusTone.danger,
                },
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (specChips.isNotEmpty) ...[
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final spec in specChips)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 5,
                            ),
                            decoration: BoxDecoration(
                              color: scheme.surfaceContainerHighest,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              spec,
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: scheme.onSurface,
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 14),
                  ],
                  Row(
                    children: [
                      Expanded(
                        child: FilledButton.icon(
                          onPressed: _heartbeat,
                          icon: const Icon(Icons.wifi_tethering, size: 18),
                          label: const Text('تحديث الآن'),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: _disconnect,
                          icon: const Icon(Icons.link_off, size: 18),
                          label: const Text('افصل'),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: 12),
              BannerNote(
                message: _error!,
                tone: StatusTone.danger,
                icon: Icons.error_outline,
              ),
            ],
            const SizedBox(height: 16),
            SectionCard(
              title: 'الطلبات',
              subtitle: 'مفيش حاجة بتبدأ من غير موافقتك',
              child: pending.isEmpty
                  ? const Center(
                      child: StatePlaceholder(
                        icon: Icons.inbox_outlined,
                        title: 'مفيش طلبات جديدة',
                        message: 'أي طلب من الأدمن هيظهر هنا للموافقة.',
                      ),
                    )
                  : Column(
                      children: [
                        for (final request in pending)
                          ListTile(
                            contentPadding: EdgeInsets.zero,
                            leading: const Icon(Icons.notification_important_outlined),
                            title: Text(request.type.label),
                            subtitle: Text(
                              'بينتهي ${formatRelativeTime(request.expiresAt, DateTime.now())}',
                            ),
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                TextButton(
                                  onPressed: () =>
                                      _transition(request, RequestState.rejected),
                                  child: const Text('رفض'),
                                ),
                                FilledButton(
                                  onPressed: () =>
                                      _transition(request, RequestState.accepted),
                                  child: const Text('موافقة'),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
            ),
            const SizedBox(height: 16),
            SectionCard(
              title: 'مشاركة الشاشة',
              subtitle: 'بموافقة من النظام في كل مرة',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'مشاركة الشاشة بتبدأ بس لما توافق على نافذة النظام، '
                    'وفي علامة واضحة على الشاشة، وتقدر توقفها في أي وقت.',
                  ),
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    onPressed: () => context.push('/support'),
                    icon: const Icon(Icons.screen_share_outlined),
                    label: const Text('فتح مشاركة الشاشة'),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            SectionCard(
              title: 'الملفات المشتركة',
              subtitle: 'الملفات اللي شاركتها بنفسك بس',
              child: _files.isEmpty
                  ? const Center(
                      child: StatePlaceholder(
                        icon: Icons.folder_shared_outlined,
                        title: 'مفيش ملفات مشتركة',
                        message: 'الملفات اللي هتشاركها هتظهر هنا.',
                      ),
                    )
                  : Column(
                      children: [
                        for (final file in _files)
                          ListTile(
                            contentPadding: EdgeInsets.zero,
                            leading: const Icon(Icons.insert_drive_file_outlined),
                            title: Text(file.displayName ?? file.storagePath),
                            subtitle: Text(formatBytes(file.sizeBytes)),
                          ),
                      ],
                    ),
            ),
            const SizedBox(height: 16),
            SectionCard(
              title: 'السجل',
              subtitle: 'آخر ${_audit.length} حدث',
              child: _audit.isEmpty
                  ? const Center(
                      child: StatePlaceholder(
                        icon: Icons.history,
                        title: 'مفيش أحداث',
                        message: 'الربط والطلبات والمشاركة بتتسجل هنا.',
                      ),
                    )
                  : Column(
                      children: [
                        for (final event in _audit.take(20))
                          ListTile(
                            contentPadding: EdgeInsets.zero,
                            dense: true,
                            leading: Icon(
                              event.outcome == AuditOutcomes.denied
                                  ? Icons.block
                                  : Icons.check_circle_outline,
                              size: 20,
                            ),
                            title: Text(event.action),
                            subtitle: Text(
                              formatRelativeTime(event.createdAt, DateTime.now()),
                            ),
                          ),
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
