# Aegis Device Manager — Comprehensive AI Architecture & Codebase Guide

> **Purpose:** This document is a complete, code-verified technical reference designed for AI agents and engineers working on `aegis_device_manager`. It covers the repository structure, evolution history, both Flutter applications (frontend + native Android/Kotlin layers), shared packages, Supabase PostgreSQL/Storage backend, data models, MethodChannel contracts, end-to-end data flows, known bugs/tech debt from a full code review, and modification guardrails.

---

## 1. Executive Summary & Evolution History

**Aegis Device Manager** is a Flutter + Supabase monorepo consisting of **two Android-first Flutter applications** sharing **two Dart/Flutter packages** and **one Supabase backend**:

1. **`apps/device_app` (`com.aegis.device_app`, label: `الحاسبة`)**: An Arabic/RTL managed-device app disguised as a standard calculator. After a one-time setup wizard, it presents a fully functional calculator (`CalculatorScreen`). Entering a secret expression (or any calculation whose result matches the stored SHA-256 hash) opens an AES-256-GCM encrypted local vault (`/vault`) and a hidden device status screen (`/status`). In the background, a sticky Android foreground service (`SyncService`) polls Supabase every 8 seconds and executes remote commands (`CommandRunner`, `ScreenCaptureActivity`, and Dart-bridged `VaultCommandHandler`).
2. **`apps/admin_app` (`com.aegis.admin_app`, label: `Aegis Admin`)**: An English/LTR Red-Cyberpunk-themed operator console for signing in with a Supabase account, managing the workspace auto-enrollment code, monitoring enrolled devices (telemetry, status, audit trail, shared files), dispatching 17 remote command types, inspecting command payloads (contacts, SMS, call logs, photos, audio playback, screenshots, screen-share bursts, decrypted vault files), and managing consent-gated support requests.
3. **`packages/domain` (`aegis_domain`)**: Pure Dart models, validators, pairing helpers, and the `RequestStateMachine` mirrored in SQL.
4. **`packages/design_system` (`aegis_design_system`)**: Shared Material 3 design tokens, themes, and placeholder/card/chip widgets.
5. **`supabase/`**: PostgreSQL schema, 8 sequential migrations, Row Level Security (RLS), private Storage bucket policies, `SECURITY DEFINER` RPC functions, and a plain-SQL test suite.

### Important Warning About Legacy Documentation
The repository evolved through **three distinct phases**, and older docs (`README.md`, `docs/adr/0005`, `docs/adr/0006`, `docs/audit/*`) were not all updated after Rounds 2 and 3:
- **Phase 1 (Initial MVP, 2026-12-25):** Consent-only architecture, QR/invitation pairing (`enrollments`), `HomeShell` with visible bottom tabs (`الحاسبة`, `الخزنة`, `الجهاز`, `الربط`), no `MANAGE_EXTERNAL_STORAGE`, no silent command queue.
- **Phase 2 (Round 2, 2026-12-26–27):** Added `device_sessions`, `workspaces` + `auto_enroll` (removed QR from runtime flows), calculator disguise (`SetupScreen` -> `CalculatorScreen` -> hidden `/vault` & `/status`), native Android `SyncService` + `CommandRunner` + `AegisNotificationListener` + `BootReceiver`, and the `commands` table (`20261227090000_remote_commands.sql`).
- **Phase 3 (2026-12-28):** Added `screenshot`, `screen_share` (`ScreenCaptureActivity` + `ScreenCaptureBridge`), `vault_files` (`VaultCommandHandler` + `VaultKeyManager` accessible key + SQLite metadata fallback), streaming v2 `.aegv` chunked crypto, SAF backup/restore, `VaultMediaBridge` gallery move/delete, `VideoPreviewActivity`, and Red Cyberpunk `admin_app` theme.

**Rule for AI:** Always treat the code in `apps/`, `packages/`, and `supabase/migrations/` as the source of truth over `README.md` or `docs/adr/*`.

---

## 2. Repository Structure & Complete File Inventory

