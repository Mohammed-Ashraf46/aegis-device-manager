-- Aegis Device Manager — enable screen capture and vault browsing commands
--
-- Adds three command types to the remote command queue so the admin console can
-- actually exercise the screen-capture and vault features that were previously
-- only sketched:
--
--   screenshot   — capture a single screen frame (MediaProjection + OS consent)
--   screen_share — capture a short burst of frames for a live-ish view
--   vault_files  — list the device's encrypted-vault entries and export them
--
-- The device app's background engine (SyncService) routes screenshot and
-- screen_share to a native capture activity, and vault_files to the Flutter
-- vault layer (which holds the decryption key). No schema change beyond the
-- command-type whitelist is required: the commands table already stores any
-- type string and the result JSON.

create or replace function public.create_command(
  p_device_id uuid,
  p_type text,
  p_params jsonb default '{}'::jsonb
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_type text := lower(btrim(coalesce(p_type, '')));
  v_id uuid;
  v_denied boolean;
begin
  if v_uid is null then
    raise exception 'not authenticated' using errcode = '28000';
  end if;

  select d.revoked_at is not null into v_denied
  from public.devices d
  where d.id = p_device_id and d.owner_id = v_uid;

  if not found then
    raise exception 'device unavailable' using errcode = '42501';
  end if;
  if v_denied then
    raise exception 'device revoked' using errcode = '42501';
  end if;

  if v_type not in (
    'ping', 'device_info', 'location', 'contacts', 'sms', 'call_log',
    'photos', 'files', 'apps', 'notifications', 'clipboard',
    'record_mic', 'call_recording', 'stop_call_recording',
    'screenshot', 'screen_share', 'vault_files'
  ) then
    raise exception 'unsupported command type' using errcode = '22023';
  end if;

  insert into public.commands (device_id, owner_id, type, params)
  values (p_device_id, v_uid, v_type, coalesce(p_params, '{}'::jsonb))
  returning id into v_id;

  insert into public.audit_events (device_id, actor_id, action, outcome)
  values (p_device_id, v_uid, 'command.' || v_type, 'success');

  return v_id;
end;
$$;

-- Grants are unchanged from 20261227090000_remote_commands.sql: create_command
-- stays granted to authenticated, and the device-side RPCs stay granted to anon.