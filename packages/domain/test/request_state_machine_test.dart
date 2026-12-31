import 'package:aegis_domain/aegis_domain.dart';
import 'package:test/test.dart';

void main() {
  final now = DateTime.utc(2026, 12, 25, 20);
  final expires = now.add(const Duration(minutes: 5));

  TransitionResult step(
    RequestState from,
    RequestState to, {
    bool device = true,
    DateTime? at,
  }) =>
      RequestStateMachine.apply(
        current: from,
        next: to,
        now: at ?? now,
        expiresAt: expires,
        actingAsDevice: device,
      );

  group('happy path', () {
    test('created -> delivered -> accepted -> completed', () {
      expect(step(RequestState.created, RequestState.delivered, device: false).state,
          RequestState.delivered);
      expect(step(RequestState.delivered, RequestState.accepted).state, RequestState.accepted);
      expect(step(RequestState.accepted, RequestState.completed).state, RequestState.completed);
    });
  });

  group('consent is mandatory', () {
    test('an unconsented request can never complete', () {
      expect(step(RequestState.created, RequestState.completed).isOk, isFalse);
      expect(step(RequestState.delivered, RequestState.completed).isOk, isFalse);
    });

    test('the requester cannot self-accept', () {
      expect(step(RequestState.delivered, RequestState.accepted, device: false).error,
          contains('device may consent'));
    });

    test('the device cannot self-deliver', () {
      expect(step(RequestState.created, RequestState.delivered).isOk, isFalse);
    });
  });

  group('terminal states are final', () {
    for (final terminal in [
      RequestState.rejected,
      RequestState.expired,
      RequestState.completed,
      RequestState.failed,
    ]) {
      test('${terminal.name} accepts no further transition', () {
        for (final next in RequestState.values) {
          expect(step(terminal, next).isOk, isFalse);
        }
      });
    }
  });

  group('expiry', () {
    test('an expired request cannot be accepted', () {
      expect(step(RequestState.delivered, RequestState.accepted, at: expires).isOk, isFalse);
    });

    test('an expired undelivered request reports expiry', () {
      final result = step(RequestState.created, RequestState.expired, device: false);
      expect(result.state, RequestState.expired);
    });

    test('the requester cannot bypass expiry by moving to delivered', () {
      final result = step(
        RequestState.created,
        RequestState.delivered,
        device: false,
        at: expires.add(const Duration(seconds: 1)),
      );
      expect(result.isOk, isFalse);
    });

    test('a rejected request is not silently re-expired (no replay)', () {
      expect(step(RequestState.rejected, RequestState.expired).isOk, isFalse);
    });
  });

  test('illegal jumps are rejected', () {
    expect(step(RequestState.created, RequestState.accepted).isOk, isFalse);
    expect(step(RequestState.accepted, RequestState.rejected).isOk, isFalse);
    expect(step(RequestState.completed, RequestState.accepted).isOk, isFalse);
  });
}