```text
aegis_device_manager/
├── .github/workflows/
│   ├── ci.yml                            # GitHub Actions CI: analyze, unit/widget tests, Postgres 16 SQL tests, Android & iOS builds
│   └── release.yml                       # Builds & publishes Aegis-Admin.apk + Aegis-Admin-unsigned.ipa on v* tags
├── .gitignore                            # Root gitignore (.dart_tool, build, dist, local.properties, etc.)
├── .claude/settings.local.json           # Local Claude CLI permissions
├── README.md                             # Project overview (partially outdated vs Round 2/3)
├── AI_PROJECT_GUIDE.md                   # This file
├── dist/                                 # Prebuilt release APKs (Aegis-Admin.apk, Aegis-Device.apk from 2026-12-27)
├── scripts/
│   ├── build_apks.sh                     # Builds both release APKs with --dart-define and copies to dist/
│   └── run_sql_tests.sh                  # Runs harness.sql + migrations/*.sql + rls_test.sql on disposable Postgres
├── visual-prototype/
│   └── index.html                        # Standalone HTML visual concept ("Prism Studio"), unused at runtime
├── docs/
│   ├── SETUP_AR.md                       # Arabic setup & rebuild guide (contains live Supabase URL/anon key/enroll code)
│   ├── COMPLETION_REPORT.md              # Round 1 & Round 2 completion summaries
│   ├── adr/                              # ADRs 0001..0008
│   └── audit/                            # INITIAL_AUDIT.md, SECURITY_FINDINGS.md, IMPLEMENTATION_GAPS.md
├── packages/
│   ├── domain/
│   │   ├── pubspec.yaml                  # Pure Dart (no Flutter); dev: test, lints
│   │   ├── lib/aegis_domain.dart         # Barrel export
│   │   ├── lib/src/
│   │   │   ├── models/device.dart        # Device, DevicePlatform, DeviceStatus
│   │   │   ├── models/enrollment.dart    # EnrollmentRecord (legacy pairing)
│   │   │   ├── models/request.dart       # SupportRequest, RequestType, RequestState
│   │   │   ├── models/shared_file.dart     # SharedFile, AuditEvent, EnrollmentInvitation
│   │   │   ├── models/audit_event.dart     # AuditActions, AuditOutcomes constants
│   │   │   ├── pairing.dart              # Legacy 32-hex pairing code normalizer/formatter
│   │   │   ├── request_state_machine.dart# Client mirror of SQL request state machine
│   │   │   └── validators.dart           # Form validators, formatBytes(), formatRelativeTime()
│   │   └── test/                         # pairing_test.dart, request_state_machine_test.dart (19 tests)
│   └── design_system/
│       ├── pubspec.yaml
│       └── lib/
│           ├── aegis_design_system.dart  # Barrel export
│           └── src/
│               ├── tokens.dart           # AegisTokens (seed #3B5BDB, accent #12B886, spacing/radii)
│               ├── theme.dart            # AegisTheme.light() / .dark()
│               └── widgets.dart          # StatusChip, StatusTone, SectionCard, StatePlaceholder, LoadingBlock, BannerNote
├── supabase/
│   ├── schema.sql                        # Concatenated one-paste SQL of all migrations in order
│   ├── migrations/
│   │   ├── 20261225090000_init.sql       # Core tables: profiles, devices, enrollments, requests, request_events, shared_files, audit_events
│   │   ├── 20261225090100_functions.sql  # Initial RPCs + auth.users trigger
│   │   ├── 20261225090200_rls.sql        # RLS select/delete policies keyed on auth.uid()
│   │   ├── 20261225090300_storage.sql    # Private 'shared-files' bucket (100MB limit) & storage.objects RLS
│   │   ├── 20261226090000_device_sessions.sql # device_sessions, accept_enrollment_v2, device_transition_request, heartbeat_device_token, append-only triggers, 500MB quota & sha256 check
│   │   ├── 20261226100000_auto_enroll.sql     # workspaces, devices.device_info, ensure_workspace, rotate_workspace_code, auto_enroll, anon token RPCs
│   │   ├── 20261227090000_remote_commands.sql # commands table + create_command, cancel_command, device_poll_commands, device_push_command_result, device_push_event
│   │   ├── 20261228090000_screen_vault_commands.sql # Expands create_command whitelist with screenshot, screen_share, vault_files
│   │   └── 20261231090000_app_updates.sql           # app_releases table, get_latest_app_release() RPC, public app-updates bucket
│   └── tests/
│       ├── harness.sql                   # Local auth/storage/role stand-in for plain Postgres testing
│       └── rls_test.sql                  # 16-section security, RLS, state machine & auto-enroll test suite
├── apps/
│   ├── device_app/
│   │   ├── pubspec.yaml                  # v0.2.0+2; riverpod, go_router, supabase_flutter, drift, cryptography, flutter_secure_storage, etc.
│   │   ├── lib/
│   │   │   ├── main.dart                 # Initializes Supabase, opens Drift DB, registers VaultCommandHandler
│   │   │   ├── app.dart                  # DeviceApp, GoRouter (/, /vault, /status, /support), _DeviceGate
│   │   │   ├── providers.dart            # Riverpod providers (supabase, deviceApi, localDb, keyStore, keyManager, vaultRepo, deviceToken, vaultKey)
│   │   │   ├── local_db.dart             # Drift schema (VaultFiles, OutboxEntries, AuditCache) -> aegis_local.sqlite
│   │   │   ├── local_db.g.dart           # Generated Drift code
│   │   │   ├── core/
│   │   │   │   ├── config.dart           # AppConfig (--dart-define SUPABASE_URL, SUPABASE_ANON_KEY, ENROLL_CODE, ENABLE_SCREEN_SHARE)
│   │   │   │   ├── device_info.dart      # DeviceInfoCollector (device_info_plus + battery_plus)
│   │   │   │   ├── device_theme.dart     # DevicePalette, DeviceTheme (light/dark), DeviceLoadingView, DeviceEmptyView
│   │   │   │   ├── engine_channel.dart   # MethodChannel('aegis/engine') Dart wrapper
│   │   │   │   ├── permissions.dart      # Legacy AegisPermissions list (used by unused PermissionsOnboardingScreen)
│   │   │   │   ├── secret_code.dart      # SecretCode normalizer & SHA-256 matcher
│   │   │   │   ├── secure_store.dart     # SecureKeyValueStore wrapping FlutterSecureStorage(encryptedSharedPreferences: true)
│   │   │   │   └── vault_media_channel.dart # MethodChannel('aegis/vault_media') Dart wrapper + DTOs
│   │   │   ├── data/
│   │   │   │   ├── device_api.dart       # DeviceApi (anon RPC wrapper using device_token)
│   │   │   │   ├── vault_command_handler.dart # Handles 'aegis/vault' vaultCommand from SyncService
│   │   │   │   ├── vault_crypto.dart     # AEGV v1 (single-shot) & v2 (streaming 1MiB chunks) AES-256-GCM + Isolate workers
│   │   │   │   ├── vault_key_manager.dart# PBKDF2-HMAC-SHA256 key wrapping, accessible key copy, backup key bundle export/import
│   │   │   │   └── vault_repository.dart # Vault CRUD, streaming import/export, .aegvt encrypted thumbnails, manifest backup/restore
│   │   │   └── features/
│   │   │       ├── setup/setup_screen.dart              # Active 3-step onboarding: secret code -> permissions -> auto_enroll + warmUpScreenCapture
│   │   │       ├── calculator/calculator_engine.dart    # Pure Dart left-to-right arithmetic engine
│   │   │       ├── calculator/calculator_screen.dart    # Calculator UI + secret code detection -> /vault
│   │   │       ├── vault/vault_screen.dart              # Full vault UI (PIN setup/unlock, grid/large/list, multi-select, batch restore, SAF backup)
│   │   │       ├── vault/vault_media_viewer.dart        # Fullscreen gallery viewer (zoomable images, native video playback, text preview)
│   │   │       ├── vault/vault_thumbnail.dart           # VaultThumbnailCache (LRU 120) + VaultThumbnailView
│   │   │       ├── device/device_screen.dart            # /status screen: heartbeat, telemetry chips, support requests, shared files, audit
│   │   │       ├── support/screen_share_channel.dart    # Legacy MethodChannel('com.aegis.device/screen_share')
│   │   │       ├── support/support_session_screen.dart  # /support consent-based screen-share prototype
│   │   │       ├── shell/home_shell.dart                # LEGACY (unused in current router)
│   │   │       ├── onboarding/permissions_onboarding_screen.dart # LEGACY (unused in current router)
│   │   │       └── enroll/enroll_screen.dart            # LEGACY (unused in current router)
│   │   ├── android/
│   │   │   ├── build.gradle.kts          # Pins subprojects to compileSdk 36 & NDK 27.2.12479018
│   │   │   └── app/
│   │   │       ├── build.gradle.kts      # applicationId com.aegis.device_app, Java 17, NDK 27.2.12479018
│   │   │       └── src/main/
│   │   │           ├── AndroidManifest.xml # Label "الحاسبة", permissions, activities, SyncService, BootReceiver, AegisNotificationListener
│   │   │           └── kotlin/com/aegis/device_app/
│   │   │               ├── MainActivity.kt             # Hosts FlutterEngine, aegis/engine, aegis/vault_media, screen_share channels
│   │   │               ├── AegisEngineHolder.kt        # Static @Volatile FlutterEngine ref for SyncService -> Dart calls
│   │   │               ├── EngineStore.kt              # SharedPreferences("aegis_engine") for token, url, key, callRec, notifications, MediaProjection consent
│   │   │               ├── EngineNet.kt                # Minimal HttpURLConnection POST client for /rest/v1/rpc/<fn>
│   │   │               ├── SyncService.kt              # Sticky foreground service: 8s poll loop, command routing, watchdogs, call recorder
│   │   │               ├── CommandRunner.kt            # Silent executor for 14 native commands
│   │   │               ├── ScreenCaptureActivity.kt    # Transparent activity for MediaProjection consent & handoff to SyncService
│   │   │               ├── ScreenCaptureBridge.kt      # VirtualDisplay + ImageReader -> JPEG base64 single/burst capture
│   │   │               ├── VaultMediaBridge.kt         # Scoped storage picker, silent/prompted delete, SAF tree sync/restore, thumbnails, MediaStore export
│   │   │               ├── VideoPreviewActivity.kt     # Fullscreen native VideoView player that deletes temp decrypted file on close
│   │   │               ├── BootReceiver.kt             # Starts SyncService on BOOT_COMPLETED if token exists
│   │   │               └── AegisNotificationListener.kt# NotificationListenerService storing rolling 200 notifications in EngineStore
│   │   └── test/                         # calculator_engine_test.dart, calculator_widget_test.dart, vault_crypto_test.dart, vault_screen_widget_test.dart (18 tests)
│   └── admin_app/
│       ├── pubspec.yaml                  # v0.2.0+2; riverpod, go_router, supabase_flutter, file_picker, share_plus, uuid, crypto
│       ├── lib/
│       │   ├── main.dart                 # Initializes Supabase
│       │   ├── app.dart                  # AdminApp (LTR, dark Red Cyberpunk theme, AmbientBackground), GoRouter (/, /device/:id)
│       │   ├── providers.dart            # supabaseClientProvider, adminApiProvider, authControllerProvider, devices/workspace/files/audit providers
│       │   ├── core/
│       │   │   ├── app_updater.dart      # Dual-source OTA updater (Supabase get_latest_app_release + GitHub Releases)
│       │   │   └── config.dart           # AdminConfig (--dart-define SUPABASE_URL, SUPABASE_ANON_KEY, ENROLL_CODE, GITHUB_REPO)
│       │   ├── data/
│       │   │   ├── admin_api.dart        # AdminApi (authenticated RPCs, Storage upload/download/delete, __aegis_op carrier packing)
│       │   │   └── remote_command.dart   # RemoteCommand model, kCommands (17 specs), commandLabel()
│       │   ├── theme/
│       │   │   ├── admin_palette.dart    # AdminPalette (#08090D, #FF1744, #00E5FF) & AdminMono
│       │   │   ├── admin_theme.dart      # AegisAdminTheme.build()
│       │   │   ├── ambient_background.dart # AmbientBackground radial glows + GridOverlay
│       │   │   └── glass.dart            # GlassPanel + FadeSlideIn
│       │   ├── widgets/
│       │   │   ├── admin_widgets.dart    # AdminStatusChip, AdminTone, AdminSectionCard, AdminMetricTile, AdminStatePlaceholder, AdminLoadingBlock, AdminBannerNote
│       │   │   ├── decorative_terminal.dart # DecorativeTerminal (cosmetic only) + ScanlineOverlay
│       │   │   └── update_dialog.dart    # In-app OTA update popup with live download progress bar & APK/iOS install flow
│       │   └── features/
│       │       ├── auth/login_screen.dart          # Sign-in / Sign-up (maps bare username -> <username>@aegis.app)
│       │       ├── shell/home_shell.dart           # Responsive sidebar (>=840px) or drawer + bottom nav (Devices, Shared Files, Activity)
│       │       ├── devices/devices_screen.dart     # Fleet KPIs, WorkspaceCard (code/copy/rotate), 10s auto-refresh device list
│       │       ├── devices/device_detail_screen.dart # 5s auto-refresh telemetry, 17 command chips, command history, requests, files, audit, revoke
│       │       ├── commands/command_result_screen.dart # 2.5s auto-refresh while pending; specialized viewers per command type + aegis/player audio + share_plus
│       │       ├── files/files_screen.dart         # Shared files list, upload to selected device, download via FilePicker.saveFile, delete
│       │       └── activity/activity_screen.dart   # Global audit_events stream
│       ├── ios/                          # iOS platform runner (Info.plist, AppDelegate.swift with aegis/player & aegis/updater)
│       ├── android/
│       │   ├── build.gradle.kts          # Pins subprojects to compileSdk 36 & NDK 28.2.13676358
│       │   └── app/
│       │       ├── build.gradle.kts      # applicationId com.aegis.admin_app, Java 17, NDK 28.2.13676358
│       │       └── src/main/
│       │           ├── AndroidManifest.xml # Label "Aegis Admin", INTERNET, ACCESS_NETWORK_STATE, REQUEST_INSTALL_PACKAGES + FileProvider
│       │           ├── res/xml/file_paths.xml # FileProvider cache/updates path for APK OTA install
│       │           └── kotlin/com/aegis/admin_app/MainActivity.kt # MethodChannels: aegis/player (MediaPlayer) + aegis/updater (APK install)
│       └── test/                         # login_screen_test.dart, app_updater_test.dart
```

