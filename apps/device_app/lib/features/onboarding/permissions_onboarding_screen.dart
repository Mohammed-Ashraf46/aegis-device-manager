import 'package:aegis_design_system/aegis_design_system.dart';
import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../core/permissions.dart';

/// First-run screen: one simple list of every permission the app needs.
/// Once the required ones are granted the app continues by itself.
class PermissionsOnboardingScreen extends StatefulWidget {
  const PermissionsOnboardingScreen({super.key, required this.onContinue});

  final VoidCallback onContinue;

  @override
  State<PermissionsOnboardingScreen> createState() =>
      _PermissionsOnboardingScreenState();
}

class _PermissionsOnboardingScreenState
    extends State<PermissionsOnboardingScreen> {
  Map<Permission, PermissionStatus> _statuses = const {};
  bool _busy = false;
  bool _checking = true;
  bool _continued = false;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    final statuses = await AegisPermissions.statuses();
    if (!mounted) return;
    setState(() {
      _statuses = statuses;
      _checking = false;
    });
    _continueIfReady();
  }

  void _continueIfReady() {
    if (_continued) return;
    if (AegisPermissions.allRequiredGranted(_statuses)) {
      _continued = true;
      widget.onContinue();
    }
  }

  Future<void> _grantAll() async {
    setState(() => _busy = true);
    for (final item in AegisPermissions.all) {
      final current = _statuses[item.permission];
      if (current != null && (current.isGranted || current.isLimited)) continue;
      try {
        await item.permission.request();
      } catch (_) {
        // ignore a single failing plugin — the list is re-read below
      }
    }
    final statuses = await AegisPermissions.statuses();
    if (!mounted) return;
    setState(() {
      _statuses = statuses;
      _busy = false;
    });
    _continueIfReady();
  }

  @override
  Widget build(BuildContext context) {
    final requiredDone = AegisPermissions.allRequiredGranted(_statuses);

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.all(AegisTokens.spaceLg),
            children: [
              const SizedBox(height: 8),
              const Icon(Icons.shield_outlined, size: 64, color: AegisTokens.seed),
              const SizedBox(height: 12),
              Text(
                'أهلاً بيك',
                textAlign: TextAlign.center,
                style: Theme.of(context)
                    .textTheme
                    .headlineSmall
                    ?.copyWith(fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 8),
              Text(
                'قبل ما نبدأ، محتاجين منك شوية صلاحيات بسيطة عشان التطبيق يشتغل صح.\n'
                'مفيش حاجة بتشتغل من غير إذنك — كل طلب بيتسألك قبله.',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodyMedium,
              ),
              const SizedBox(height: 20),
              if (_checking)
                const LoadingBlock(label: 'بنتأكد من الصلاحيات…')
              else
                for (final item in AegisPermissions.all)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: _PermissionTile(
                      item: item,
                      status: _statuses[item.permission] ?? PermissionStatus.denied,
                      onOpenSettings: openAppSettings,
                    ),
                  ),
              const SizedBox(height: 8),
              if (!requiredDone)
                FilledButton.icon(
                  onPressed: _busy || _checking ? null : _grantAll,
                  icon: const Icon(Icons.verified_user_outlined),
                  label: Text(_busy ? 'بنسأل الصلاحيات…' : 'السماح بالصلاحيات'),
                ),
              if (!requiredDone) ...[
                const SizedBox(height: 8),
                OutlinedButton(
                  onPressed: _busy ? null : _refresh,
                  child: const Text('تحديث الحالة'),
                ),
              ],
              if (requiredDone)
                const BannerNote(
                  message: 'تمام ✅ كل الصلاحيات جاهزة — جاري تجهيز الجهاز…',
                  tone: StatusTone.success,
                  icon: Icons.check_circle_outline,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PermissionTile extends StatelessWidget {
  const _PermissionTile({
    required this.item,
    required this.status,
    required this.onOpenSettings,
  });

  final OnboardingPermission item;
  final PermissionStatus status;
  final VoidCallback onOpenSettings;

  @override
  Widget build(BuildContext context) {
    final granted = status.isGranted || status.isLimited;
    final blocked = status.isPermanentlyDenied || status.isRestricted;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AegisTokens.spaceMd),
        child: Row(
          children: [
            Icon(item.icon, color: granted ? AegisTokens.accent : AegisTokens.seed),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          item.title,
                          style: Theme.of(context)
                              .textTheme
                              .titleSmall
                              ?.copyWith(fontWeight: FontWeight.w700),
                        ),
                      ),
                      StatusChip(
                        label: granted
                            ? 'تمت الموافقة'
                            : item.required
                                ? 'مطلوبة'
                                : 'مُستحسنة',
                        tone: granted
                            ? StatusTone.success
                            : item.required
                                ? StatusTone.warning
                                : StatusTone.neutral,
                        icon: granted ? Icons.check : null,
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(item.reason, style: Theme.of(context).textTheme.bodySmall),
                  if (blocked) ...[
                    const SizedBox(height: 6),
                    TextButton(
                      onPressed: onOpenSettings,
                      child: const Text('افتح الإعدادات وفعّلها'),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
