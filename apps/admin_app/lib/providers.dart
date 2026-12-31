import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'core/config.dart';
import 'data/admin_api.dart';

final supabaseClientProvider = Provider<SupabaseClient?>((ref) {
  if (!AdminConfig.isConfigured) return null;
  return Supabase.instance.client;
});

final adminApiProvider = Provider<AdminApi?>((ref) {
  final client = ref.watch(supabaseClientProvider);
  return client == null ? null : AdminApi(client);
});

class AuthController extends StateNotifier<User?> {
  AuthController(this._client) : super(_client?.auth.currentUser) {
    _subscription = _client?.auth.onAuthStateChange.listen((event) {
      state = event.session?.user;
    });
  }

  final SupabaseClient? _client;
  StreamSubscription<AuthState>? _subscription;

  bool get isAvailable => _client != null;

  Future<void> signIn(String email, String password) async {
    await _client!.auth.signInWithPassword(email: email, password: password);
  }

  /// Creates the admin account on the backend (email confirmation depends on
  /// the project's auth settings).
  Future<void> signUp(String email, String password) async {
    final result = await _client!.auth.signUp(email: email, password: password);
    if (result.session == null) {
      throw StateError('confirm-email-required');
    }
  }

  Future<void> signOut() => _client?.auth.signOut() ?? Future.value();

  @override
  void dispose() {
    _subscription?.cancel();
    super.dispose();
  }
}

final authControllerProvider =
    StateNotifierProvider<AuthController, User?>((ref) {
  return AuthController(ref.watch(supabaseClientProvider));
});

/// Watches the signed-in user so all data providers below invalidate when the
/// account changes (avoids serving the previous account's cached results).
final _authUserProvider = Provider<User?>((ref) {
  return ref.watch(authControllerProvider);
});

final devicesProvider = FutureProvider((ref) async {
  ref.watch(_authUserProvider);
  final api = ref.watch(adminApiProvider);
  if (api == null) return const [];
  return api.listDevices();
});

/// The workspace enrollment code shown on the Devices screen.
final workspaceProvider = FutureProvider<WorkspaceInfo>((ref) async {
  ref.watch(_authUserProvider);
  final api = ref.watch(adminApiProvider);
  if (api == null) throw StateError('Backend not configured');
  try {
    return await api.ensureWorkspace(code: AdminConfig.enrollCode);
  } on PostgrestException {
    // The baked code is already claimed by another workspace (very unlikely):
    // fall back to a generated code so the admin is never stuck on an error.
    if (AdminConfig.enrollCode.isNotEmpty) {
      return api.ensureWorkspace();
    }
    rethrow;
  }
});

final filesProvider = FutureProvider((ref) async {
  ref.watch(_authUserProvider);
  final api = ref.watch(adminApiProvider);
  if (api == null) return const [];
  return api.listFiles();
});

final auditProvider = FutureProvider((ref) async {
  ref.watch(_authUserProvider);
  final api = ref.watch(adminApiProvider);
  if (api == null) return const [];
  return api.listAudit();
});