---

## 3. Build, Toolchain & Environment Configuration

| Component | Version / Setting |
|---|---|
| Flutter / Dart | Flutter `3.50.4` (stable) / Dart `3.14.4`, SDK constraint `>=3.4.0 <4.0.0` |
| Java / Gradle / AGP / Kotlin | JDK 17 / Gradle 9.5.0 / AGP 9.3.1 / Kotlin 2.4.20 |
| Android SDK | `compileSdk` 36, `targetSdk` 36, `minSdk` 24 |
| Android NDK | `device_app`: `27.2.12479018` · `admin_app`: `28.2.13676358` |

### Compile-Time `--dart-define` Flags
Neither app reads runtime config files; all backend configuration is injected via `--dart-define`:

| Flag | App(s) | Purpose |
|---|---|---|
| `SUPABASE_URL` | Both | Supabase project URL (`https://<ref>.supabase.co`) |
| `SUPABASE_ANON_KEY` | Both | Supabase public anon/publishable key (**never** embed `service_role`) |
| `ENROLL_CODE` | Both | 8-char uppercase alphanumeric workspace code (e.g. `AEG7K2M9`). `admin_app` tries to claim it on first `ensure_workspace`; `device_app` uses it for `auto_enroll`. |
| `ENABLE_SCREEN_SHARE` | `device_app` | Boolean (default `false`) gating the legacy `/support` `SupportSessionScreen` prototype. Does **not** gate the `screenshot`/`screen_share` remote commands. |

### Commands
- **Analyze & test (Flutter):**
  - `packages/domain`: `flutter analyze && flutter test`
  - `packages/design_system`: `flutter analyze`
  - `apps/device_app`: `flutter analyze && flutter test`
  - `apps/admin_app`: `flutter analyze && flutter test`
- **Build both release APKs:** `SUPABASE_URL=... SUPABASE_ANON_KEY=... ENROLL_CODE=... scripts/build_apks.sh` (outputs to `dist/Aegis-Admin.apk` and `dist/Aegis-Device.apk`).
- **Run SQL RLS/auth tests:** `DATABASE_URL="postgresql://postgres@localhost:5432/aegis_test" scripts/run_sql_tests.sh`.

---

## 4. Backend Architecture (Supabase PostgreSQL & Storage)

All schema changes are tracked in `supabase/migrations/*.sql` and concatenated in `supabase/schema.sql`.

### 4.1 Database Tables & RLS Policies

Every exposed table has **Row Level Security (RLS) enabled**. Clients never write directly to tables (except `shared_files` delete by owner); all state transitions go through `SECURITY DEFINER` RPCs with `set search_path = ''`.

