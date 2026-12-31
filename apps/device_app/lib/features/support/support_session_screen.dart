import 'package:aegis_design_system/aegis_design_system.dart';
import 'package:flutter/material.dart';

import '../../core/config.dart';
import 'screen_share_channel.dart';

/// Consent-based screen sharing prototype (phase 6). Behind the
/// ENABLE_SCREEN_SHARE build flag; the OS consent dialog is the only way a
/// session can start, and a persistent banner + stop control is always shown.
class SupportSessionScreen extends StatefulWidget {
  const SupportSessionScreen({super.key});

  @override
  State<SupportSessionScreen> createState() => _SupportSessionScreenState();
}

class _SupportSessionScreenState extends State<SupportSessionScreen> {
  final ScreenShareChannel _channel = ScreenShareChannel();
  bool _supported = false;
  bool _active = false;
  bool _busy = false;
  String? _message;

  @override
  void initState() {
    super.initState();
    _checkSupport();
  }

  Future<void> _checkSupport() async {
    if (!AppConfig.enableScreenShareProto) {
      setState(() => _message = 'Screen sharing is behind a feature flag and is off in this build.');
      return;
    }
    final supported = await _channel.isSupported();
    if (!mounted) return;
    setState(() {
      _supported = supported;
      if (!supported) _message = 'This platform does not expose screen capture in this prototype.';
    });
  }

  Future<void> _start() async {
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      final granted = await _channel.requestConsent();
      if (!mounted) return;
      setState(() {
        _active = granted;
        if (!granted) _message = 'Permission was not granted, so nothing is being shared.';
      });
    } on ScreenShareUnavailable catch (error) {
      if (mounted) setState(() => _message = error.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _stop() async {
    await _channel.stop();
    if (!mounted) return;
    setState(() {
      _active = false;
      _message = 'Sharing stopped.';
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Screen sharing')),
      body: ListView(
        padding: const EdgeInsets.all(AegisTokens.spaceMd),
        children: [
          if (_active)
            const Padding(
              padding: EdgeInsets.only(bottom: 12),
              child: BannerNote(
                message: 'Consent granted. This MVP prototype does not transmit any frames yet.',
                tone: StatusTone.warning,
                icon: Icons.fiber_manual_record,
              ),
            ),
          const SectionCard(
            title: 'How this works',
            subtitle: 'Nothing is captured silently',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('1. The system asks for your permission every single time.'),
                SizedBox(height: 6),
                Text('2. A visible indicator stays on screen while sharing is active.'),
                SizedBox(height: 6),
                Text('3. You can stop at any time with the button below.'),
              ],
            ),
          ),
          const SizedBox(height: 16),
          if (_message != null) ...[
            BannerNote(message: _message!, icon: Icons.info_outline),
            const SizedBox(height: 12),
          ],
          if (_active)
            FilledButton.icon(
              onPressed: _stop,
              style: FilledButton.styleFrom(backgroundColor: AegisTokens.danger),
              icon: const Icon(Icons.stop_circle_outlined),
              label: const Text('Stop sharing'),
            )
          else
            FilledButton.icon(
              onPressed: (_busy || !_supported) ? null : _start,
              icon: const Icon(Icons.screen_share_outlined),
              label: Text(_busy ? 'Waiting for permission…' : 'Start sharing'),
            ),
        ],
      ),
    );
  }
}
