/// Request lifecycle. Mirrored 1:1 by `public.transition_request()` in SQL so
/// the client and the database cannot disagree about what is allowed.
///
///   created -> delivered -> accepted | rejected | expired
///   accepted -> completed | failed
///
/// Only an accepted request can complete, and no transition ever leaves a
/// terminal state. Replays of an already-applied transition are rejected.
library;

import 'models/request.dart';

class TransitionResult {
  const TransitionResult.ok(this.state) : error = null;
  const TransitionResult.rejected(this.error) : state = null;

  final RequestState? state;
  final String? error;

  bool get isOk => state != null;
}

abstract class RequestStateMachine {
  static const Map<RequestState, Set<RequestState>> allowed = {
    RequestState.created: {RequestState.delivered, RequestState.expired},
    RequestState.delivered: {
      RequestState.accepted,
      RequestState.rejected,
      RequestState.expired,
    },
    RequestState.accepted: {RequestState.completed, RequestState.failed},
    RequestState.rejected: {},
    RequestState.expired: {},
    RequestState.completed: {},
    RequestState.failed: {},
  };

  static bool canTransition(RequestState from, RequestState to) =>
      allowed[from]!.contains(to);

  /// Applies [event] to [current]. The device may only accept/reject; the
  /// requester may only create and (optionally) cancel before delivery.
  static TransitionResult apply({
    required RequestState current,
    required RequestState next,
    required DateTime now,
    required DateTime expiresAt,
    required bool actingAsDevice,
  }) {
    if (current.isTerminal) {
      return TransitionResult.rejected('request is already ${current.name}');
    }

    // Expiry is a server-side clock decision, never a client claim.
    if (!actingAsDevice &&
        next != RequestState.expired &&
        next != RequestState.failed &&
        !now.isBefore(expiresAt) &&
        current != RequestState.accepted) {
      return TransitionResult.rejected('request expired');
    }

    final isDeviceDecision = next == RequestState.accepted ||
        next == RequestState.rejected ||
        next == RequestState.completed ||
        next == RequestState.failed;

    if (isDeviceDecision && !actingAsDevice) {
      return TransitionResult.rejected('only the device may consent or report results');
    }
    if ((next == RequestState.delivered) && actingAsDevice) {
      return TransitionResult.rejected('only the server delivers requests');
    }
    if (!canTransition(current, next)) {
      return TransitionResult.rejected('illegal transition ${current.name} -> ${next.name}');
    }
    if (next == RequestState.accepted && !now.isBefore(expiresAt)) {
      return TransitionResult.rejected('request expired before consent');
    }
    return TransitionResult.ok(next);
  }
}