| Table | Key Columns | Constraints / Notes | RLS Access |
|---|---|---|---|
| `profiles` | `id` (PK -> `auth.users`), `role` (`'owner' \| 'admin'`), `created_at` | Auto-created by `on_auth_user_created` trigger (`handle_new_user`) | `SELECT` own (`id = auth.uid()`) |
| `workspaces` | `id`, `owner_id` (unique -> `auth.users`), `enroll_code` (unique, `^[A-Z0-9]{8}$`), `max_devices` (default 10, `1..50`) | Added in `20261226100000_auto_enroll.sql`. No client table grants. | RLS enabled, **no policies**, `REVOKE ALL` |
| `devices` | `id`, `owner_id`, `public_label` (`1..64` chars), `platform` (`android\|ios\|windows\|linux\|macos`), `enrolled_at`, `revoked_at`, `last_seen_at`, `device_info` (`jsonb`) | `device_info` added in `auto_enroll.sql` | `SELECT` own (`owner_id = auth.uid()`) |
| `device_sessions` | `id`, `device_id` (FK -> `devices`), `token_hash` (unique SHA-256 hex), `created_at`, `revoked_at`, `last_seen_at` | Stores only SHA-256 of 256-bit (64-hex) device token | RLS enabled, **no policies**, `REVOKE ALL` |
| `enrollments` | `id`, `device_id`, `token_hash` (unique), `expires_at`, `consumed_at` | Legacy pairing invitations (unused by current apps) | `SELECT` via `devices.owner_id = auth.uid()` |
| `requests` | `id`, `device_id`, `actor_id`, `type` (`screen_share\|camera_snapshot\|audio_clip\|file_pull\|location_ping`), `state` (`created\|delivered\|accepted\|rejected\|expired\|completed\|failed`), `expires_at > created_at`, `idempotency_key` | Unique `(device_id, idempotency_key)`. Consent-gated request queue. | `SELECT` via `devices.owner_id = auth.uid()` |
| `request_events` | `id`, `request_id`, `actor_id`, `event_type`, `created_at` | **Append-only**: `forbid_mutation()` trigger + `REVOKE UPDATE, DELETE` | `SELECT` via parent `requests -> devices.owner_id` |
| `shared_files` | `id`, `device_id`, `owner_id`, `storage_path` (unique, must start with `<device_id>/`), `size_bytes >= 0`, `checksum`, `display_name` | `register_shared_file` enforces `^[0-9a-f]{64}$` SHA-256 & **500 MB** (`524288000` bytes) per-device quota | `SELECT` & `DELETE` where `owner_id = auth.uid()` |
| `audit_events` | `id`, `device_id` (on delete set null), `actor_id`, `action`, `outcome` (`success\|denied\|error`), `created_at` | **Append-only**: `forbid_mutation()` trigger + `REVOKE UPDATE, DELETE` | `SELECT` via `devices.owner_id = auth.uid()` |
| `commands` | `id`, `device_id`, `owner_id`, `type` (1..48 chars), `params` (`jsonb`), `status` (`pending\|running\|done\|failed\|cancelled`), `result` (`jsonb`), `error`, `created_at`, `picked_at`, `finished_at` | Remote command queue (`20261227090000_remote_commands.sql`) | `SELECT` where `owner_id = auth.uid()` |

### 4.2 Private Storage Bucket (`shared-files`)
- Created in `20261225090300_storage.sql`: `public = false`, `file_size_limit = 104857600` (100 MB per object).
- Policies on `storage.objects`:
  - `SELECT` / `DELETE`: allowed to `authenticated` only if a matching row exists in `public.shared_files` with `owner_id = auth.uid()`.
  - `INSERT`: allowed to `authenticated` only if `name` starts with `<device_id>/` for a non-revoked device owned by `auth.uid()`.
  - `UPDATE`: disallowed (objects are immutable).

### 4.3 RPC Surface & Trust Boundaries

#### Trust Model
- The **admin app** signs into Supabase Auth (`authenticated` role, `auth.uid()`).
- The **device app** has **no Supabase Auth user**. It operates under the `anon` role and authenticates every request with a **256-bit (64-hex) per-device session token** issued once by `auto_enroll()` and resolved server-side via `device_session_device(p_token)` (which checks `s.revoked_at IS NULL` AND `d.revoked_at IS NULL`).

#### Admin (`authenticated`) RPCs
- `ensure_workspace(p_code text default null) -> (enroll_code, max_devices, device_count)`: Idempotently creates or returns the caller's workspace. Normalizes and claims `p_code` if provided on first creation; otherwise generates an 8-char code from a 32-char unambiguous alphabet (`ABCDEFGHJKLMNPQRSTUVWXYZ23456789`, 40 bits).
- `rotate_workspace_code() -> text`: Replaces `enroll_code` (existing enrolled devices and their `device_sessions` remain valid).
- `revoke_device(p_device_id uuid)`: Sets `devices.revoked_at = now()`, sets `device_sessions.revoked_at = now()` on all sessions, and expires `created`/`delivered` requests.
- `create_request(p_device_id, p_type, p_ttl_seconds=300, p_idempotency_key=null) -> uuid`: Clamps TTL to `30..900`s, deduplicates via `idempotency_key`, inserts `created` request + events.
- `transition_request(p_request_id, p_event) -> text`: **Owner cancellation only** — rejects anything other than `p_event = 'expired'` with `42501` (`SEC-01` fix, preventing admin self-approval).
- `register_shared_file(p_device_id, p_storage_path, p_size, p_checksum, p_display_name=null) -> uuid`: Validates `<device_id>/%` prefix, lowercase 64-hex SHA-256 checksum, and 500 MB per-device quota (`54000` on exceed).
- `create_command(p_device_id, p_type, p_params='{}') -> uuid`: Queues a `pending` command and logs `command.<type>` to `audit_events`. Whitelist in `20261228090000_screen_vault_commands.sql`: `ping`, `device_info`, `location`, `contacts`, `sms`, `call_log`, `photos`, `files`, `apps`, `notifications`, `clipboard`, `record_mic`, `call_recording`, `stop_call_recording`, `screenshot`, `screen_share`, `vault_files`.
- `cancel_command(p_command_id)`: Sets `status = 'cancelled'` if `pending` or `running`.
- Legacy pairing RPCs still in DB (unused by apps): `create_enrollment_invitation`, `accept_enrollment_v2`, `reject_enrollment` (`accept_enrollment` v1 is revoked).

#### Device (`anon` + `authenticated`) Token-Bound RPCs
- `auto_enroll(p_code, p_label='Android device', p_platform='android', p_info=null) -> (device_id, device_token)`: Validates workspace code, enforces `max_devices` (active non-revoked devices < 10), creates device row + 256-bit `device_sessions` row, logs `device.auto_enrolled`.
- `device_self(p_device_token) -> setof devices`
- `device_list_requests(p_device_token) -> setof requests` (latest 50)
- `device_list_shared_files(p_device_token) -> setof shared_files` (latest 100)
- `device_list_audit(p_device_token) -> setof audit_events` (latest 100)
- `heartbeat_device_token(p_device_id, p_device_token) -> timestamptz`
- `device_update_info(p_device_token, p_info, p_label=null)`
- `device_transition_request(p_request_id, p_device_token, p_event) -> text`: Enforces `created->delivered`, `delivered->accepted|rejected`, `accepted->completed|failed` and server-clock expiry check (`expires_at > now()`).
- `device_poll_commands(p_device_token) -> setof commands`: Updates `last_seen_at`, atomically transitions up to 10 `pending` commands to `running` (`picked_at = now()`), and returns them ordered by `created_at`.
- `device_push_command_result(p_device_token, p_command_id, p_status, p_result=null, p_error=null)`: Updates command to `done` or `failed` (no-op if already terminal `done|failed|cancelled`), truncating error to 500 chars.
- `device_push_event(p_device_token, p_type, p_result=null, p_params='{}') -> uuid`: Allows device-initiated rows in `commands` for `call_recording` (`done`) and `call_recording_failed` (`failed`).

#### Maintenance (`service_role` only)
- `expire_stale_requests() -> integer`: Batch-expires stale `created`/`delivered` requests.

---

## 5. Shared Packages (`packages/`)

