import 'package:aegis_domain/aegis_domain.dart';
import 'package:test/test.dart';

void main() {
  final now = DateTime.utc(2026, 12, 25, 20);
  final token = '0123456789abcdef0123456789abcdef';

  test('normalizes grouped and mixed-case input', () {
    expect(Pairing.normalize('0123-4567-89AB-cdef'), '0123456789abcdef');
    expect(Pairing.looksValid('0123-4567-89ab-cdef-0123-4567-89ab-cdef'), isTrue);
  });

  test('formats for display in groups of four', () {
    expect(Pairing.format(token), '0123-4567-89ab-cdef-0123-4567-89ab-cdef');
  });

  test('rejects malformed tokens', () {
    expect(
      Pairing.validate('hello', expiresAt: now.add(const Duration(minutes: 1)), alreadyUsed: false, now: now),
      PairingCheck.malformed,
    );
    expect(
      Pairing.validate('zzzz', expiresAt: now.add(const Duration(minutes: 1)), alreadyUsed: false, now: now),
      PairingCheck.malformed,
    );
  });

  test('rejects an expired invitation', () {
    expect(
      Pairing.validate(token, expiresAt: now.subtract(const Duration(seconds: 1)), alreadyUsed: false, now: now),
      PairingCheck.expired,
    );
  });

  test('rejects a replayed invitation', () {
    expect(
      Pairing.validate(token, expiresAt: now.add(const Duration(minutes: 1)), alreadyUsed: true, now: now),
      PairingCheck.alreadyUsed,
    );
  });

  test('accepts a fresh invitation', () {
    expect(
      Pairing.validate(token, expiresAt: now.add(const Duration(minutes: 1)), alreadyUsed: false, now: now),
      PairingCheck.ok,
    );
  });
}
