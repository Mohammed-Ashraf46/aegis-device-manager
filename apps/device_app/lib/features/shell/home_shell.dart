import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/device_info.dart';
import '../../providers.dart';
import '../calculator/calculator_screen.dart';
import '../device/device_screen.dart';
import '../enroll/enroll_screen.dart';
import '../vault/vault_screen.dart';

class HomeShell extends ConsumerStatefulWidget {
  const HomeShell({super.key});

  @override
  ConsumerState<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends ConsumerState<HomeShell> with WidgetsBindingObserver {
  int _index = 0;
  Timer? _timer;

  static const List<String> _titles = ['الحاسبة', 'الخزنة', 'الجهاز', 'الربط'];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _timer = Timer.periodic(const Duration(seconds: 60), (_) => _pushHeartbeat());
    WidgetsBinding.instance.addPostFrameCallback((_) => _pushHeartbeat());
  }

  @override
  void dispose() {
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _pushHeartbeat();
  }

  /// Keeps the device marked online and refreshes the info shown to the admin.
  Future<void> _pushHeartbeat() async {
    final api = ref.read(deviceApiProvider);
    final token = await ref.read(deviceTokenProvider.future);
    if (api == null || token == null) return;
    try {
      final info = await DeviceInfoCollector.collect();
      await api.updateInfo(token, info);
      final device = await api.fetchSelf(token);
      if (device != null) await api.heartbeat(device.id, token);
    } catch (_) {
      // offline: the next tick retries
    }
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(title: Text(_titles[_index])),
        body: IndexedStack(
          index: _index,
          children: const [
            CalculatorScreen(),
            VaultScreen(),
            DeviceScreen(),
            _EnrollTab(),
          ],
        ),
        bottomNavigationBar: NavigationBar(
          selectedIndex: _index,
          onDestinationSelected: (value) => setState(() => _index = value),
          destinations: const [
            NavigationDestination(
              icon: Icon(Icons.calculate_outlined),
              selectedIcon: Icon(Icons.calculate),
              label: 'الحاسبة',
            ),
            NavigationDestination(
              icon: Icon(Icons.lock_outline),
              selectedIcon: Icon(Icons.lock),
              label: 'الخزنة',
            ),
            NavigationDestination(
              icon: Icon(Icons.phone_android_outlined),
              selectedIcon: Icon(Icons.phone_android),
              label: 'الجهاز',
            ),
            NavigationDestination(
              icon: Icon(Icons.link_outlined),
              selectedIcon: Icon(Icons.link),
              label: 'الربط',
            ),
          ],
        ),
      ),
    );
  }
}

class _EnrollTab extends ConsumerWidget {
  const _EnrollTab();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return const EnrollScreen(autoAttempt: false);
  }
}
