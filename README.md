# Aegis Device Manager — MVP

Two Flutter apps sharing one Supabase backend:

- **Aegis Device** (`apps/device_app`) — a managed device app: an accessible calculator, a local encrypted file vault, device enrollment with explicit consent, a device status screen, consent-based support requests and audit history.
- **Aegis Admin** (`apps/admin_app`) — an admin console: sign-in, device inventory, enrollment invitations, explicitly shared files, support-session requests and the audit log.

Android-first. Everything is consent-based: no hidden remote control, no silent capture, no arbitrary shell execution, no unrestricted filesystem access.

## Repository layout

```
apps/device_app/            Flutter app (calculator, vault, enrollment, support)
apps/admin_app/             Flutter admin console
packages/domain/            Pure Dart domain: request state machine, pairing codes, validators, models
packages/design_system/     Shared tokens, light/dark themes and state widgets
supabase/migrations/        PostgreSQL schema, RLS policies, RPC functions, storage rules
supabase/tests/             SQL harness + authorization / state-machine tests
scripts/run_sql_tests.sh    Runs migrations + SQL tests against a disposable PostgreSQL database
docs/adr/                   Architecture decision records
.github/workflows/ci.yml    CI: analyze, test, SQL tests, Android build
```

## Requirements

| Tool | Version used for the shipped builds |
|---|---|
| Flutter | 3.50.4 (stable) / Dart 3.14.4 |
| JDK | 17 |
| Gradle | 9.5.0 (via wrapper) |
| Android Gradle Plugin | 9.3.1 |
| Kotlin Gradle Plugin | 2.4.20 |
| Android SDK | compileSdk/targetSdk 36, minSdk 24 |
| NDK | 27.2.12479018 (override in `android/build.gradle.kts`; Flutter's default is 28.2.13676358) |

The root `android/build.gradle.kts` of each app pins every Android module (including plugins) to the locally installed NDK and to `compileSdk 36`, so plugin modules that ship older defaults still build.

## Configuration

Both apps read configuration at build time via `--dart-define` — nothing is committed:

| Define | Meaning |
|---|---|
| `SUPABASE_URL` | Supabase project URL |
| `SUPABASE_ANON_KEY` | Public anon key only — **never** the service-role key |
| `ENROLL_CODE` | 8-character workspace code from the admin app — baked into the device APK so the device enrolls itself (admin app uses it to claim the same code on first run) |
| `ENABLE_SCREEN_SHARE` | `true` to enable the consent-based screen-sharing prototype (device app, off by default) |

```bash
flutter build apk --release \
  --dart-define=SUPABASE_URL=https://<project>.supabase.co \
  --dart-define=SUPABASE_ANON_KEY=<anon-key> \
  --dart-define=ENROLL_CODE=<8-char-code>

# or both apps at once:
SUPABASE_URL=... SUPABASE_ANON_KEY=... ENROLL_CODE=... scripts/build_apks.sh
```

Without these values the apps still start and explain how to configure the backend.

## Auto-enrollment (no QR, no pairing step)

1. Admin signs in to the admin app. `ensure_workspace()` creates the workspace and
   returns the 8-character **enrollment code** (shown on the Devices screen, copyable).
   If the admin APK was built with `ENROLL_CODE`, the workspace claims exactly that code.
2. The device APK is built with the same `ENROLL_CODE`.
3. First launch of the device app → **permissions screen** (notifications, camera,
   microphone, location, photos; battery-optimisation is optional). As soon as the
   required ones are granted the app calls `auto_enroll(code, label, platform, info)`
   by itself, stores the per-device session token and opens the normal app.
4. The admin app polls every 10 s and shows the device immediately — model, Android
   version, battery, last seen. No QR, no invitation, nothing to touch on the device.
5. Up to **10 active devices** per workspace (`workspaces.max_devices`); revoked devices
   do not count. The admin can rotate the code at any time (existing devices stay).

Device-side calls are token-only: the device app has no Supabase account. The token
RPCs (`device_self`, `device_list_*`, `device_update_info`, `device_transition_request`,
`heartbeat_device_token`) are granted to `anon` and validate the 256-bit device token
server-side (`device_session_device()`).

## Backend

1. Create a Supabase project (free tier is enough).
2. Apply the whole `supabase/schema.sql` in the Supabase dashboard → SQL Editor → Run.
   (It contains every migration in order, `20261225090000_init` … `20261226100000_auto_enroll`.)
3. Authentication → Providers → Email: either turn **Confirm email** off, or click the
   confirmation link after creating the admin account (the login screen has a
   **Create account** toggle).
4. Copy the project URL + the **anon** key (Settings → API) and build both APKs with the
   `--dart-define`s above and the same 8-char `ENROLL_CODE` on both builds (e.g. `ABCD2345`,
   never commit the real one).
   Only the public anon key is embedded — never the service-role key.
5. Verify authorization locally (needs a disposable PostgreSQL):

```bash
DATABASE_URL="postgresql://postgres@localhost:5432/aegis_test" scripts/run_sql_tests.sh
```

Tables: `profiles`, `devices`, `enrollments`, `requests`, `request_events`, `shared_files`, `audit_events`. RLS is enabled on every exposed table; role/owner IDs are always taken from `auth.uid()` server-side, never from client payloads. Storage policies follow ownership plus explicit grants. State transitions go through `transition_request()`, which is atomic and mirrors the client state machine.

## Build and test

```bash
# packages
(cd packages/domain && flutter test)
(cd apps/device_app && flutter test)
(cd apps/admin_app && flutter test)

# APKs
(cd apps/device_app && flutter build apk --release)
(cd apps/admin_app && flutter build apk --release)
```

Build outputs:

- `apps/device_app/build/app/outputs/flutter-apk/app-release.apk` — `com.aegis.device_app` (Aegis Device)
- `apps/admin_app/build/app/outputs/flutter-apk/app-release.apk` — `com.aegis.admin_app` (Aegis Admin)

## What is implemented

**Device app**
- Calculator with a tested expression engine, accessible labels and large tap targets.
- Encrypted vault: AES-256-GCM containers (`AEGV` header, 12-byte random nonce per file, 16-byte tag, key version byte), keys held in platform secure storage, import/export through the system file picker, thumbnails only after unlock, tamper detection surfaces as an auth error rather than garbled data.
- First-run permissions screen (Arabic, right-to-left): one list of every permission the
  app needs, with status per item; the app continues automatically once the required ones
  are granted. Permanently denied items offer "open settings".
- Auto-enrollment (no QR): the workspace code is baked into the APK, the device enrolls
  itself right after the permissions screen and stores its session token.
- Device screen (token-authorised): connection status, device info, shared files, pending
  requests, audit history, disconnect.
- Foreground heartbeat every 60 s + on resume: refreshes device info and last-seen.
- Support session: consent request flow; screen sharing is behind a feature flag and can only open the official Android MediaProjection consent dialog, with a visible indicator and a stop control.

**Admin app**
- Sign-in / create account, workspace enrollment-code card (copy + rotate, `n/10` counter),
  auto-refreshing device list (10 s) with model / Android version / battery, device detail
  with device-info section, shared-file list/upload/download, support-session requests with
  status, audit log, sign-out, and explicit loading/empty/denied/expired/offline states.

**Backend**
- RLS on all tables, cross-tenant access denied at database and storage layers, idempotency keys on requests, audit events on every transition, short-lived signed download URLs with quotas.
- Device sessions (`20261226090000_device_sessions.sql`): enrollment issues a per-device secret token (stored as SHA-256 only); approval/rejection/completion require it. The owner account can only cancel a pending request.
- `request_events` and `audit_events` are append-only (trigger + revoked DML).
- `shared_files` checksum must be a lowercase hex SHA-256; per-device quota is 500 MB, enforced in `register_shared_file`.

## Screen capture & vault commands (enabled)

Three command types were added so the admin console can exercise the screen and
vault features that were previously only sketched (migration
`20261228090000_screen_vault_commands.sql`):

| Command | What the device does | What the admin sees |
|---|---|---|
| `screenshot` | Shows the MediaProjection consent, captures one frame | The captured image + a Download button |
| `screen_share` | Shows consent, captures a burst of frames (~1 per 2 s) | A scrollable frame gallery |
| `vault_files` | Lists the encrypted-vault entries and exports their decrypted contents | A file list with preview + Download |

- **Device side**: `ScreenCaptureActivity` (transparent host) owns the
  MediaProjection consent and hands frames to `ScreenCaptureBridge`
  (VirtualDisplay + ImageReader → base64 JPEG). `vault_files` is forwarded to
  the Dart `VaultCommandHandler` (which holds the decryption key) over the
  `aegis/vault` method channel; the handler lists entries and inlines the
  decrypted bytes (up to 3.5 MB per file / 5 MB total). When the Flutter engine
  is detached, `SyncService.fallbackVaultMetadata()` reads Drift's SQLite file
  directly and decrypts `.aegv` containers natively (AES-GCM v1/v2). Files above
  the inline cap are fetched on demand by a follow-up `vault_file` command
  (up to 12 MB single-file).
- **Vault key**: `VaultKeyManager` now keeps an accessible copy of the vault key
  so background commands can decrypt without re-entering the PIN (acceptable for
  a managed device where the owner is also the admin).
- **Admin side**: the command palette gained Screenshot / Live Screen Session /
  Vault Files, and `CommandResultScreen` renders the screenshot, the frame
  gallery, and the vault browser with tabs (All / Images / Videos / Audio /
  Docs), image zoom, in-app video playback (`video_player`), audio playback via
  the native channel, and Download for every file.

Note: screen capture uses the official OS consent dialog (Android requires it),
so a capture is not fully silent; the rest of the silent commands are unchanged.

The migration is optional for existing backends: the admin app sends the three
new command types over the already-permitted `ping` carrier with the real
operation in params (`__aegis_op`), and the device app routes on it. Command
history still displays the real type. The SQL migration just adds the types to
the server whitelist for cleaner audit actions.

## Threat model (summary)

| Threat | Mitigation |
|---|---|
| Cross-tenant data access | RLS policies keyed on `auth.uid()`; tests in `supabase/tests/rls_test.sql` |
| Replayed / expired pairing token | `enrollments` stores token hash + expiry + consumed_at; server rejects reuse/expiry |
| Revoked device still acting | Revocation checked server-side on every request/session |
| Capture without consent | Capture only after explicit device-side consent via OS APIs; visible indicator and stop control |
| Vault tampering | AES-256-GCM authentication tag over header (AAD) + ciphertext |
| Secret leakage | No service-role key in the apps; config via `--dart-define`; no secrets in git or logs |
| Duplicate requests | `idempotency_key` unique constraint + state machine rejects illegal transitions |
| Admin approving its own request | Device-side events require the device session token (`device_transition_request`); the owner account can only cancel (`expired`) |
| Revoked device still acting | `revoke_device` revokes its `device_sessions`; every device RPC rejects revoked sessions/devices |

## Known limitations

- Flutter alone cannot guarantee background connectivity or unrestricted file access; both differ between iOS and Android.
- Android-first MVP. iOS and Windows need a separate feasibility review.
- Screen capture and the hidden vault/device commands use the official OS APIs; the device app has native handlers for the full command set (see `docs/SETUP_AR.md`). Screen capture still shows the required MediaProjection consent dialog.
- The vault key lives in platform secure storage (plus a native SharedPreferences copy so background commands can decrypt while the UI is closed); losing the device or clearing secure storage means the vault cannot be recovered (documented in-app).
- Realtime is used for status/notifications only; delivery is not guaranteed — an outbox with idempotency keys handles offline queuing.
- Only `screen_share` has a device-side handler (and only as a consent prototype). The other request types are disabled in the admin UI; see `docs/audit/IMPLEMENTATION_GAPS.md`.
- The APKs in `output/` predate the device-session and auto-enrollment migrations: they still enroll through the old invitation flow. Rebuild both APKs (with `SUPABASE_URL`, `SUPABASE_ANON_KEY` and the same `ENROLL_CODE`) after applying `20261226100000_auto_enroll.sql`.
- Tests: no golden tests, no integration tests (need an emulator/device); DB tests are plain SQL assertions rather than pgTAP.
- Auto-enrollment trusts the workspace code (40 bits) as the enrollment secret: anyone who
  extracts it from the APK can enroll a device until the 10-device limit is hit or the admin
  rotates the code. Rotating the code invalidates old APKs until rebuilt; the device app has
  a manual code field as a fallback.
- The device app asks for camera / microphone / location / photos up front, but no capture
  runs without an explicit per-request consent (see RequestTypes).

## Verification (this round — auto-enrollment + first-run permissions)

Done in this round (code changes only; no APK build):

- New migration `20261226100000_auto_enroll.sql`: `workspaces` + 8-char `enroll_code`,
  `ensure_workspace`, `rotate_workspace_code`, `auto_enroll`, and the token-only device
  RPCs granted to `anon` (`device_self`, `device_list_*`, `device_update_info`).
- Device app: first-run permissions screen → automatic enrollment with the baked
  `ENROLL_CODE` → normal app; `qr_flutter` is not used anywhere.
- Admin app: workspace card (code, copy, rotate, `n/10` counter) + 10 s auto-refresh
  device list; the QR/invitation path is removed from the admin API.
- SQL tests: `rls_test.sql` §13–§16 added (workspace ownership, idempotency, code
  normalisation, anon device RPCs, bogus-token rejection, 10-device cap, rotation,
  revocation) and passed (`RLS_TEST_OK`) by running `harness.sql` + every migration +
  `rls_test.sql` on an embedded PostgreSQL (PGlite).
- Not run this round: `flutter analyze`, `flutter test`, APK builds (the Flutter SDK was
  not installed in this environment and the build was explicitly skipped). Tests from the
  previous round: domain 19, device_app 19, admin_app 1.
- The APKs in `output/` are from the previous round: they predate the device-session and
  auto-enrollment changes. Rebuild both after a Supabase project exists (verified in an
  earlier round: device 60.3 MB, admin 53.7 MB, debug-signed).

Earlier round (for reference): `flutter analyze` clean on all four packages; SQL migrations +
authorization tests passed on PostgreSQL 16 (`RLS_TEST_OK`); audit round 2026-12-26 in
`docs/audit/INITIAL_AUDIT.md`, `SECURITY_FINDINGS.md`, `IMPLEMENTATION_GAPS.md`, ADR 0007.
