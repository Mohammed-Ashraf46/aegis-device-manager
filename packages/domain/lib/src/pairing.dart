/// Pairing-code rules and client-side format validation.
///
/// The raw token is generated server-side and only its SHA-256 hash is stored.
/// The client validates shape/expiry locally for good UX, but the database
/// always re-checks expiry, single-use and ownership.
library;

enum PairingCheck { ok, malformed, expired, alreadyUsed }

abstract class Pairing {
  static const int tokenBytes = 16;
  static const int tokenLength = tokenBytes * 2; // hex
  static const Duration defaultTtl = Duration(minutes: 10);

  static final RegExp _hex = RegExp(r'^[0-9a-f]+$');

  /// Accepts the exact 32-char lowercase hex token, or the grouped display
  /// form `XXXX-XXXX-...` produced by [format] so people can type it.
  static PairingCheck validate(
    String rawToken, {
    required DateTime expiresAt,
    required bool alreadyUsed,
    required DateTime now,
  }) {
    final token = normalize(rawToken);
    if (token.length != tokenLength || !_hex.hasMatch(token)) {
      return PairingCheck.malformed;
    }
    if (alreadyUsed) return PairingCheck.alreadyUsed;
    if (!now.isBefore(expiresAt)) return PairingCheck.expired;
    return PairingCheck.ok;
  }

  static String normalize(String raw) =>
      raw.replaceAll(RegExp(r'[\s-]'), '').toLowerCase();

  /// Groups the code for display: 4 chars at a time.
  static String format(String raw) {
    final token = normalize(raw);
    final buffer = StringBuffer();
    for (var i = 0; i < token.length; i += 4) {
      if (i > 0) buffer.write('-');
      buffer.write(token.substring(i, i + 4 > token.length ? token.length : i + 4));
    }
    return buffer.toString();
  }

  /// Local pre-check used only to enable/disable the "Redeem" button.
  static bool looksValid(String raw) {
    final token = normalize(raw);
    return token.length == tokenLength && _hex.hasMatch(token);
  }
}
