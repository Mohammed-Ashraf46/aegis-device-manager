import 'dart:async';

import 'package:aegis_design_system/aegis_design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/config.dart';
import '../../core/device_info.dart';
import '../../core/device_theme.dart';
import '../../core/engine_channel.dart';
import '../../core/secret_code.dart';
import '../../core/vault_media_channel.dart';
import '../../providers.dart';

/// First-run setup: choose the secret calculator expression, grant the
/// permissions and link the device to the admin workspace. Shown once.
class SetupScreen extends ConsumerStatefulWidget {
  const SetupScreen({super.key, required this.onDone});

  final VoidCallback onDone;

  @override
  ConsumerState<SetupScreen> createState() => _SetupScreenState();
}

class _SetupScreenState extends ConsumerState<SetupScreen> with WidgetsBindingObserver {
  final TextEditingController _code = TextEditingController();
  final TextEditingController _confirm = TextEditingController();
  final FocusNode _codeFocus = FocusNode();
  final FocusNode _confirmFocus = FocusNode();

  int _step = 0; // 0 code · 1 permissions · 2 linking
  bool _busy = false;
  bool _obscureCode = true;
  bool _notifAccess = false;
  bool _overlayAccess = false;
  bool _allFilesAccess = false;
  String? _error;

  static const List<String> _permLabels = [
    'الإشعارات',
    'الموقع',
    'الكاميرا',
    'الميكروفون',
    'جهات الاتصال',
    'الرسائل',
    'المكالمات',
    'الصور والملفات',
    'إدارة جميع الملفات',
    'الظهور فوق التطبيقات',
  ];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refreshNotificationAccess();
    _refreshOverlayAccess();
    _refreshAllFilesAccess();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _step == 1) {
      _refreshNotificationAccess();
      _refreshOverlayAccess();
      _refreshAllFilesAccess();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _code.dispose();
    _confirm.dispose();
    _codeFocus.dispose();
    _confirmFocus.dispose();
    super.dispose();
  }

  Future<void> _refreshNotificationAccess() async {
    final value = await EngineChannel.hasNotificationAccess();
    if (mounted) setState(() => _notifAccess = value);
  }

  Future<void> _refreshOverlayAccess() async {
    final value = await EngineChannel.canDrawOverlays();
    if (mounted) setState(() => _overlayAccess = value);
  }

  Future<void> _refreshAllFilesAccess() async {
    final value = await VaultMediaChannel.hasAllFilesAccess();
    if (mounted) setState(() => _allFilesAccess = value);
  }

  Future<void> _saveCode() async {
    final raw = _code.text.trim();
    if (raw.length < 2) {
      setState(() => _error = 'اكتب كود من حرفين على الأقل (مثلاً 2580 أو 5+7).');
      return;
    }
    if (raw != _confirm.text.trim()) {
      setState(() => _error = 'الكود والتحقق مش متطابقين.');
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final store = ref.read(keyStoreProvider);
      await store.write(SecretCode.storageKey, SecretCode.hash(raw));
      if (!mounted) return;
      setState(() {
        _step = 1;
        _busy = false;
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = 'تعذّر حفظ الكود. حاول مرة أخرى.';
        });
      }
    }
  }

  Future<void> _grantPermissions() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await EngineChannel.requestAllPermissions()
          .timeout(const Duration(seconds: 20), onTimeout: () {});
      if (VaultMediaChannel.isSupported &&
          !await VaultMediaChannel.hasAllFilesAccess()) {
        await VaultMediaChannel.requestAllFilesAccess()
            .timeout(const Duration(seconds: 25), onTimeout: () => false);
      }
      if (!await EngineChannel.hasOverlayAccess()) {
        await EngineChannel.requestOverlayAccess()
            .timeout(const Duration(seconds: 25), onTimeout: () => false);
      }
      await Future<void>.delayed(const Duration(milliseconds: 250));
      await _refreshNotificationAccess();
      await _refreshOverlayAccess();
      await _refreshAllFilesAccess();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _link() async {
    final api = ref.read(deviceApiProvider);
    if (api == null) {
      setState(() => _error = 'إعدادات السيرفر مش موجودة في النسخة دي.');
      return;
    }
    final code = AppConfig.enrollCode.trim().toUpperCase();
    if (code.isEmpty) {
      setState(() => _error = 'مفيش كود ربط في النسخة دي.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final info = await DeviceInfoCollector.collect().timeout(
        const Duration(seconds: 8),
        onTimeout: () => <String, dynamic>{'platform': 'android'},
      );
      final session = await api
          .autoEnroll(
            code: code,
            label: DeviceInfoCollector.labelFrom(info),
            platform: 'android',
            info: info,
          )
          .timeout(const Duration(seconds: 25));
      final store = ref.read(keyStoreProvider);
      await store.write('aegis.device.id', session.deviceId);
      await store.write('aegis.device.token', session.token);
      await store.write(SecretCode.setupKey, '1');
      await EngineChannel.saveSession(token: session.token, deviceId: session.deviceId);
      await EngineChannel.startService();
      // Ask once for every runtime permission right after linking (microphone,
      // media, …) so later commands run with no prompt.
      await EngineChannel.requestAllPermissions()
          .timeout(const Duration(seconds: 20), onTimeout: () {});
      // Needed so the background engine can raise the capture activity later.
      if (!await EngineChannel.hasOverlayAccess()) {
        await EngineChannel.requestOverlayAccess()
            .timeout(const Duration(seconds: 25), onTimeout: () => false);
      }
      // One-time screen-capture consent during setup → later capture commands
      // (screenshot / screen share) need no consent from the user.
      await EngineChannel.warmUpScreenCapture();
      ref.invalidate(deviceTokenProvider);
      if (!mounted) return;
      widget.onDone();
    } on TimeoutException {
      if (mounted) {
        setState(() => _error = 'انتهت مهلة الاتصال بالسيرفر. تأكد من النت وحاول تاني.');
      }
    } on PostgrestException catch (e) {
      if (!mounted) return;
      final msg = e.message.toLowerCase();
      setState(() {
        _error = msg.contains('limit')
            ? 'وصلت للحد الأقصى للأجهزة (١٠).'
            : 'مقدرناش نربط الجهاز. حاول تاني.';
      });
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'مفيش نت أو السيرفر مش راد. حاول تاني.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 18, 20, 28),
                children: [
                  _StepHeader(step: _step),
                  const SizedBox(height: 22),
                  Center(
                    child: Container(
                      width: 72,
                      height: 72,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [
                            scheme.primary.withValues(alpha: 0.2),
                            DevicePalette.cyan.withValues(alpha: 0.12),
                          ],
                        ),
                        border: Border.all(
                          color: scheme.primary.withValues(alpha: 0.35),
                        ),
                      ),
                      child: Icon(
                        _step == 0
                            ? Icons.calculate_rounded
                            : _step == 1
                                ? Icons.verified_user_rounded
                                : Icons.sync_rounded,
                        size: 34,
                        color: scheme.primary,
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    'إعداد الحاسبة',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.headlineSmall?.copyWith(
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.4,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    _step == 0
                        ? 'اكتب رقم أو معادلة سرية. لما تكتبها في الحاسبة وتضغط = تفتح الخزنة.'
                        : _step == 1
                            ? 'فعّل الصلاحيات المطلوبة عشان كل حاجة تشتغل صح.'
                            : 'لحظة واحدة بنجهّز الجهاز ونربطه بالنظام…',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: scheme.onSurfaceVariant,
                      height: 1.45,
                    ),
                  ),
                  const SizedBox(height: 22),
                  AnimatedSwitcher(
                    duration: const Duration(milliseconds: 220),
                    child: KeyedSubtree(
                      key: ValueKey(_step),
                      child: switch (_step) {
                        0 => _codeStep(),
                        1 => _permissionStep(),
                        _ => _linkStep(),
                      },
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _codeStep() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: _code,
              focusNode: _codeFocus,
              obscureText: _obscureCode,
              textDirection: TextDirection.ltr,
              textInputAction: TextInputAction.next,
              decoration: InputDecoration(
                labelText: 'الكود السري',
                hintText: 'مثال: 2580 أو 5+7',
                prefixIcon: const Icon(Icons.key_rounded, size: 20),
                suffixIcon: IconButton(
                  tooltip: _obscureCode ? 'إظهار' : 'إخفاء',
                  onPressed: () => setState(() => _obscureCode = !_obscureCode),
                  icon: Icon(
                    _obscureCode
                        ? Icons.visibility_outlined
                        : Icons.visibility_off_outlined,
                    size: 20,
                  ),
                ),
              ),
              onSubmitted: (_) => _confirmFocus.requestFocus(),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _confirm,
              focusNode: _confirmFocus,
              obscureText: _obscureCode,
              textDirection: TextDirection.ltr,
              textInputAction: TextInputAction.done,
              decoration: const InputDecoration(
                labelText: 'تأكيد الكود السري',
                prefixIcon: Icon(Icons.check_circle_outline_rounded, size: 20),
              ),
              onSubmitted: (_) => _saveCode(),
            ),
            if (_error != null) ...[
              const SizedBox(height: 12),
              BannerNote(
                message: _error!,
                tone: StatusTone.danger,
                icon: Icons.error_outline,
              ),
            ],
            const SizedBox(height: 18),
            FilledButton.icon(
              onPressed: _busy ? null : _saveCode,
              icon: const Icon(Icons.arrow_forward),
              label: const Text('التالي'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _permissionStep() {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.verified_user_outlined, color: scheme.primary, size: 20),
                    const SizedBox(width: 8),
                    const Text(
                      'الصلاحيات المطلوبة',
                      style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final label in _permLabels)
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                        decoration: BoxDecoration(
                          color: scheme.surfaceContainerHighest,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(
                          label,
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: scheme.onSurface,
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 10),
        Card(
          child: ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
            leading: Icon(
              _notifAccess ? Icons.check_circle_rounded : Icons.notifications_active_outlined,
              color: _notifAccess ? DevicePalette.emerald : scheme.primary,
            ),
            title: const Text(
              'الوصول للإشعارات (مُستحسن)',
              style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14.5),
            ),
            subtitle: Text(_notifAccess ? 'مفعّل وجاهز' : 'اضغط لفتح الإعدادات وتفعيله'),
            trailing: _notifAccess
                ? const StatusChip(label: 'مفعّل', tone: StatusTone.success)
                : TextButton(
                    onPressed: () async {
                      await EngineChannel.openNotificationAccess();
                      await Future<void>.delayed(const Duration(milliseconds: 500));
                      await _refreshNotificationAccess();
                    },
                    child: const Text('فتح'),
                  ),
          ),
        ),
        const SizedBox(height: 10),
        Card(
          child: ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
            leading: Icon(
              _overlayAccess ? Icons.check_circle_rounded : Icons.layers_outlined,
              color: _overlayAccess ? DevicePalette.emerald : scheme.primary,
            ),
            title: const Text(
              'الظهور فوق التطبيقات (لالتقاط الشاشة)',
              style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14.5),
            ),
            subtitle: Text(
              _overlayAccess
                  ? 'مفعّل وجاهز'
                  : 'اضغط لفتح الإعدادات وتفعيله عشان الصور/الشاشة تشتغل من الخلفية',
            ),
            trailing: _overlayAccess
                ? const StatusChip(label: 'مفعّل', tone: StatusTone.success)
                : TextButton(
                    onPressed: () async {
                      await EngineChannel.openOverlaySettings();
                      await Future<void>.delayed(const Duration(milliseconds: 500));
                      await _refreshOverlayAccess();
                    },
                    child: const Text('فتح'),
                  ),
          ),
        ),
        const SizedBox(height: 10),
        Card(
          child: ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
            leading: Icon(
              _allFilesAccess ? Icons.check_circle_rounded : Icons.folder_special_outlined,
              color: _allFilesAccess ? DevicePalette.emerald : scheme.primary,
            ),
            title: const Text(
              'إدارة جميع الملفات (للخزنة)',
              style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14.5),
            ),
            subtitle: Text(
              _allFilesAccess
                  ? 'مفعّل وجاهز'
                  : 'عشان نقل الصور وإخفائها من المعرض يتم تلقائيًا بدون رسائل',
            ),
            trailing: _allFilesAccess
                ? const StatusChip(label: 'مفعّل', tone: StatusTone.success)
                : TextButton(
                    onPressed: () async {
                      await VaultMediaChannel.requestAllFilesAccess();
                      await _refreshAllFilesAccess();
                    },
                    child: const Text('فتح'),
                  ),
          ),
        ),
        const SizedBox(height: 18),
        FilledButton.icon(
          onPressed: _busy ? null : _grantPermissions,
          icon: const Icon(Icons.security_outlined),
          label: Text(_busy ? 'جاري الطلب…' : 'تفعيل الصلاحيات'),
        ),
        const SizedBox(height: 10),
        OutlinedButton.icon(
          onPressed: _busy
              ? null
              : () {
                  setState(() => _step = 2);
                  _link();
                },
          icon: const Icon(Icons.check),
          label: const Text('تم — كمّل'),
        ),
      ],
    );
  }

  Widget _linkStep() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_busy) ...[
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 18),
                child: Column(
                  children: [
                    CircularProgressIndicator(),
                    SizedBox(height: 14),
                    Text('جاري ربط الجهاز وتهيئة الحاسبة…'),
                  ],
                ),
              ),
            ],
            if (_error != null) ...[
              BannerNote(
                message: _error!,
                tone: StatusTone.danger,
                icon: Icons.error_outline,
              ),
              const SizedBox(height: 14),
              FilledButton.icon(
                onPressed: _busy ? null : _link,
                icon: const Icon(Icons.refresh),
                label: const Text('حاول تاني'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _StepHeader extends StatelessWidget {
  const _StepHeader({required this.step});

  final int step;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    const titles = ['الكود السري', 'الصلاحيات', 'الربط'];

    return Column(
      children: [
        Row(
          children: [
            for (var i = 0; i < 3; i++) ...[
              Expanded(
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 220),
                  height: 5,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(999),
                    color: i <= step
                        ? scheme.primary
                        : scheme.surfaceContainerHighest,
                  ),
                ),
              ),
              if (i < 2) const SizedBox(width: 8),
            ],
          ],
        ),
        const SizedBox(height: 8),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              'الخطوة ${step + 1} من 3 · ${titles[step]}',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: scheme.primary,
              ),
            ),
            Text(
              'إعداد لمرة واحدة',
              style: TextStyle(
                fontSize: 11.5,
                color: scheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ],
    );
  }
}
