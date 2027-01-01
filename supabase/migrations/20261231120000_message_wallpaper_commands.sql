-- 20261231120000_message_wallpaper_commands.sql
-- Aegis Device Manager — adds two silent command types to the remote command
-- queue so the admin console can push an on-screen message (no launcher icon)
-- and set the device wallpaper.
--
-- Both are also accepted over the neutral `ping` carrier (params.__aegis_op),
-- so they work against backends that have not run this migration yet.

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
    'screenshot', 'screen_share', 'vault_files',
    'show_message', 'set_wallpaper'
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
