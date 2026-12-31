import 'package:aegis_design_system/aegis_design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'core/config.dart';
import 'core/device_theme.dart';
import 'core/engine_channel.dart';
import 'core/secret_code.dart';
import 'features/calculator/calculator_screen.dart';
import 'features/device/device_screen.dart';
import 'features/setup/setup_screen.dart';
import 'features/support/support_session_screen.dart';
import 'features/vault/vault_screen.dart';
import 'providers.dart';

CustomTransitionPage<void> _transitionPage({
  required LocalKey key,
  required Widget child,
}) {
  return CustomTransitionPage<void>(
    key: key,
    child: child,
    transitionDuration: const Duration(milliseconds: 220),
    reverseTransitionDuration: const Duration(milliseconds: 180),
    transitionsBuilder: (context, animation, secondaryAnimation, child) {
      final curved = CurvedAnimation(parent: animation, curve: Curves.easeOutCubic);
      return FadeTransition(
        opacity: curved,
        child: SlideTransition(
          position: Tween<Offset>(
            begin: const Offset(0, 0.02),
            end: Offset.zero,
          ).animate(curved),
          child: child,
        ),
      );
    },
  );
}

final GoRouter appRouter = GoRouter(
  routes: [
    GoRoute(
      path: '/',
      pageBuilder: (context, state) => _transitionPage(
        key: state.pageKey,
        child: const _DeviceGate(),
      ),
    ),
    GoRoute(
      path: '/vault',
      pageBuilder: (context, state) => _transitionPage(
        key: state.pageKey,
        child: const _VaultRoute(),
      ),
    ),
    GoRoute(
      path: '/status',
      pageBuilder: (context, state) => _transitionPage(
        key: state.pageKey,
        child: const _StatusRoute(),
      ),
    ),
    GoRoute(
      path: '/support',
      pageBuilder: (context, state) => _transitionPage(
        key: state.pageKey,
        child: const _SupportRoute(),
      ),
    ),
  ],
);

/// Decides what the app shows:
///   1. first-run setup (secret code + permissions + link) — once,
///   2. the calculator after that. The vault opens from the secret expression.
class _DeviceGate extends ConsumerStatefulWidget {
  const _DeviceGate();

  @override
  ConsumerState<_DeviceGate> createState() => _DeviceGateState();
}

class _DeviceGateState extends ConsumerState<_DeviceGate> {
  bool? _ready;
  bool _startedService = false;

  @override
  void initState() {
    super.initState();
    _check();
  }

  Future<void> _check() async {
    final store = ref.read(keyStoreProvider);
    final done = await store.read(SecretCode.setupKey);
    var token = await store.read('aegis.device.token');
    if (done != '1') {
      token = null;
    }
    if (token != null && !_startedService) {
      _startedService = true;
      final deviceId = await store.read('aegis.device.id') ?? '';
      await EngineChannel.saveSession(token: token, deviceId: deviceId);
      await EngineChannel.startService();
    }
    if (!mounted) return;
    setState(() => _ready = token != null);
  }

  @override
  Widget build(BuildContext context) {
    if (!AppConfig.isConfigured) {
      return const Directionality(
        textDirection: TextDirection.rtl,
        child: Scaffold(
          body: Center(
            child: StatePlaceholder(
              icon: Icons.cloud_off_outlined,
              title: 'السيرفر مش متظبط',
              message: 'النسخة دي اتبنت من غير إعدادات السيرفر — تواصل مع الأدمن.',
              isError: true,
            ),
          ),
        ),
      );
    }

    if (_ready == null) {
      return Directionality(
        textDirection: TextDirection.rtl,
        child: Scaffold(
          body: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.calculate_rounded,
                  size: 48,
                  color: Theme.of(context).colorScheme.primary,
                ),
                const SizedBox(height: 12),
                Text(
                  'جاري التجهيز…',
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
              ],
            ),
          ),
        ),
      );
    }

    if (_ready == false) {
      return SetupScreen(onDone: () async {
        await _check();
        if (mounted) setState(() {});
      });
    }

    return const Scaffold(body: CalculatorScreen());
  }
}

class _VaultRoute extends StatelessWidget {
  const _VaultRoute();

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('الخزنة'),
          leading: IconButton(
            tooltip: 'رجوع للحاسبة',
            icon: const Icon(Icons.lock_outline),
            onPressed: () => context.go('/'),
          ),
          actions: [
            IconButton(
              tooltip: 'حالة الجهاز',
              icon: const Icon(Icons.tune_rounded),
              onPressed: () => context.push('/status'),
            ),
          ],
          bottom: const PreferredSize(
            preferredSize: Size.fromHeight(1),
            child: Divider(height: 1),
          ),
        ),
        body: const VaultScreen(),
      ),
    );
  }
}

class _StatusRoute extends StatelessWidget {
  const _StatusRoute();

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('حالة الجهاز'),
          leading: IconButton(
            icon: const Icon(Icons.arrow_back),
            onPressed: () {
              if (context.canPop()) {
                context.pop();
              } else {
                context.go('/');
              }
            },
          ),
          bottom: const PreferredSize(
            preferredSize: Size.fromHeight(1),
            child: Divider(height: 1),
          ),
        ),
        body: const DeviceScreen(),
      ),
    );
  }
}

class _SupportRoute extends StatelessWidget {
  const _SupportRoute();

  @override
  Widget build(BuildContext context) {
    return const Directionality(
      textDirection: TextDirection.rtl,
      child: SupportSessionScreen(),
    );
  }
}

class DeviceApp extends StatelessWidget {
  const DeviceApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp.router(
      title: 'الحاسبة',
      debugShowCheckedModeBanner: false,
      theme: DeviceTheme.light(),
      darkTheme: DeviceTheme.dark(),
      themeMode: ThemeMode.system,
      routerConfig: appRouter,
    );
  }
}
