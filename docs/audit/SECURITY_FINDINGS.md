# Security findings — Aegis Device Manager

Date: 2026-12-26
Method: manual review of `supabase/migrations/*.sql`,
`packages/domain`, both Flutter apps, plus the SQL test run described in
`INITIAL_AUDIT.md` §4.

---

## SEC-01 — Administrator can approve its own request (Critical) — FIXED

**Evidence (before).** `20261225090100_functions.sql`, `transition_request`:

```sql
perform 1 from public.devices d
 where d.id = v_req.device_id and d.owner_id = v_uid and d.revoked_at is null;
...
if p_event not in ('delivered','accepted','rejected','expired','completed','failed') then ...
update public.requests set state = p_event where id = p_request_id;
```

Both apps authenticate as the same user, so `d.owner_id = auth.uid()` is true
for the admin as well. Calling `transition_request(id, 'accepted')` from the
admin account moved the request to `accepted` with no device involvement.

**Impact.** The core promise of the product ("nothing starts until the device
owner explicitly approves") was unenforceable. Every consent-gated capability
could be started by the administrator alone.

**Fix.** New migration `20261226090000_device_sessions.sql`:

- `device_sessions (device_id, token_hash, revoked_at, last_seen_at)` — the
  server generates a 256-bit token at enrollment and stores only its SHA-256
  hash. The table has RLS with no policy and no grants: clients cannot read it.
- `accept_enrollment_v2()` returns `(device_id, device_token)` once; the
  legacy `accept_enrollment()` is revoked from `authenticated`.
- `device_transition_request(request_id, device_token, event)` is the only
  path for `delivered | accepted | rejected | completed | failed`. It resolves
  the token (`device_session_device()`), requires the session's device to be
  the request's device and not revoked, then applies the same state machine.
- `transition_request(request_id, event)` now accepts **only `expired`** (owner
  cancellation) and raises `42501` for any other event.
- The device app stores the token in platform secure storage and uses it for
  `heartbeat_device_token` and `device_transition_request`.

**Tests.** `supabase/tests/rls_test.sql` §5–§6: owner `transition_request(…,
'accepted')` and `(…, 'delivered')` must raise `insufficient_privilege`; a
bogus token must raise; a valid token walks `delivered → accepted → completed`.

---

## SEC-02 — Revocation did not invalidate an existing device session (High) — FIXED

**Evidence (before).** `revoke_device()` set `devices.revoked_at` and expired
open requests. Nothing else consulted `revoked_at` for device-originated
actions, and there was no device credential to revoke.

**Fix.** `revoke_device()` also sets `device_sessions.revoked_at = now()` for
every session of that device. `device_session_device()` joins
`devices` and requires `d.revoked_at is null`, so revocation takes effect on
the very next call even if the device still holds a valid token.

**Tests.** `rls_test.sql` §8: after `revoke_device`, the token that worked a
moment earlier must fail `device_transition_request` and
`heartbeat_device_token` with `insufficient_privilege`, and `create_request`
must fail too.

---

## SEC-03 — `audit_events` / `request_events` were not append-only (Medium) — FIXED

**Evidence (before).** The schema comment said "append-only", but the
`authenticated` role kept UPDATE/DELETE grants (default privileges in the SQL
harness, and Supabase's default grants) and no trigger prevented mutation.

**Fix.** `forbid_mutation()` trigger `before update or delete` on both tables,
plus `revoke update, delete … from authenticated, anon`.

**Tests.** `rls_test.sql` §7: UPDATE and DELETE on `audit_events`, and UPDATE
on `request_events`, must raise `insufficient_privilege`.

---

## SEC-04 — Checksum convention and storage quota were not enforced (Medium) — FIXED

**Evidence (before).** `register_shared_file` inserted `p_checksum` verbatim
(`'abc'` passed in the test suite) and had no size accounting; only the bucket's
100 MB per-object limit existed.

**Fix.** In the new migration:

- checksum must match `^[0-9a-f]{64}$` (lowercase hex SHA-256 of the plaintext
  object) — convention documented here and in the function comment;
- per-device quota 500 MB (`524288000` bytes) summed from `shared_files`; over
  quota raises `54000` and writes a `file.quota_exceeded` / `denied` audit row.

**Tests.** `rls_test.sql` §9: `'abc'` rejected with `invalid_parameter_value`;
a 600 MB registration rejected with `program_limit_exceeded`.

---

## SEC-05 — Unimplemented request types offered as working features (Medium) — MITIGATED

**Evidence.** `RequestType` has five values; the device app only implements
`screenshare` (and only as a consent prototype). The admin bottom sheet listed
all five, and `create_request` accepts all five.

**Mitigation this round.** `RequestType.isAvailable` added to the domain model;
the admin bottom sheet disables everything except "Share screen" with the
subtitle "Not available in this build". The admin can now also cancel a pending
request (`transition_request(id,'expired')`), which is the only owner-side
transition the server accepts.

**Still open.** `create_request` in SQL still accepts the four other type
strings. A client that bypasses the UI can create them; the device will show a
request it cannot fulfil. Restricting the enum server-side is a one-line CHECK
change, deferred until the corresponding device handlers exist (see
`IMPLEMENTATION_GAPS.md`).

---

## SEC-06 — Orphan storage uploads are not covered by the quota (Low) — OPEN

The upload policy on `storage.objects` allows the owner to write any object
under `shared-files/<their device id>/…` up to the bucket limit (100 MB per
object) without registering it. Quota accounting only counts rows in
`shared_files`. A direct Storage client could therefore fill the bucket with
unregistered objects. Mitigation would be a Storage-side trigger or a scheduled
reconciler; documented, not implemented.

## SEC-07 — Vault key is not hardware-backed (Info) — OPEN

Keys live in `flutter_secure_storage` (Android
`EncryptedSharedPreferences`, Keystore-wrapped). That is not the same as a
Android Keystore hardware-backed key with `StrongBox`. Do not claim
hardware-backed protection. No key rotation and no recovery code exist — the
in-app text says losing the device means the vault cannot be recovered.

## SEC-08 — No rate limiting on pairing redemption (Low) — OPEN

Enrollment tokens are 122-bit (`gen_random_uuid()` hex), single-use, hashed,
and expire after 10 minutes, so guessing is not practical; still, there is no
attempt counter or lockout. A future migration can add a per-`device_id`
attempt counter checked before the `select … for update`.

## SEC-09 — Workspace enrollment code is a shared secret (Medium) — ACCEPTED, DOCUMENTED

**Context.** Auto-enrollment (ADR 0008) replaces the per-device invitation with one
8-character workspace code (`^[A-Z0-9]{8}$`, 32-symbol alphabet ≈ 40 bits) that is baked
into the device APK and claimed by the admin workspace.

**Risk.** Anyone who extracts the code from an APK (or reads it off the admin screen) can
call `auto_enroll` as `anon` and create devices in that workspace until the 10-device cap
is hit. There is no rate limit on `auto_enroll`; the code is guessable in principle
(40 bits), though a hit also consumes a device slot and writes an audit row.

**Mitigations already in place.**

- `workspaces` has RLS and no grants to `authenticated`/`anon`; the code is only reachable
  through `ensure_workspace` (owner only) and `rotate_workspace_code`.
- `auto_enroll` enforces `max_devices` (default 10, revoked devices do not count) inside
  the definer function, normalises the code, writes an audit row for bad codes and for
  limit hits, and returns a 64-hex (256-bit) per-device token stored only as SHA-256.
- The admin can rotate the code at any time (old code dies immediately, linked devices
  keep their tokens) and revoke any device (which kills its sessions instantly).
- Every device RPC resolves the raw token through `device_session_device()` and never
  trusts a client-supplied device id.

**Still open.** No per-IP/per-code attempt throttling on `auto_enroll` (a future migration
can add an attempt counter). Rotating the code invalidates device APKs built with the old
code until they are rebuilt; the device app keeps a manual code field as a fallback.

---

## Controls verified as sound

- Every exposed table has RLS enabled; policies derive identity from
  `auth.uid()` only; no client payload is trusted for `owner_id` or `role`.
- All privileged functions are `security definer` with `search_path = ''` and
  execute revoked from `public`. The device-side RPCs added in `20261226100000_auto_enroll.sql`
  are granted to `anon` by design (the device app has no account) — each one starts from
  `device_session_device(token)` and returns only the token's own device rows.
- Request idempotency: `unique (device_id, idempotency_key)` + dedupe lookup.
- Expiry is evaluated against the server clock inside the transition.
- Storage bucket is private; reads go through short-lived signed URLs.
- No service-role key or signing credential is present in the repository.