### 5.1 `packages/domain` (`aegis_domain`)
- **`Device`**: Maps `devices` row including `deviceInfo` (`Map<String, dynamic>`). `statusAt(now, staleAfter: 2 minutes)` computes `revoked` -> `pending` -> `online` -> `stale`.
- **`SupportRequest` / `RequestType` / `RequestState`**: `RequestType` has 5 enum values (`screenShare`, `cameraSnapshot`, `audioClip`, `filePull`, `locationPing`). Only `RequestType.screenShare` has `isAvailable == true`.
- **`RequestStateMachine.apply()`**: Pure Dart mirror of SQL `device_transition_request` + `transition_request`.
- **`SharedFile` & `AuditEvent` & `AuditActions`**: Typed models and action/outcome string constants.
- **`Pairing` & `EnrollmentRecord` & `EnrollmentInvitation`**: Legacy 32-char hex pairing utilities.
- **`Validators` / `formatBytes` / `formatRelativeTime`**: Shared form validators (`email`, `password` >= 8 chars, `deviceLabel` <= 64, `supportNote` <= 280) and formatting utilities.

### 5.2 `packages/design_system` (`aegis_design_system`)
- Exports `AegisTokens`, `AegisTheme` (`light()` / `dark()`), `StatusChip`, `StatusTone`, `SectionCard`, `StatePlaceholder`, `LoadingBlock`, `BannerNote`.
- **Note:** `admin_app` defines its own dark Red Cyberpunk theme (`AdminPalette` / `AegisAdminTheme` / `AdminWidgets`) and does not visually use `AegisTheme` or `design_system` widgets at runtime (only in one widget test). `device_app` uses `DeviceTheme` (`core/device_theme.dart`) plus `StatusChip`, `SectionCard`, `StatePlaceholder`, `BannerNote`, `LoadingBlock` from `design_system`.

---

## 6. Device App (`apps/device_app`) — Deep Dive

### 6.1 Startup, Routing & Disguise Flow
1. `main.dart` initializes `LocalDatabase.open()` (Drift SQLite), initializes `Supabase` if `AppConfig.isConfigured`, and best-effort calls `_registerVaultCommandHandler(sharedDb)` so the `aegis/vault` `MethodChannel` is registered immediately on launch.
2. `DeviceApp` (`app.dart`) uses `MaterialApp.router` with title `'الحاسبة'`, `DeviceTheme.light()`/`dark()` following `ThemeMode.system`, and `GoRouter`:
   - `/` -> `_DeviceGate`: Reads `aegis.setup.done` and `aegis.device.token` from `FlutterSecureStorage`.
     - If `!AppConfig.isConfigured`: shows Arabic error screen.
     - If not set up (`done != '1'` or `token == null`): renders **`SetupScreen`**.
     - If set up: saves session to native `EngineStore` (`EngineChannel.saveSession`), starts `SyncService` (`EngineChannel.startService`), and renders **`CalculatorScreen`**.
   - `/vault` -> `_VaultRoute` (RTL Scaffold wrapping `VaultScreen`, AppBar has lock-back to `/` and settings icon pushing `/status`).
   - `/status` -> `_StatusRoute` (RTL Scaffold wrapping `DeviceScreen`).
   - `/support` -> `_SupportRoute` (RTL Scaffold wrapping `SupportSessionScreen`).

### 6.2 Onboarding (`SetupScreen`, 3 Steps)
- **Step 0 (Secret Code):** User enters & confirms a secret code/expression (>= 2 chars, e.g., `2580` or `5+7`). Stored as normalized SHA-256 in `aegis.secret.hash` via `SecretCode.hash()` (normalizes `× -> *`, `÷ -> /`, `− -> -`, strips spaces).
- **Step 1 (Permissions):** Displays permission chips (`الإشعارات`, `الموقع`, `الكاميرا`, `الميكروفون`, `جهات الاتصال`, `الرسائل`, `المكالمات`, `الصور والملفات`, `إدارة جميع الملفات`, `الظهور فوق التطبيقات`) plus 3 dedicated system-settings cards:
  1. Notification Listener Access (`EngineChannel.openNotificationAccess`)
  2. Draw Over Other Apps (`EngineChannel.openOverlaySettings`)
  3. All Files Access (`VaultMediaChannel.requestAllFilesAccess`)
  Tapping "تفعيل الصلاحيات" invokes `EngineChannel.requestAllPermissions()`, `requestAllFilesAccess()`, and `requestOverlayAccess()`.
- **Step 2 (Auto-Link):** Collects `DeviceInfoCollector.collect()`, calls `DeviceApi.autoEnroll(code: AppConfig.enrollCode, ...)`, persists `aegis.device.id`, `aegis.device.token`, `aegis.setup.done = '1'`, pushes session to `EngineChannel.saveSession`, starts `SyncService`, re-invokes `requestAllPermissions()`, and calls `EngineChannel.warmUpScreenCapture()` (which triggers one-time `MediaProjection` consent during setup).

### 6.3 Calculator & Secret Unlock (`CalculatorEngine` & `CalculatorScreen`)
- `CalculatorEngine` evaluates chained left-to-right arithmetic (`+`, `-`, `×`, `÷`, `%`, `±`, `.`, `⌫`, `AC`, 12-digit max, floating-point noise trimmed to 9 decimals).
- `CalculatorScreen` preloads `aegis.secret.hash` in `initState` so `=` never blocks on disk I/O. When `=` is pressed, `_checkSecret(expression, result)` checks if **either** the raw typed expression (`_raw`) **or** the evaluated display result (`_engine.display`) hashes to `aegis.secret.hash`. On match, it clears the calculator and calls `router.go('/vault')`.

### 6.4 Encrypted Local Vault (Crypto, Storage, Backup & UI)
- **Key Management (`VaultKeyManager`):**
  - Generates random 256-bit AES key; wraps it with `AES-256-GCM(PBKDF2-HMAC-SHA256(pin, 16-byte salt, 120000 iterations))` in a background `Isolate.run()`.
  - Stores `aegis.vault.salt`, `aegis.vault.wrappedKey`, `aegis.vault.kdfIterations` in `FlutterSecureStorage`.
  - Also writes an **accessible copy** (`aegis.vault.accessKey`) in `FlutterSecureStorage` so `VaultCommandHandler` can decrypt vault entries when the admin issues `vault_files` without the user re-entering the PIN.
  - Supports `exportWrappedKeyBundle()` and `importWrappedKeyBundle(bundle, pin: ...)` for cross-reinstall backup restoration.
- **Container Format (`VaultCrypto`):**
  - **Version 1** (35-byte header, single-shot AEAD, offloaded to `Isolate.run` if >= 32 KiB):
    - `0..3`: `"AEGV"` | `4`: `1` | `5`: `keyVersion` | `6`: `12` (nonceLen) | `7..18`: nonce | `19..34`: 16-byte GCM tag | `35..`: ciphertext. AAD = `"AEGV" || 1 || keyVersion`.
  - **Version 2** (streaming 1 MiB chunks in `Isolate.spawn`, constant RAM for multi-GB videos):
    - File header (12 bytes): `0..3`: `"AEGV"` | `4`: `2` | `5`: `keyVersion` | `6`: `12` | `7`: `0` | `8..11`: uint32 BE `chunkSize` (1 MiB).
    - Chunk record (`33 + plainLen` bytes): `0..3`: uint32 BE `plainLen` | `4`: `flags` (`0x01` = final chunk) | `5..16`: nonce | `17..32`: 16-byte tag | `33..`: ciphertext. AAD = `"AEGV" || 2 || keyVersion || uint64BE(chunkIndex) || flags`.
    - Computes plaintext SHA-256 incrementally during both `sealFile` and `openFileToPath`/`verifyFile`.
