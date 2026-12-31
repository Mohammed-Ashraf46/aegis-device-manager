# ADR 0007 — Device sessions: approval requires a device-held token

Status: accepted (2026-12-26)

## Context
Both Flutter apps sign in with the same Supabase account. `auth.uid()` is
therefore identical on the admin side and on the device side, so
`devices.owner_id = auth.uid()` cannot prove that a request was approved by the
person holding the device. The original `transition_request()` let the admin
account move a request to `accepted`.

## Decision
- Enrollment (`accept_enrollment_v2`) issues a 256-bit random token; only its
  SHA-256 hash is stored in `device_sessions`. The token is returned exactly
  once and kept on the device in platform secure storage.
- Device-originated events (`delivered`, `accepted`, `rejected`, `completed`,
  `failed`) require that token via `device_transition_request`. The session
  must belong to the request's device and both the session and the device must
  not be revoked.
- The owner account may only cancel (`expired`) through `transition_request`.
- `revoke_device` revokes every session of the device; revocation is checked on
  every device RPC, so an already-issued token stops working immediately.
- `device_sessions` has RLS enabled with no policies and no grants.

## Consequences
- Admin approval bypass is impossible at the database layer, covered by the
  SQL tests.
- Re-enrolling a device issues an additional session; old sessions stay valid
  until revoked (same device, same owner).
- The device app must handle "no session" (device was revoked or app data
  cleared) by asking the owner to pair again.
