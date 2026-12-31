# ADR 0002 — Request lifecycle is a server-enforced state machine

Status: accepted

## Context
Support requests must be consent-based, expire, and never be replayed. Client-side checks alone can be bypassed.

## Decision
`created -> delivered -> accepted|rejected|expired`, `accepted -> completed|failed`. Terminal states never transition. The same rules exist in `packages/domain/lib/src/request_state_machine.dart` and in the SQL function `transition_request()`. Transitions are recorded atomically with a row in `request_events`. Requests carry an `idempotency_key` that is unique per actor.

## Consequences
- Illegal transitions and replays are rejected server-side.
- Only an accepted request can complete; a request without consent can never start capture.