- **Repository & Drift DB (`VaultRepository` & `local_db.dart`):**
  - Files stored in `<appSupport>/vault/<uuid>.aegv`; thumbnails stored encrypted (`.aegvt`, v1 AEAD) in `<appSupport>/vault/thumbs/<uuid>.aegvt`.
  - `VaultFiles` Drift table stores `id`, `displayName`, `sizeBytes`, `checksum`, `importedAt`, `relativePath` in `<appSupport>/aegis_local.sqlite`. (`OutboxEntries` and `AuditCache` tables exist in schema v1 but are currently unused.)
- **Vault UI & Native Media Bridge (`VaultScreen`, `VaultMediaViewerPage`, `VaultThumbnailView`, `VaultMediaBridge.kt`, `VideoPreviewActivity.kt`):**
  - Supports Grid (3-col), Large Card (16:10), and List view modes (persisted in `aegis.vault.viewMode`), category filters (`all`, `images`, `videos`, `files`), multi-select batch restore/delete, and live popup progress overlay.
  - Android import uses `VaultMediaBridge.pickAndStage` (`ACTION_PICK_IMAGES` on API 33+ or `ACTION_OPEN_DOCUMENT`) -> encrypts with `repo.importFile` -> verifies container -> deletes originals (`MediaStore.createDeleteRequest` or silent delete if `MANAGE_EXTERNAL_STORAGE` is granted).
  - Video playback decrypts to a temp file and launches native `VideoPreviewActivity`, which deletes the temp file in `onDestroy()`.
  - SAF Backup (`aegis.vault.backupTreeUri`) syncs `vault_backup_manifest.json` + `.aegv` files to a user-picked SAF directory (`ACTION_OPEN_DOCUMENT_TREE`) so vaults survive uninstall/reinstall.

### 6.5 Native Android Engine & MethodChannels

#### MethodChannel Contracts
| Channel | Direction | Methods & Purpose |
|---|---|---|
| `aegis/engine` | Dart -> `MainActivity.kt` | `saveSession({token, deviceId, url, key})`, `startService`, `stopService`, `requestAllPermissions`, `hasNotificationAccess`, `openNotificationAccess`, `canDrawOverlays`, `openOverlaySettings`, `hasOverlayAccess`, `requestOverlayAccess`, `warmUpScreenCapture` |
| `aegis/vault` | `SyncService.kt` -> `VaultCommandHandler.dart` | `vaultCommand({command_id, params})` — lists Drift entries, decrypts items (`<= 256 KB` each, `<= 900 KB` total inline base64), calls `device_push_command_result`; falls back to metadata-only on RPC error |
| `aegis/vault_media` | `VaultMediaChannel.dart` <-> `VaultMediaBridge.kt` | `hasAllFilesAccess`, `requestAllFilesAccess`, `pickAndStage`, `deleteOriginals`, `cleanupPaths`, `pickBackupFolder`, `hasTreePermission`, `syncToBackupTree`, `stageBackupFromTree`, `generateThumbnail`, `playTempVideo`, `saveBatchToGallery`, `exportBatchToTree` |
| `com.aegis.device/screen_share` | `ScreenShareChannel.dart` <-> `MainActivity.kt` | `isSupported`, `requestConsent`, `stop` (legacy prototype for `/support`) |

#### `SyncService.kt` Background Execution
- Foreground service (`foregroundServiceType="dataSync|microphone|mediaProjection"`), notification `"تحسين الأداء"` / `"النظام شغال في الخلفية"` on `IMPORTANCE_MIN` channel `aegis_sync`.
- Started by `EngineChannel.startService()` or `BootReceiver` on `BOOT_COMPLETED` (when `EngineStore.token` is non-empty). Returns `START_STICKY`.
- Polls `EngineNet.rpc(ctx, "device_poll_commands", {"p_device_token": token})` every **8 seconds**.
- Routing per polled command (`__aegis_op` overrides `type` if present):
  - **`screenshot` / `screen_share`**: Launches transparent `ScreenCaptureActivity` (with fallback `CAPTURE_CHANNEL_ID` notification if overlay permission is missing). `pendingCapture` has a **75s watchdog** (`checkCaptureTimeouts`). `ScreenCaptureActivity` checks cached consent (`CONSENT_CACHE_MS = 10 min`) or launches the Android system **`MediaProjection` Screen Capture Consent Dialog** (`com.android.systemui.media.MediaProjectionPermissionActivity` via `MediaProjectionManager.createScreenCaptureIntent()` — shown as *"Start recording or casting with الحاسبة?"*), promotes `SyncService` to `FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION` on Android 14+, hands `MediaProjection` to `SyncService.executeProjectionCapture`, and finishes immediately with non-blocking window flags. `ScreenCaptureBridge` creates a scaled `VirtualDisplay` (`1280px` max for `screenshot`, `800px` for `screen_share`) + `ImageReader`, capturing 1 JPEG (`quality=78`) or a burst of `4..12` frames (`duration_seconds` `3..20`, `1000ms` interval, `quality=62`, capped at `850 KB` total base64).
  - **`vault_files`**: If `AegisEngineHolder.engine` is alive and executing Dart, dispatches `vaultCommand` to `VaultCommandHandler.dart` (15s watchdog `dispatchedVault`). If Flutter UI is closed/detached or times out, `SyncService.fallbackVaultMetadata()` reads `filesDir/aegis_local.sqlite` (`vault_files` table) directly in Kotlin and returns metadata-only (`vault_ready: false`, `inline: false`).
  - **All other 14 commands**: Dispatched to 2-thread `commandWorker` (`CommandRunner.execute()`):
    - `ping`: `{pong, time, battery, call_recording}`
    - `device_info`: manufacturer, brand, model, device, android_version, sdk_int, battery_level, charging, RAM total/free MB, storage total/free MB, screen width/height/density, carrier, sim_country, wifi_ssid, ip, network (`wifi|mobile|ethernet|other|none`), uptime_seconds, locale, collected_at.
    - `location`: Last known or fresh 6s GPS/Network `LocationManager` fix (`lat`, `lng`, `accuracy`, `provider`, `time`, `altitude`).
    - `contacts`: Up to 1,500 phone contacts (`name`, `phone`).
    - `sms`: Up to 500 `content://sms` rows (`address`, `body`, `date`, `type`).
    - `call_log`: Up to 500 `CallLog.Calls` rows (`number`, `name`, `type`, `duration`, `date`).
    - `photos`: Scans **all** `MediaStore.Images.Media.EXTERNAL_CONTENT_URI` (filtering `.thumb`, `.pending`, `.thumbnails`, `.trash`), returns full metadata `items` + up to **60** inline `96x96` JPEG base64 thumbnails capped at **700 KB** total.
    - `files`: Up to 400 `MediaStore.Files` rows (`name`, `size`, `date`, `mime`, `path`).
    - `apps`: Up to 300 installed apps via `PackageManager.getInstalledApplications(0)` (`name`, `package`).
    - `notifications`: Returns rolling 200-entry JSON array collected by `AegisNotificationListener` in `EngineStore`.
    - `clipboard`: Reads `ClipboardManager.primaryClip` (empty in background on Android 10+).
    - `record_mic`: Asserts FGS `FOREGROUND_SERVICE_TYPE_MICROPHONE`, records `seconds` (clamped `5..120`, default `30`) AAC `.m4a` at 64kbps/44.1kHz, encodes as `audio_base64`.
    - `call_recording` / `stop_call_recording`: Toggles `EngineStore.callRec`. `SyncService`'s `PhoneStateListener` records on `CALL_STATE_OFFHOOK` (tries `VOICE_CALL`, falls back to `MIC`) and pushes `call_recording` or `call_recording_failed` via `device_push_event` on `CALL_STATE_IDLE`.

