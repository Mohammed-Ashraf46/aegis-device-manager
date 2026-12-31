# Initial audit — Aegis Device Manager

Date: 2026-12-26
Scope: the repository as delivered in `Aegis-Device-Manager-src.zip` (before the
changes of this audit round). Every statement below was checked by reading the
files or by running the commands listed in §4.

## 1. Repository inventory

| Area | What exists | State |
|---|---|---|
| `apps/device_app` | Flutter app: calculator, AES-256-GCM vault, enrollment, device dashboard, screen-share consent prototype | builds, 19 tests pass |
| `apps/admin_app` | Flutter console: sign-in, device list, device detail, files, audit, requests | builds, 1 test passes |
| `packages/domain` | pure Dart: request state machine, pairing codes, validators, models | 19 tests pass |
| `packages/design_system` | tokens, light/dark themes, state widgets | no tests |
| `supabase/migrations` | 4 migrations: schema, RPC functions, RLS, storage | applies cleanly on PostgreSQL 16 |
| `supabase/tests` | plain-SQL authorization harness (`rls_test.sql`) | passed before the audit (see §4) |
| `docs/adr` | 6 ADRs | consistent with code |
| `.github/workflows/ci.yml` | analyze, unit tests, SQL tests, APK builds | present |

## 2. Backend, as found

Tables: `profiles`, `devices`, `enrollments`, `requests`, `request_events`,
`shared_files`, `audit_events`. RLS is enabled on every exposed table and every
policy is keyed on `auth.uid()` through `devices.owner_id`. No client-supplied
owner id or role is read anywhere.

RPC surface: `create_enrollment_invitation`, `accept_enrollment`,
`reject_enrollment`, `heartbeat_device`, `revoke_device`, `create_request`,
`transition_request`, `register_shared_file`, `expire_stale_requests` — all
`security definer`, `search_path = ''`, execute granted to `authenticated`
only.

### 2.1 Critical structural problem

Both Flutter apps authenticate with **the same Supabase account** (the device
owner is also the administrator). Every RPC therefore sees the same
`auth.uid()` on the admin side and on the device side.

`transition_request(request_id, event)` authorised the caller only by checking
`devices.owner_id = auth.uid()`. It accepted every event, including
`delivered`, `accepted`, `rejected`, `completed`. So the admin account could
approve its own request without the device ever seeing it. The "device
consent" invariant of the whole product did not hold. See
`SECURITY_FINDINGS.md` SEC-01.

### 2.2 Other gaps found

- `revoke_device` only blocked *new* requests: nothing bound an in-flight
  device operation to the device, so "revocation" did not invalidate an
  existing device session (SEC-02).
- `audit_events` and `request_events` were documented as append-only but had
  no enforcement — the `authenticated` role still held UPDATE/DELETE grants and
  no trigger blocked mutation (SEC-03).
- `register_shared_file` accepted any string as a checksum and did not enforce
  a quota; only the bucket's per-object 100 MB limit existed (SEC-04).
- The admin UI offered five request types, of which only `screen_share` has any
  device-side handler (and that one is a prototype behind a flag). The other
  four could be created and would sit pending forever — "unsupported feature
  shown as functional" (SEC-05).
- The admin app had no way to cancel a pending request.

## 3. Flutter, as found

- `DeviceApi` called `accept_enrollment` (returned a device id only),
  `heartbeat_device` and `transition_request` — all authorised by the shared
  account identity. No device secret existed.
- Vault: AES-256-GCM with `AEGV` header, 12-byte random nonce, 16-byte tag,
  key version byte, key in platform secure storage, AAD binds the header.
  **No key rotation and no recovery code** — documented in-app; the spec's
  "recovery strategy" item is a gap.
- Screen sharing: `screen_share_channel.dart` opens the official
  `MediaProjection` consent dialog only; **no frames are captured or
  transmitted**. The UI already labels this as a prototype.
- Tests: 19 domain, 19 device (calculator + vault crypto), 1 admin (login
  screen). No golden tests, no widget tests for enrollment/requests, no
  integration tests.

## 4. What was actually executed in this audit round

| Check | Command | Result |
|---|---|---|
| SQL migrations + authorization tests | `scripts/run_sql_tests.sh` on PostgreSQL 16 | passed (`RLS_TEST_OK`) — first run failed on the new `device_sessions` visibility assertion, fixed in the test, then passed |
| Static analysis | `flutter analyze` in all four packages | no errors, no warnings; only pre-existing `info` notices about `package:flutter/material.dart` deprecation |
| Unit/widget tests | `flutter test` | domain 19/19, device_app 19/19, admin_app 1/1 |
| APK build | not run this round (explicitly out of scope for this pass) | — |

## 5. Severity summary

| ID | Severity | Status after this round |
|---|---|---|
| SEC-01 device approval bypass | Critical | Fixed |
| SEC-02 revocation does not invalidate device session | High | Fixed |
| SEC-03 append-only not enforced | Medium | Fixed |
| SEC-04 checksum/quota not enforced server-side | Medium | Fixed |
| SEC-05 unimplemented request types offered in UI | Medium | Mitigated in UI; server still accepts them (documented) |
| SEC-06 orphan storage uploads not covered by quota | Low | Open (documented) |
| SEC-07 vault key not hardware-backed | Info | Open (documented) |
| SEC-08 no rate limiting on pairing redeem | Low | Open (documented) |

Details and evidence are in `SECURITY_FINDINGS.md`; remaining functional gaps
are in `IMPLEMENTATION_GAPS.md`.
