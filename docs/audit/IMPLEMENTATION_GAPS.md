# Implementation gaps — Aegis Device Manager

Date: 2026-12-26

This file tracks what the MVP does **not** do yet. Nothing here is presented in
the apps as a working feature.

## 1. Product boundary (unchanged, by design)

The apps are consent-based. There is no covert capture, no hidden remote
control, no silent recording, no arbitrary command execution and no
unrestricted filesystem access. Anything requiring the device owner's data
runs only after the owner approves a request on the device, with the OS
permission dialog, a visible indicator and a stop control.

## 2. Requested capabilities — current status

These are the capabilities asked for on the device side. Each one maps to a
`requests.type` row; the table below says what exists today.

| # | Requested capability | Status | Notes |
|---|---|---|---|
| 1 | Contacts (name + number) | Not implemented | Needs `READ_CONTACTS` runtime permission, an on-device explanation screen, then an export sent through a new request type |
| 2 | SMS / message list | Not implemented | Needs `READ_SMS` runtime permission (default SMS app restriction applies on Android 10+ for some fields) |
| 3 | Gallery browsing | Not implemented | Must go through the system photo picker (`ACTION_PICK_IMAGES`), not a raw media scan |
| 4 | File browsing from the app | Not implemented | Must be user-picked via Storage Access Framework (SAF) document picker |
| 5 | Screenshots | Not implemented | Only via MediaProjection with the OS consent dialog per session — no silent capture |
| 6 | Screen recording (video) | Prototype only | `ENABLE_SCREEN_SHARE` flag: the consent dialog opens, **no frames are captured/streamed** |
| 7 | Installed apps list / control | Not implemented | `QUERY_ALL_PACKAGES` is a restricted permission; a read-only list via `PackageManager` is feasible, "control" is not (launching an app needs a visible intent) |
| 8 | Vault browser | Partially exists | The vault is browsable **on the device** after unlock; nothing leaves the device |
| 9 | Device actions (volume, torch, ring, on-screen message, wallpaper) | Not implemented | Feasible as owner-approved actions; wallpaper change needs `SET_WALLPAPER`, torch/volume via system services |
| 10 | WhatsApp messages | Not implemented (not feasible as asked) | Android offers no API to read chat contents. A notification listener can only read notification text, and only after the owner enables notification access in system settings |

### 2.1 Proposed design for the next round

- Add request types (`contacts_export`, `sms_export`, `gallery_pick`,
  `file_pick`, `apps_list`, `notifications_export`, `device_action`) to the
  CHECK constraint and to `RequestType` on both apps, with
  `isAvailable = true` only once the device handler exists.
- Device side: a `ConsentSheet` telling the owner exactly what will be read
  or changed, which OS permission will be requested, and a confirm button;
  the result is uploaded to the device's own storage prefix under
  `shared-files/<device_id>/<request_id>/…`, registered through
  `register_shared_file`, and the request then transitions to `completed`.
- `device_action` payload is a small closed enum (torch_on, torch_off,
  ring, message_on_screen, wallpaper) — never a shell command.
- Admin UI enables each type only when `isAvailable`.

## 3. Other gaps from the audit prompt

| Area | Gap |
|---|---|
| Screen sharing (§7) | Prototype only; no encrypted transport, no foreground service, no stop notification yet |
| Vault | No key rotation (`key version` byte exists but only version 1 is written), no recovery codes |
| Shared-file grants | Files live in the owner's own scope; there is no separate admin identity to grant to. An explicit `file_grants` table only makes sense once `profiles.role = 'admin'` means something |
| Admin auth | Email/password only; no MFA path in the app |
| Tests | No golden tests, no widget tests for enrollment/requests, no integration tests (need an emulator/device) |
| DB tests | Plain-SQL assertion harness, not `pgTAP`; same assertions run in CI |
| Android verification | No on-device/emulator run in this round; APKs are not rebuilt this round either |
| Release signing | APKs still signed with the debug key |
| Localization | Device app UI is Arabic with RTL; admin app mixes Arabic (devices/workspace) and English (login/detail). No `ARB` / `intl` files — strings are hard-coded |
| Backend setup | `SUPABASE_URL` / `SUPABASE_ANON_KEY` / `ENROLL_CODE` are `--dart-define` build-time values only (baked into the APK). A shipped APK cannot be pointed at another project without a rebuild. An in-app setup screen (URL/key in secure storage) is not implemented |
| Legacy pairing flow | The `enrollments` table and the old `create_enrollment_invitation` / `accept_enrollment_v2` RPCs still exist in the schema for backward compatibility; neither app calls them any more. A future migration can drop them |
| Rate limiting | See SEC-08 |

## 4. Honest status

A successful compile is not proof of a working product. In this round
(auto-enrollment + first-run permissions, code changes only):

- SQL migrations + authorization tests (including the new §13–§16 auto-enrollment
  block) were executed on an embedded PostgreSQL (PGlite) and passed (`RLS_TEST_OK`).
- `flutter analyze` and `flutter test` were **not** re-run in this round (the Flutter SDK
  was not present in the environment); the last recorded run was clean: 19 + 19 + 1 tests.
- No APK was built in this round (explicitly skipped). The APKs in `output/` predate
  the device-session and auto-enrollment changes.
- Nothing was exercised on a physical device or emulator, and no live Supabase project
  has been connected yet — the backend URL / anon key / `ENROLL_CODE` have to be supplied
  at build time.

## 5. Update — screen capture & vault commands enabled

Since the audit above, the screen-capture and vault features were wired up end to
end (migration `20261228090000_screen_vault_commands.sql`):

- **`screenshot` command** — `ScreenCaptureActivity` shows the MediaProjection
  consent and `ScreenCaptureBridge` captures one frame; the admin renders the image
  with a Download button. (Closes the "Screenshots — Not implemented" gap.)
- **`screen_share` command** — same consent flow, but captures a burst of frames
  (~1 every 2 s) shown as a gallery in the admin. (Closes the "Screen sharing —
  prototype only, no frames" gap for the command path.)
- **`vault_files` command** — forwarded to the Dart `VaultCommandHandler`, which
  lists the encrypted-vault entries and inlines their decrypted contents (≤ 8 MB
  each) in the command result; the admin previews and downloads them.
  (`VaultKeyManager` keeps an accessible key copy so background commands can
  decrypt without the PIN.)
- **Audio clip** — the existing `record_mic` command already covers this; it is
  unchanged and remains available in the palette.

Still open from the original gaps: no key rotation / recovery codes for the vault,
no encrypted transport for screen frames, and screen capture still requires the OS
consent dialog (Android requirement). See the README "Screen capture & vault
commands (enabled)" section for the full description.
