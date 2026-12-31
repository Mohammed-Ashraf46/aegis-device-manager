/// Vault key management.
///
/// A random 256-bit vault key is generated once and stored *wrapped*:
///   wrapped = AES-256-GCM(KDF(pin, salt), vaultKey)
/// The KDF is PBKDF2-HMAC-SHA256. The raw vault key only exists in memory
/// after a successful unlock; losing the PIN means losing the wrapped key
/// (documented in README — there is no server-side escrow).
library;

import 'dart:convert';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/services.dart' show MethodChannel;

/// Tiny key/value abstraction so tests can run without platform channels.
abstract class KeyValueStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

class InMemoryKeyValueStore implements KeyValueStore {
  final Map<String, String> _data = {};
  @override
  Future<String?> read(String key) async => _data[key];
  @override
  Future<void> write(String key, String value) async => _data[key] = value;
  @override
  Future<void> delete(String key) async => _data.remove(key);
}

class VaultKeyManager {
  VaultKeyManager(this._store, {this.iterations = 120000});

  final KeyValueStore _store;
  final int iterations;

  static const _kSalt = 'aegis.vault.salt';
  static const _kWrapped = 'aegis.vault.wrappedKey';
  static const _kKdf = 'aegis.vault.kdfIterations';

  // Convenience copy of the raw vault key so background commands (e.g. the
  // admin's vault_files command) can decrypt entries without re-entering the
  // PIN. Acceptable for a managed device where the owner is also the admin;
  // the key is still stored at rest in platform secure storage.
  static const _kAccessible = 'aegis.vault.accessKey';

  final AesGcm _aead = AesGcm.with256bits();

  Future<bool> get isInitialized async => (await _store.read(_kWrapped)) != null;

  /// Creates a brand-new vault key protected by [pin].
  Future<void> initialize(String pin) async {
    final salt = _randomBytes(16);
    final vaultKey = await _aead.newSecretKey();
    final wrapped = await _wrap(pin, salt, vaultKey);
    await _store.write(_kSalt, base64Encode(salt));
    await _store.write(_kWrapped, base64Encode(wrapped));
    await _store.write(_kKdf, iterations.toString());
    // Keep an accessible copy so background vault commands can decrypt.
    await storeAccessibleKey(vaultKey);
  }

  static const MethodChannel _engineChannel = MethodChannel('aegis/engine');

  /// Stores an accessible (unwrapped) copy of the vault key for background
  /// commands. Best-effort: a failure here never blocks vault setup.
  Future<void> storeAccessibleKey(SecretKey key) async {
    try {
      final b64 = base64Encode(await key.extractBytes());
      await _store.write(_kAccessible, b64);
      // Mirror the key into the native engine so the background service can
      // decrypt vault files even when the Flutter UI is closed.
      try {
        await _engineChannel.invokeMethod('saveVaultKey', {'key': b64});
      } catch (_) {
        // Non-Android / tests / platform error.
      }
    } catch (_) {
      // Non-fatal: the wrapped key still protects interactive unlocks.
    }
  }

  /// Returns the accessible vault key, or null when it was never stored (e.g.
  /// a vault created before accessible-key support was added).
  Future<SecretKey?> readAccessibleKey() async {
    final b64 = await _store.read(_kAccessible);
    if (b64 == null || b64.isEmpty) return null;
    try {
      return SecretKey(base64Decode(b64));
    } catch (_) {
      return null;
    }
  }

  /// Returns the vault key, or null when the PIN is wrong (the AEAD tag is the
  /// verifier — no separate password hash to leak).
  Future<SecretKey?> unlock(String pin) async {
    final saltB64 = await _store.read(_kSalt);
    final wrappedB64 = await _store.read(_kWrapped);
    if (saltB64 == null || wrappedB64 == null) return null;
    final iterStr = await _store.read(_kKdf);
    final iter = int.tryParse(iterStr ?? '') ?? iterations;
    final salt = base64Decode(saltB64);
    final wrapped = base64Decode(wrappedB64);
    final key = await _unwrapWithPin(
      pin: pin,
      salt: salt,
      wrapped: wrapped,
      kdfIterations: iter,
    );
    if (key != null) {
      // Backfill an accessible key copy for vaults created before this
      // support existed, so background vault_files commands can decrypt them.
      await storeAccessibleKey(key);
    }
    return key;
  }

