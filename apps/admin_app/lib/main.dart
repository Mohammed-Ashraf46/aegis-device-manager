import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'app.dart';
import 'core/config.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  if (AdminConfig.isConfigured) {
    await Supabase.initialize(
      url: AdminConfig.supabaseUrl,
      publishableKey: AdminConfig.supabaseAnonKey,
      authOptions: const FlutterAuthClientOptions(autoRefreshToken: true),
    );
  }

  runApp(const ProviderScope(child: AdminApp()));
}
