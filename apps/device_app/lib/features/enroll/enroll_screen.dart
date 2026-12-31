import 'package:aegis_design_system/aegis_design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/config.dart';
import '../../core/device_info.dart';
import '../../providers.dart';

/// Enrollment is automatic: the workspace code is baked into the build
/// (--dart-define=ENROLL_CODE=…), so the device links itself as soon as the
/// permissions screen is done. The code field is only a fallback.
class EnrollScreen extends ConsumerStatefulWidget {
  const EnrollScreen({super.key, this.onEnrolled, this.autoAttempt = true});

  /// Called after a successful enrollment (token is stored before this fires).
  final VoidCallback? onEnrolled;

  /// Try the baked code once on open.
  final bool autoAttempt;

  @override
  ConsumerState<EnrollScreen> createState() => _EnrollScreenState();
}

class _EnrollScreenState extends ConsumerState<EnrollScreen> {
  final TextEditingController _code = TextEditingController(text: AppConfig.enrollCode);
  bool _busy = false;
  bool _autoTried = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (widget.autoAttempt && !_autoTried && AppConfig.hasEnrollCode) {
        _autoTried = true;
        _enroll();
      }
    });
  }

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> _enroll() async {
    final api = ref.read(deviceApiProvider);
    if (api == null) {
      setState(() => _error = 'السيرفر مش متظبط في النسخة دي.');
      return;
    }
    final code = _code.text.trim().toUpperCase();
    if (code.isEmpty) {
      setState(() => _error = 'اكتب كود الربط اللي في تطبيق الأدمن.');
      return;
    }

    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final info = await DeviceInfoCollector.collect();
      final session = await api.autoEnroll(
        code: code,
        label: DeviceInfoCollector.labelFrom(info),
        platform: 'android',
        info: info,
      );
      final store = ref.read(keyStoreProvider);
      await store.write('aegis.device.id', session.deviceId);
      await store.write('aegis.device.token', session.token);
      ref.invalidate(deviceTokenProvider);
      ref.invalidate(deviceIdProvider);
      if (!mounted) return;
      widget.onEnrolled?.call();
    } on PostgrestException catch (e) {
      if (!mounted) return;
      setState(() => _error = _messageFor(e.message));
    } catch (_) {
      if (!mounted) return;
      setState(() => _error = 'مش عارفين نتصل بالسيرفر. اتأكد من النت وحاول تاني.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _messageFor(String raw) {
    final message = raw.toLowerCase();
    if (message.contains('invalid enrollment code')) {
      if (AppConfig.hasEnrollCode) {
        return 'الكود المدموج لسه مش متفعّل. افتح تطبيق الأدمن مرة واحدة وسجّل دخول، '
            'وبعدين اضغط "اربط الجهاز" تاني.';
      }
      return 'كود الربط غلط. خد الكود من تطبيق الأدمن وحطه هنا.';
    }
    if (message.contains('device limit reached')) {
      return 'وصلت للحد الأقصى — ١٠ أجهزة مربوطة بحساب الأدمن.';
    }
    if (message.contains('enrollment code required')) {
      return 'اكتب كود الربط الأول.';
    }
    return 'مقدرنا نربط الجهاز. حاول تاني بعد شوية.';
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: ListView(
        padding: const EdgeInsets.all(AegisTokens.spaceMd),
        children: [
          SectionCard(
            title: 'ربط الجهاز بالأدمن',
            subtitle: 'الربط بيحصل تلقائيًا — من غير QR ولا كود يدوي',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  AppConfig.hasEnrollCode
                      ? 'التطبيق جاهز يربط نفسه تلقائيًا بكود الأدمن المدمج في النسخة دي.'
                      : 'مفيش كود مدمج في النسخة دي — اكتب الكود اللي ظاهر في تطبيق الأدمن.',
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _code,
                  textCapitalization: TextCapitalization.characters,
                  decoration: const InputDecoration(
                    labelText: 'كود الربط',
                    hintText: 'ABCD2345',
                  ),
                  style: const TextStyle(fontFamily: 'monospace', letterSpacing: 2),
                  onSubmitted: (_) => _busy ? null : _enroll(),
                ),
                const SizedBox(height: 12),
                if (_error != null) ...[
                  BannerNote(
                    message: _error!,
                    tone: StatusTone.danger,
                    icon: Icons.error_outline,
                  ),
                  const SizedBox(height: 12),
                ],
                FilledButton.icon(
                  onPressed: _busy ? null : _enroll,
                  icon: const Icon(Icons.link),
                  label: Text(_busy ? 'جاري الربط…' : 'اربط الجهاز'),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          const SectionCard(
            title: 'إيه اللي بيحصل لما تحط الكود؟',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('التطبيق بيسجّل الجهاز عند الأدمن فورًا من غير أي خطوة زيادة.'),
                SizedBox(height: 6),
                Text('الأدمن بيبقى شايف الجهاز على طول وميقدرش يشوف حاجة من غير موافقتك.'),
                SizedBox(height: 6),
                Text('تقدر تفصل الجهاز في أي وقت من شاشة "الجهاز".'),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
