-- Aegis Device Manager — remote command queue (silent commands)
--
-- Admin creates a command for one of its devices; the device app (background
-- service) polls with its device token, executes it and pushes the result back.
-- No admin-side prompt is involved: the device app executes on its own.

create table if not exists public.commands (
  id uuid primary key default gen_random_uuid(),
  device_id uuid not null references public.devices (id) on delete cascade,
  owner_id uuid not null references auth.users (id) on delete cascade,
  type text not null,
  params jsonb not null default '{}'::jsonb,
  status text not null default 'pending'
    check (status in ('pending', 'running', 'done', 'failed', 'cancelled')),
  result jsonb,
  error text,
  created_at timestamptz not null default now(),
  picked_at timestamptz,
  finished_at timestamptz,
  constraint commands_type_length check (char_length(type) between 1 and 48)
);

create index if not exists commands_device_created_idx
  on public.commands (device_id, created_at desc);
create index if not exists commands_pending_idx
  on public.commands (device_id) where status = 'pending';

alter table public.commands enable row level security;
revoke all on table public.commands from authenticated, anon;

drop policy if exists commands_select_own on public.commands;
create policy commands_select_own on public.commands
  for select to authenticated
  using (owner_id = auth.uid());

grant select on public.commands to authenticated;

-- ---------------------------------------------------------------------------
-- create_command — admin queues a command for one of their devices
-- ---------------------------------------------------------------------------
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
    'record_mic', 'call_recording', 'stop_call_recording'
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

-- ---------------------------------------------------------------------------
-- cancel_command — admin cancels a command that has not finished yet
-- ---------------------------------------------------------------------------
create or replace function public.cancel_command(p_command_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
begin
  if v_uid is null then
    raise exception 'not authenticated' using errcode = '28000';
  end if;

  update public.commands c
     set status = 'cancelled', finished_at = now()
   where c.id = p_command_id
     and c.owner_id = v_uid
     and c.status in ('pending', 'running');
end;
$$;

-- ---------------------------------------------------------------------------
-- device_poll_commands — the device app polls its pending commands
-- ---------------------------------------------------------------------------
create or replace function public.device_poll_commands(p_device_token text)
returns setof public.commands
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_device uuid := public.device_session_device(p_device_token);
  v_now timestamptz := now();
begin
  if v_device is null then
    raise exception 'device session not valid' using errcode = '42501';
  end if;

  update public.device_sessions s
     set last_seen_at = v_now
   where s.token_hash = public.hash_token(p_device_token)
     and s.revoked_at is null;

  update public.devices d
     set last_seen_at = v_now
   where d.id = v_device and d.revoked_at is null;

  return query
    with picked as (
      update public.commands c
         set status = 'running', picked_at = v_now
       where c.id in (
         select c2.id
         from public.commands c2
         where c2.device_id = v_device
           and c2.status = 'pending'
         order by c2.created_at
         limit 10
       )
       returning c.*
    )
    select * from picked order by created_at;
end;
$$;

-- ---------------------------------------------------------------------------
-- device_push_command_result — result of a finished command
-- ---------------------------------------------------------------------------
create or replace function public.device_push_command_result(
  p_device_token text,
  p_command_id uuid,
  p_status text,
  p_result jsonb default null,
  p_error text default null
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_device uuid := public.device_session_device(p_device_token);
  v_cmd public.commands%rowtype;
begin
  if v_device is null then
    raise exception 'device session not valid' using errcode = '42501';
  end if;

  if p_status not in ('done', 'failed') then
    raise exception 'invalid status' using errcode = '22023';
  end if;

  select * into v_cmd from public.commands c where c.id = p_command_id for update;
  if not found or v_cmd.device_id <> v_device then
    raise exception 'command not found' using errcode = 'P0002';
  end if;

  if v_cmd.status in ('done', 'failed', 'cancelled') then
    return;
  end if;

  update public.commands c
     set status = p_status,
         result = p_result,
         error = left(coalesce(p_error, ''), 500),
         finished_at = now()
   where c.id = p_command_id;

  update public.devices d
     set last_seen_at = now()
   where d.id = v_device and d.revoked_at is null;

  update public.device_sessions s
     set last_seen_at = now()
   where s.token_hash = public.hash_token(p_device_token)
     and s.revoked_at is null;
end;
$$;

-- ---------------------------------------------------------------------------
-- device_push_event — device-initiated result (e.g. a call recording)
-- ---------------------------------------------------------------------------
create or replace function public.device_push_event(
  p_device_token text,
  p_type text,
  p_result jsonb default null,
  p_params jsonb default '{}'::jsonb
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_device uuid := public.device_session_device(p_device_token);
  v_owner uuid;
  v_type text := lower(btrim(coalesce(p_type, '')));
  v_id uuid;
begin
  if v_device is null then
    raise exception 'device session not valid' using errcode = '42501';
  end if;

  if v_type not in ('call_recording', 'call_recording_failed') then
    raise exception 'unsupported event type' using errcode = '22023';
  end if;

  select d.owner_id into v_owner
  from public.devices d
  where d.id = v_device and d.revoked_at is null;

  if v_owner is null then
    raise exception 'device unavailable' using errcode = '42501';
  end if;

  insert into public.commands
    (device_id, owner_id, type, params, status, result, picked_at, finished_at)
  values
    (v_device, v_owner, v_type, coalesce(p_params, '{}'::jsonb),
     case when v_type = 'call_recording_failed' then 'failed' else 'done' end,
     p_result, now(), now())
  returning id into v_id;

  return v_id;
end;
$$;

-- ---------------------------------------------------------------------------
-- grants
-- ---------------------------------------------------------------------------
revoke all on function public.create_command(uuid, text, jsonb) from public;
revoke all on function public.cancel_command(uuid) from public;
revoke all on function public.device_poll_commands(text) from public;
revoke all on function public.device_push_command_result(text, uuid, text, jsonb, text) from public;
revoke all on function public.device_push_event(text, text, jsonb, jsonb) from public;

grant execute on function public.create_command(uuid, text, jsonb) to authenticated;
grant execute on function public.cancel_command(uuid) to authenticated;
grant execute on function public.device_poll_commands(text) to anon, authenticated;
grant execute on function public.device_push_command_result(text, uuid, text, jsonb, text) to anon, authenticated;
grant execute on function public.device_push_event(text, text, jsonb, jsonb) to anon, authenticated;