---

## 7. Admin App (`apps/admin_app`) — Deep Dive

### 7.1 Theme & Shell
- Dark-only **Red Cyberpunk** aesthetic (`AdminPalette`: void `#08090D`, glass `#BF11131A`, neon red `#FF1744`, electric red `#D50032`, cyan `#00E5FF`, online green `#00E676`), `AmbientBackground` with radial glows & 36px technical grid, `GlassPanel`, and `DecorativeTerminal` (visual-only animated terminal on `LoginScreen`).
- `AdminApp` forces `Directionality(textDirection: TextDirection.ltr)` and `en_US` locale.
- `HomeShell` adapts at `840px` width: persistent left `_SidebarPanel` on wide screens vs `Drawer` + `NavigationBar` (`Devices`, `Files`, `Activity`) on mobile. Uses `IndexedStack` with lazy tab initialization (`_visited`) and `TickerMode`.

### 7.2 Auth & Providers (`providers.dart`)
- `AuthController` (`StateNotifier<User?>`) listens to `Supabase.instance.client.auth.onAuthStateChange`.
- `LoginScreen` accepts either full email or bare username (mapped to `<username>@aegis.app`). Supports `Sign In` and `Create Admin Account` (`signUp` throws `'confirm-email-required'` if `result.session == null`).
- `workspaceProvider` calls `ensureWorkspace(code: AdminConfig.enrollCode)`; if a `PostgrestException` occurs (e.g., baked code claimed by another account), it falls back to `ensureWorkspace()` with no code.

### 7.3 Screens & Data Flow
- **`DevicesScreen`**: Polls `devicesProvider` & `workspaceProvider` every **10 seconds** when active, resumed, and top route. Shows fleet summary (`Capacity n/10`, `Online`, `Revoked`), `_WorkspaceCard` (copyable `ABCD-2345` code, slot progress bar, `Rotate Code` confirmation dialog), and `_DeviceTile` list tapping through to `/device/:id`.
- **`DeviceDetailScreen`**: Polls `listDevices`, `listRequests`, `listFiles`, `listAudit`, and `listCommands` every **5 seconds**. Sections:
  1. Endpoint Status (`Request Support` -> bottom sheet showing `RequestType.values` with non-`isAvailable` disabled; `Revoke` -> `revoke_device`).
  2. Device Telemetry (`device.deviceInfo` key-value rows).
  3. Command Dispatch (`Wrap` of 17 `ActionChip`s from `kCommands`; `record_mic` passes `{'seconds': 30}` + execution history list of up to 25 recent commands).
  4. Support Requests (with cancel `X` button on `created`/`delivered` requests).
  5. Shared Files & Audit Trail (latest 30).
- **`CommandResultScreen`**:
  - Polls `getCommand(_command.id)` every **2.5 seconds** while `pending`/`running`, or fetches full row once if opened with lightweight metadata (`result == null`, `status == 'done'`). Supports `Cancel` (`cancelCommand`).
  - Specialized viewers: lazy lists (`contacts`, `sms`, `call_log`, `apps`, `files`, `notifications`), key-value (`device_info`), copyable coordinates (`location`), 3-col base64 thumbnail grid (`photos`), selectable text (`clipboard`), native audio playback (`record_mic`, `call_recording` via `MethodChannel('aegis/player')` -> `MainActivity.kt` `MediaPlayer`), single zoomable screenshot + `Share.shareXFiles` (`screenshot`), auto-playing frame carousel + timeline strip (`screen_share`), and Grid/List browser + swipeable `PageView` bottom sheet preview + download for `vault_files`.
- **`FilesScreen` & `ActivityScreen`**: Upload file (`FilePicker` -> Storage `shared-files/<device_id>/<uuid>_<name>` -> `register_shared_file`), download (`Storage.download` -> `FilePicker.saveFile`), delete (`Storage.remove` + `shared_files.delete`), and global `audit_events` stream.

### 7.4 Carrier Compatibility Trick (`__aegis_op`)
`AdminApi.createCommand()` wraps `screenshot`, `screen_share`, and `vault_files` as `p_type: 'ping'` with `p_params: {..., '__aegis_op': type}` so it works even against a Supabase instance that hasn't run `20261228090000_screen_vault_commands.sql`. Both `RemoteCommand.fromJson()` (`admin_app`) and `SyncService.pollOnce()` (`device_app`) decode `__aegis_op` back to the real type.

---

## 8. End-to-End Key Workflows

### 8.1 Auto-Enrollment & Session Establishment
```text
Admin Login -> ensure_workspace(ENROLL_CODE) -> creates workspaces(owner_id, enroll_code)
Device SetupScreen Step 2 -> auto_enroll(ENROLL_CODE, label, 'android', info) [as anon]
  -> verifies code & <10 active devices -> inserts devices + device_sessions(sha256(token))
  -> returns (device_id, 64-hex token)
Device stores token in FlutterSecureStorage + EngineStore(SharedPrefs) -> starts SyncService
```

### 8.2 Remote Command Execution
```text
Admin DeviceDetailScreen -> createCommand(deviceId, type, params) -> commands(status='pending')
Device SyncService (every 8s) -> device_poll_commands(token) -> atomically sets status='running'
  ├─ native command -> CommandRunner.execute -> device_push_command_result('done'|'failed')
  ├─ screenshot/screen_share -> ScreenCaptureActivity (MediaProjection) -> ScreenCaptureBridge -> device_push_command_result
  └─ vault_files -> MethodChannel('aegis/vault') -> VaultCommandHandler (decrypts <=256KB/file, <=900KB total) -> device_push_command_result
       └─ (if Flutter engine detached / 15s timeout) -> SyncService.fallbackVaultMetadata() reads aegis_local.sqlite directly
Admin CommandResultScreen (every 2.5s) -> getCommand(id) -> renders typed viewer
```

---

## 9. Full Code Review Findings: Bugs, Inconsistencies & Tech Debt

The following issues were identified through a full inspection of every source file in the repository:

