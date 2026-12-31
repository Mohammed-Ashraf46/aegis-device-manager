import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'features/auth/login_screen.dart';
import 'features/devices/device_detail_screen.dart';
import 'features/shell/home_shell.dart';
import 'providers.dart';
import 'theme/admin_theme.dart';
import 'theme/ambient_background.dart';

CustomTransitionPage<void> _buildTransitionPage({
  required LocalKey key,
  required Widget child,
}) {
  return CustomTransitionPage<void>(
    key: key,
    child: child,
    transitionDuration: const Duration(milliseconds: 240),
    reverseTransitionDuration: const Duration(milliseconds: 200),
    transitionsBuilder: (context, animation, secondaryAnimation, child) {
      final curved = CurvedAnimation(parent: animation, curve: Curves.easeOutCubic);
      return FadeTransition(
        opacity: curved,
        child: SlideTransition(
          position: Tween<Offset>(
            begin: const Offset(0, 0.025),
            end: Offset.zero,
          ).animate(curved),
          child: child,
        ),
      );
    },
  );
}

final GoRouter adminRouter = GoRouter(
  routes: [
    GoRoute(
      path: '/',
      pageBuilder: (context, state) => _buildTransitionPage(
        key: state.pageKey,
        child: const _Gate(),
      ),
    ),
    GoRoute(
      path: '/device/:id',
      pageBuilder: (context, state) => _buildTransitionPage(
        key: state.pageKey,
        child: DeviceDetailScreen(deviceId: state.pathParameters['id']!),
      ),
    ),
  ],
);

class _Gate extends ConsumerWidget {
  const _Gate();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final user = ref.watch(authControllerProvider);
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 260),
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeInCubic,
      child: user == null
          ? const LoginScreen(key: ValueKey('login'))
          : const HomeShell(key: ValueKey('shell')),
    );
  }
}

class AdminApp extends StatelessWidget {
  const AdminApp({super.key});

  @override
  Widget build(BuildContext context) {
    final darkTheme = AegisAdminTheme.build();
    return MaterialApp.router(
      title: 'Aegis Admin',
      debugShowCheckedModeBanner: false,
      locale: const Locale('en', 'US'),
      supportedLocales: const [Locale('en', 'US')],
      theme: darkTheme,
      darkTheme: darkTheme,
      themeMode: ThemeMode.dark,
      builder: (context, child) => Directionality(
        textDirection: TextDirection.ltr,
        child: AmbientBackground(child: child),
      ),
      routerConfig: adminRouter,
    );
  }
}
