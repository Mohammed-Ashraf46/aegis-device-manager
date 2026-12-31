# ADR 0008 — Auto-enrollment via a baked workspace code (no QR)

## Context

The MVP required the admin to type the device ID (or scan a QR) and then the device
holder to accept a pending invitation. In practice that means holding the device and
doing a pairing dance for every phone, and the device app needed its own Supabase
account (the same owner account) to read its requests.

The product requirement is: install the device app → grant the permissions shown on
the first-run screen → the admin app sees the device immediately. No QR, no code entry,
no touching the device.

## Decision

1. **Workspaces.** Each admin account owns one row in `workspaces` with an 8-character
   `enroll_code` (32-symbol alphabet, 40 bits → 32^8 ≈ 1.1e12) and `max_devices = 10`.
   `ensure_workspace(p_code)` is idempotent; when the admin APK is built with an
   `ENROLL_CODE` define, the first call claims exactly that code.
2. **Baked code.** The device APK is built with the same `ENROLL_CODE` define. On first
   launch the device app shows the permissions screen; when the required permissions are
   granted it calls `auto_enroll(code, label, platform, info)`.
3. **Device token.** `auto_enroll` creates the device row under the workspace owner,
   issues a 256-bit per-device session token (stored as SHA-256 in `device_sessions`)
   and returns it once. The device stores it in secure storage.
4. **Token-only device API.** The device app has no Supabase account. Device-side reads
   and writes go through `SECURITY DEFINER` RPCs that take the raw token
   (`device_self`, `device_list_requests`, `device_list_shared_files`,
   `device_list_audit`, `device_update_info`, `heartbeat_device_token`,
   `device_transition_request`). They are granted to `anon`; each resolves the token via
   `device_session_device()` and never trusts a client-supplied device id.
5. **Device info.** `devices.device_info jsonb` holds model, brand, Android version,
   SDK int, battery level/state, app version — collected with `device_info_plus` and
   `battery_plus`, refreshed on every heartbeat.
6. **Admin visibility.** The admin app polls `devices` every 10 s (RLS already scopes it
   to `owner_id = auth.uid()`) and shows the enrollment code, the `n/10` counter, and a
   rotate button.
7. **Limit.** At most `max_devices` non-revoked devices per workspace, enforced inside
   `auto_enroll` (single statement inside the definer function; no client trust).

## Consequences

- Removing the pairing flow deletes the QR code from both apps (`qr_flutter` removed).
- The enrollment code becomes the only enrollment secret. It lives in the device APK and
  can be extracted; worst case is that someone enrolls a device until the 10-device limit
  is reached. The admin can rotate the code (existing devices stay linked) and revoke
  any device.
- The device holder can still disconnect at any time (clearing the local token).
- All remote actions still require the device-side consent that already existed
  (`delivered → accepted` requires the device token, i.e. the person holding the device).