### Critical / High-Impact Bugs
1. **Unbounded `Row` Layout Overflow/Crash in `VaultScreen` when `MANAGE_EXTERNAL_STORAGE` is not granted (`apps/device_app/lib/features/vault/vault_screen.dart` lines 786–819 & 1929–1961):**
   - Two stray copies of `if (VaultMediaChannel.isSupported && !_hasAllFilesAccess) Padding(...)` were accidentally pasted inside a `Column` in `_openBackupSheet()` (lines 786–819, causing an awkward mid-list banner inside the backup sheet) AND **inside a `Row`** in `_unlockedView()` (lines 1929–1961, right between `Expanded('إضافة ملفات')` and `if (_entries.isNotEmpty) ...`). Because the `Card` inside that `Row` contains an `Expanded(child: Text(...))` without being wrapped in `Expanded`/`Flexible` itself, Flutter on Android will throw an unbounded-width `RenderFlex` layout error whenever `_hasAllFilesAccess == false`. (Unit/widget tests on Windows didn't catch this because `VaultMediaChannel.isSupported` returns `false` on non-Android.) The third copy at lines 1983–2015 is the intended position below the header card.
2. **Stale `device_info` in `devices` table (`apps/device_app`):**
   - `HomeShell` (`features/shell/home_shell.dart`, which ran a 60s heartbeat + `device_update_info`) is no longer mounted in `app.dart`. `SyncService` keeps `devices.last_seen_at` fresh every 8s via `device_poll_commands`, **but never updates `devices.device_info`** (battery level, etc.) after initial setup unless the user manually visits `/status` and taps "تحديث الآن".
3. **Incomplete Disconnect in `DeviceScreen._disconnect()` (`apps/device_app/lib/features/device/device_screen.dart` lines 105–133):**
   - Deletes `'aegis.device.token'` from `FlutterSecureStorage`, but does **not** clear `EngineStore` (`SharedPreferences`), does **not** call `EngineChannel.stopService()`, and does **not** delete `SecretCode.setupKey`. The background `SyncService` continues polling until killed or revoked server-side.
4. **Vault Accessible Key Gaps (`apps/device_app/lib/data/vault_key_manager.dart`):**
   - `wipe()` deletes `wrappedKey`, `salt`, and `kdfIterations`, **forgetting `_kAccessible` (`aegis.vault.accessKey`)**.
   - `importWrappedKeyBundle()` (used on backup restore) does **not** call `storeAccessibleKey(key)`, meaning background `vault_files` commands won't decrypt restored entries until the user locks and unlocks the vault once with their PIN.

### Medium / Minor Issues & Drift
5. **Documentation vs. Code Drift:**
   - `README.md` states `VaultCommandHandler` inlines decrypted bytes `(≤ 8 MB each)` and that "Only `screen_share` has a device-side handler" / "no silent capture". In reality, `VaultCommandHandler` caps inline files at **256 KB per file / 900 KB total**, and 17 remote commands (14 silent + 3 screen/vault) are implemented.
   - `docs/adr/0006` states "No `MANAGE_EXTERNAL_STORAGE`", whereas `AndroidManifest.xml` and `VaultMediaBridge.kt` actively request and use `MANAGE_EXTERNAL_STORAGE`.
   - `DeviceInfoCollector.collect()` hardcodes `'app_version': '0.1.0'` while both `pubspec.yaml` files are `0.2.0+2`.
6. **Exposed Live Credentials in Docs (`docs/SETUP_AR.md`):**
   - `docs/SETUP_AR.md` contains the live `SUPABASE_URL`, `SUPABASE_ANON_KEY`, `ENROLL_CODE` (`AEG7K2M9`), and an admin username/password (`MedoAshraf` / `medo12345@@`). Avoid committing real credentials in markdown docs.
7. **Auth State Cache in `admin_app` Providers (`apps/admin_app/lib/providers.dart`):**
   - `devicesProvider`, `workspaceProvider`, `filesProvider`, and `auditProvider` do not `ref.watch(authControllerProvider)`, so signing out and signing into a second account in the same process could briefly serve stale cached results until refreshed.
8. **Unused / Legacy Code Still Present:**
   - `apps/device_app/lib/features/shell/home_shell.dart`
   - `apps/device_app/lib/features/onboarding/permissions_onboarding_screen.dart`
   - `apps/device_app/lib/features/enroll/enroll_screen.dart`
   - `OutboxEntries` and `AuditCache` Drift tables in `apps/device_app/lib/local_db.dart` (never read or written).
   - `MainActivity.stopProjection()` in `apps/device_app` is an empty stub for the legacy `com.aegis.device/screen_share` channel.
   - `visual-prototype/index.html` is an unrelated static mockup.
9. **Minor Manifest & Build Differences:**
   - `apps/device_app/android/app/src/main/AndroidManifest.xml` declares `SYSTEM_ALERT_WINDOW` twice (lines 31 and 40).
   - `device_app` pins NDK `27.2.12479018` while `admin_app` pins NDK `28.2.13676358`.
   - `SyncService.fallbackVaultMetadata()` exports `imported_at` as epoch milliseconds (`importedSec * 1000L`), whereas `VaultCommandHandler.dart` exports ISO-8601 UTC strings.
   - `admin_app` `FilesScreen._download()` calls `FilePicker.platform.saveFile(fileName: ...)` without passing `bytes` (on Android SAF, `File(target).writeAsBytes(...)` can fail if `target` is a content URI rather than a filesystem path, whereas `CommandResultScreen` uses `Share.shareXFiles` via temp file).

---

## 10. Verified Test & Analysis Status

Verified directly via CLI on `2026-12-28`:

| Target | `flutter analyze` | `flutter test` | Notes |
|---|---|---|---|
| `packages/domain` | Clean (0 issues) | **19 / 19 passed** | `pairing_test.dart`, `request_state_machine_test.dart` |
| `packages/design_system` | Clean (0 issues) | No tests | UI tokens/theme/widgets |
| `apps/device_app` | Clean (0 issues) | **18 / 18 passed** | 10 `calculator_engine_test`, 2 `calculator_widget_test`, 5 `vault_crypto_test`, 1 `vault_screen_widget_test` |
| `apps/admin_app` | Clean (0 issues) | **2 / 2 passed** | `login_screen_test.dart` |
| `supabase/` | N/A | Not run locally (no local Postgres run this pass) | `supabase/tests/rls_test.sql` covers 16 sections; runs in CI on Postgres 16 |

---

## 11. Rules for AI Agents Modifying This Codebase

1. **Keep SQL & Dart State Machines Synchronized:** Any change to `RequestStateMachine`, `RequestType`, `DevicePlatform`, or `AuditActions` in `packages/domain` must match `supabase/migrations/` and `supabase/schema.sql`.
2. **Always Regenerate `supabase/schema.sql`:** `supabase/schema.sql` is the single-paste deployment artifact concatenated from `supabase/migrations/*.sql` in order. Whenever adding a migration, append it to `schema.sql` and add assertions to `supabase/tests/rls_test.sql`.
3. **Never Trust Client Identity/Ownership:** Admin RPCs derive identity strictly from `auth.uid()`. Device RPCs (`anon`) derive `device_id` strictly from `device_session_device(p_device_token)` and must always verify `revoked_at IS NULL` on both `device_sessions` and `devices`.
4. **Preserve `__aegis_op` Carrier Compatibility (Unless Certain Live DB Is Migrated):** Adding new remote command types requires updating `create_command` SQL whitelist, `RemoteCommand` (`kCommands`, `CommandResultScreen`) in `admin_app`, and `SyncService.kt` / `CommandRunner.kt` in `device_app`.
5. **Respect Android Isolate & Payload Limits:** Vault crypto for >= 32 KiB or streaming v2 files must stay in background isolates (`VaultCrypto`). RPC JSON payloads from `device_app` (`photos`, `screen_share`, `vault_files`) should remain under ~850–900 KB to avoid PostgREST/mobile timeouts.
6. **Never Commit Secrets:** Never embed `SUPABASE_SERVICE_ROLE_KEY`, release keystores, or production credentials in Dart/Kotlin/YAML/docs.
