import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import 'core/config.dart';
import 'core/secure_store.dart';
import 'data/device_api.dart';
import 'data/vault_key_manager.dart';
import 'data/vault_repository.dart';
import 'local_db.dart';

final supabaseClientProvider = Provider<SupabaseClient?>((ref) {
  if (!AppConfig.isConfigured) return null;
  return Supabase.instance.client;
});

final deviceApiProvider = Provider<DeviceApi?>((ref) {
  final client = ref.watch(supabaseClientProvider);
  return client == null ? null : DeviceApi(client);
});

final localDbProvider = Provider<LocalDatabase>((ref) {
  final db = LocalDatabase.open();
  ref.onDispose(db.close);
  return db;
});

final keyStoreProvider = Provider<KeyValueStore>((ref) => SecureKeyValueStore());

final keyManagerProvider = Provider<VaultKeyManager>((ref) {
  return VaultKeyManager(ref.watch(keyStoreProvider));
});

final vaultDirProvider = FutureProvider<Directory>((ref) async {
  final support = await getApplicationSupportDirectory();
  return Directory(p.join(support.path, 'vault'));
});

final vaultRepositoryProvider = FutureProvider<VaultRepository>((ref) async {
  final dir = await ref.watch(vaultDirProvider.future);
  return VaultRepository(db: ref.watch(localDbProvider), vaultDir: dir);
});

/// Stable per-install identifier (kept for diagnostics; the server id comes from enrollment).
final deviceIdProvider = FutureProvider<String>((ref) async {
  final store = ref.watch(keyStoreProvider);
  final existing = await store.read('aegis.device.id');
  if (existing != null && existing.isNotEmpty) return existing;
  final generated = const Uuid().v4();
  await store.write('aegis.device.id', generated);
  return generated;
});

/// Device session token issued once by auto_enroll().
/// Required for every device-side call (heartbeat, requests, audit); it is
/// the only credential the device app holds.
final deviceTokenProvider = FutureProvider<String?>((ref) async {
  final store = ref.watch(keyStoreProvider);
  return store.read('aegis.device.token');
});

/// The unlocked vault key. Null while locked.
final vaultKeyProvider = StateProvider<SecretKey?>((ref) => null);
