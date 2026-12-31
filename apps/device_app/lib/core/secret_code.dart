import 'dart:convert';

import 'package:crypto/crypto.dart';

/// Normalises and hashes the secret calculator code.
///
/// The user picks an expression (for example `5+7` or `2580`). Typing that exact
/// expression followed by `=` — or any expression whose result equals the code —
/// opens the vault.
class SecretCode {
  static const String storageKey = 'aegis.secret.hash';
  static const String setupKey = 'aegis.setup.done';

  static String normalize(String raw) {
    return raw
        .replaceAll('×', '*')
        .replaceAll('÷', '/')
        .replaceAll('−', '-')
        .replaceAll(' ', '')
        .trim();
  }

  static String hash(String raw) =>
      sha256.convert(utf8.encode(normalize(raw))).toString();

  static bool matches(String candidate, String storedHash) {
    final value = normalize(candidate);
    if (value.isEmpty) return false;
    return hash(value) == storedHash;
  }
}