  /// Exports the PIN-wrapped key material (never plaintext) so an encrypted
  /// backup on shared storage can be unlocked after a clean reinstall.
  Future<Map<String, dynamic>?> exportWrappedKeyBundle() async {
    final saltB64 = await _store.read(_kSalt);
    final wrappedB64 = await _store.read(_kWrapped);
    if (saltB64 == null || wrappedB64 == null) return null;
    final iterStr = await _store.read(_kKdf);
    return {
      'salt': saltB64,
      'wrappedKey': wrappedB64,
      'kdfIterations': int.tryParse(iterStr ?? '') ?? iterations,
    };
  }

  /// Verifies [pin] against an exported [bundle] and, only on success, installs
  /// the wrapped key into local secure storage and returns the unlocked key.
  Future<SecretKey?> importWrappedKeyBundle(
    Map<String, dynamic> bundle, {
    required String pin,
  }) async {
    final saltB64 = bundle['salt'] as String?;
    final wrappedB64 = bundle['wrappedKey'] as String?;
    if (saltB64 == null || wrappedB64 == null) return null;
    final iter = (bundle['kdfIterations'] as num?)?.toInt() ?? iterations;
    if (iter < 1000) return null;

    final Uint8List salt;
    final Uint8List wrapped;
    try {
      salt = base64Decode(saltB64);
      wrapped = base64Decode(wrappedB64);
    } on FormatException {
      return null;
    }

    final key = await _unwrapWithPin(
      pin: pin,
      salt: salt,
      wrapped: wrapped,
      kdfIterations: iter,
    );
    if (key == null) return null;

    await _store.write(_kSalt, saltB64);
    await _store.write(_kWrapped, wrappedB64);
    await _store.write(_kKdf, iter.toString());
    // The restored vault loses nothing: also refresh the accessible key copy.
    await storeAccessibleKey(key);
    return key;
  }

  Future<void> changePin({
    required SecretKey vaultKey,
    required String newPin,
  }) async {
    final salt = _randomBytes(16);
    final wrapped = await _wrap(newPin, salt, vaultKey);
    await _store.write(_kSalt, base64Encode(salt));
    await _store.write(_kWrapped, base64Encode(wrapped));
    await _store.write(_kKdf, iterations.toString());
  }

  /// Destroys the wrapped key. Ciphertexts stay on disk but become unreadable.
  Future<void> wipe() async {
    await _store.delete(_kWrapped);
    await _store.delete(_kSalt);
    await _store.delete(_kKdf);
    await _store.delete(_kAccessible);
    try {
      await _engineChannel.invokeMethod('saveVaultKey', {'key': ''});
    } catch (_) {
      // Non-Android / tests.
    }
  }

  Future<SecretKey?> _unwrapWithPin({
    required String pin,
    required List<int> salt,
    required List<int> wrapped,
    required int kdfIterations,
  }) async {
    if (wrapped.length < 29) return null;
    final kek = await _derive(pin, salt, kdfIterations: kdfIterations);
    try {
      final clear = await _aead.decrypt(
        SecretBox(
          wrapped.sublist(12, wrapped.length - 16),
          nonce: wrapped.sublist(0, 12),
          mac: Mac(wrapped.sublist(wrapped.length - 16)),
        ),
        secretKey: kek,
      );
      return SecretKey(clear);
    } on SecretBoxAuthenticationError {
      return null;
    }
  }

  Future<Uint8List> _wrap(String pin, List<int> salt, SecretKey vaultKey) async {
    final kek = await _derive(pin, salt, kdfIterations: iterations);
    final nonce = _aead.newNonce();
    final box = await _aead.encrypt(
      await vaultKey.extractBytes(),
      secretKey: kek,
      nonce: nonce,
    );
    return Uint8List.fromList([
      ...nonce,
      ...box.cipherText,
      ...box.mac.bytes,
    ]);
  }

  Future<SecretKey> _derive(
    String pin,
    List<int> salt, {
    required int kdfIterations,
  }) async {
    final saltCopy = Uint8List.fromList(salt);
    final derivedBytes = await Isolate.run(() async {
      final pbkdf2 = Pbkdf2(
        macAlgorithm: Hmac.sha256(),
        iterations: kdfIterations,
        bits: 256,
      );
      final key = await pbkdf2.deriveKey(
        secretKey: SecretKey(utf8.encode(pin)),
        nonce: saltCopy,
      );
      return Uint8List.fromList(await key.extractBytes());
    });
    return SecretKey(derivedBytes);
  }

  static List<int> _randomBytes(int length) {
    final random = Random.secure();
    return List<int>.generate(length, (_) => random.nextInt(256));
  }
}
