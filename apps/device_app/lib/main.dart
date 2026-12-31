import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'app.dart';
import 'core/config.dart';
import 'core/secure_store.dart';
import 'data/device_api.dart';
import 'data/vault_command_handler.dart';
import 'data/vault_key_manager.dart';
import 'data/vault_repository.dart';
import 'local_db.dart';
import 'providers.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final sharedDb = LocalDatabase.open();

  if (AppConfig.isConfigured) {
    await Supabase.initialize(
      url: AppConfig.supabaseUrl,
      publishableKey: AppConfig.supabaseAnonKey,
      authOptions: const FlutterAuthClientOptions(
        autoRefreshToken: true,
      ),
    );
    await _registerVaultCommandHandler(sharedDb);
  }

  runApp(
    ProviderScope(
      overrides: [localDbProvider.overrideWithValue(sharedDb)],
      child: const DeviceApp(),
    ),
  );
}

/// Wires the native→Dart vault command bridge so `vault_files` commands are
/// answered even when the calculator UI is not in the foreground. Best-effort:
/// a failure here never stops the app from running.
Future<void> _registerVaultCommandHandler(LocalDatabase sharedDb) async {
  try {
    final store = SecureKeyValueStore();
    final support = await getApplicationSupportDirectory();
    final vaultDir = Directory(p.join(support.path, 'vault'));
    VaultCommandHandler(
      api: DeviceApi(Supabase.instance.client),
      repository: VaultRepository(
        db: sharedDb,
        vaultDir: vaultDir,
      ),
      keyManager: VaultKeyManager(store),
      store: store,
    ).register();
  } catch (_) {
    // The vault command bridge is optional; the app still runs without it.
  }
}