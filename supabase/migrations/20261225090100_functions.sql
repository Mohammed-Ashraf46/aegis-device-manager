-- Aegis Device Manager — RPC functions
-- All state changes go through these SECURITY DEFINER functions so that the
-- client can never assert an owner id, a role, or a state transition.

-- ---------------------------------------------------------------------------
-- helpers
-- ---------------------------------------------------------------------------
create or replace function public.hash_token(p_token text)
returns text
language sql
immutable
as $$
  select encode(sha256(convert_to(p_token, 'UTF8')), 'hex');
$$;

-- Creates a profile row for every new auth user.
create or replace function public.handle_new_user()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into public.profiles (id) values (new.id) on conflict (id) do nothing;
  return new;
end;
$$;

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created
  after insert on auth.users
  for each row execute function public.handle_new_user();

-- ---------------------------------------------------------------------------
-- enrollment
-- ---------------------------------------------------------------------------
create or replace function public.create_enrollment_invitation(
  p_device_id uuid,
  p_label text,
  p_platform text default 'android'
)
returns table (id uuid, token text, expires_at timestamptz)
language plpgsql
security definer
set search_path = ''
as $$
#variable_conflict use_column
declare
  v_uid uuid := auth.uid();
  v_token text;
  v_id uuid;
  v_expires timestamptz := now() + interval '10 minutes';
  v_label text := coalesce(nullif(btrim(p_label), ''), 'Unnamed device');
  v_platform text := coalesce(p_platform, 'android');
begin
  if v_uid is null then
    raise exception 'not authenticated' using errcode = '28000';
  end if;

  if v_platform not in ('android', 'ios', 'windows', 'linux', 'macos') then
    raise exception 'unsupported platform' using errcode = '22023';
  end if;

  insert into public.devices (id, owner_id, public_label, platform)
  values (p_device_id, v_uid, v_label, v_platform)
  on conflict (id) do update
    set public_label = excluded.public_label
    where public.devices.owner_id = v_uid and public.devices.revoked_at is null;

  if not exists (
    select 1 from public.devices d
    where d.id = p_device_id and d.owner_id = v_uid and d.revoked_at is null
  ) then
    insert into public.audit_events (device_id, actor_id, action, outcome)
    values (p_device_id, v_uid, 'access.denied', 'denied');
    raise exception 'device is not owned by the caller' using errcode = '42501';
  end if;

  -- 32 hex chars = 122 bits of entropy, generated server-side.
  v_token := replace(gen_random_uuid()::text, '-', '');

  insert into public.enrollments (device_id, token_hash, expires_at)
  values (p_device_id, public.hash_token(v_token), v_expires)
  returning public.enrollments.id into v_id;

  insert into public.audit_events (device_id, actor_id, action, outcome)
  values (p_device_id, v_uid, 'enrollment.created', 'success');

  return query select v_id, v_token, v_expires;
end;
$$;

-- The device app calls this after the person explicitly accepts the link.
create or replace function public.accept_enrollment(
  p_enrollment_id uuid,
  p_label text,
  p_platform text default 'android'
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_row public.enrollments%rowtype;
  v_device uuid;
begin
  if v_uid is null then
    raise exception 'not authenticated' using errcode = '28000';
  end if;

  select * into v_row
  from public.enrollments e
  where e.id = p_enrollment_id
  for update;

  if not found then
    raise exception 'invitation not found' using errcode = 'P0002';
  end if;

  if v_row.consumed_at is not null then
    raise exception 'invitation already used' using errcode = '23505';
  end if;

  if v_row.expires_at <= now() then
    raise exception 'invitation expired' using errcode = '22023';
  end if;

  update public.devices d
     set enrolled_at = coalesce(d.enrolled_at, now()),
         public_label = coalesce(nullif(btrim(p_label), ''), d.public_label),
         platform = coalesce(nullif(p_platform, ''), d.platform),
         last_seen_at = now()
   where d.id = v_row.device_id
     and d.owner_id = v_uid
     and d.revoked_at is null
   returning d.id into v_device;

  if v_device is null then
    insert into public.audit_events (device_id, actor_id, action, outcome)
    values (v_row.device_id, v_uid, 'access.denied', 'denied');
    raise exception 'not allowed' using errcode = '42501';
  end if;

  update public.enrollments set consumed_at = now() where id = p_enrollment_id;

  insert into public.audit_events (device_id, actor_id, action, outcome)
  values (v_device, v_uid, 'enrollment.redeemed', 'success');

  return v_device;
end;
$$;

create or replace function public.reject_enrollment(p_enrollment_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_row public.enrollments%rowtype;
begin
  if v_uid is null then
    raise exception 'not authenticated' using errcode = '28000';
  end if;

  select * into v_row
  from public.enrollments e
  where e.id = p_enrollment_id
  for update;

  if not found then
    raise exception 'invitation not found' using errcode = 'P0002';
  end if;

  if v_row.consumed_at is not null then
    raise exception 'invitation already used' using errcode = '23505';
  end if;

  if not exists (
    select 1 from public.devices d
    where d.id = v_row.device_id and d.owner_id = v_uid
  ) then
    raise exception 'not allowed' using errcode = '42501';
  end if;

  update public.enrollments set consumed_at = now() where id = p_enrollment_id;

  insert into public.audit_events (device_id, actor_id, action, outcome)
  values (v_row.device_id, v_uid, 'enrollment.rejected', 'success');
end;
$$;

-- ---------------------------------------------------------------------------
-- device lifecycle
-- ---------------------------------------------------------------------------
create or replace function public.heartbeat_device(p_device_id uuid)
returns timestamptz
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_now timestamptz := now();
begin
  if v_uid is null then
    raise exception 'not authenticated' using errcode = '28000';
  end if;

  update public.devices d
     set last_seen_at = v_now
   where d.id = p_device_id
     and d.owner_id = v_uid
     and d.revoked_at is null
     and d.enrolled_at is not null;

  if not found then
    raise exception 'device unavailable' using errcode = '42501';
  end if;

  return v_now;
end;
$$;

create or replace function public.revoke_device(p_device_id uuid)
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

  update public.devices d
     set revoked_at = now()
   where d.id = p_device_id
     and d.owner_id = v_uid
     and d.revoked_at is null;

  if not found then
    raise exception 'device not found or already revoked' using errcode = 'P0002';
  end if;

  update public.requests r
     set state = 'expired'
   where r.device_id = p_device_id
     and r.state in ('created', 'delivered');

  insert into public.audit_events (device_id, actor_id, action, outcome)
  values (p_device_id, v_uid, 'device.revoked', 'success');
end;
$$;

-- ---------------------------------------------------------------------------
-- requests
-- ---------------------------------------------------------------------------
create or replace function public.create_request(
  p_device_id uuid,
  p_type text,
  p_ttl_seconds integer default 300,
  p_idempotency_key text default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_existing public.requests%rowtype;
  v_id uuid;
  v_ttl integer := least(greatest(coalesce(p_ttl_seconds, 300), 30), 900);
begin
  if v_uid is null then
    raise exception 'not authenticated' using errcode = '28000';
  end if;

  if p_type not in ('screen_share', 'camera_snapshot', 'audio_clip', 'file_pull', 'location_ping') then
    raise exception 'unsupported request type' using errcode = '22023';
  end if;

  perform 1
  from public.devices d
  where d.id = p_device_id
    and d.owner_id = v_uid
    and d.revoked_at is null
    and d.enrolled_at is not null;

  if not found then
    raise exception 'device unavailable' using errcode = '42501';
  end if;

  if p_idempotency_key is not null then
    select * into v_existing
    from public.requests r
    where r.device_id = p_device_id and r.idempotency_key = p_idempotency_key;

    if found then
      return v_existing.id;
    end if;
  end if;

  insert into public.requests (device_id, actor_id, type, state, expires_at, idempotency_key)
  values (
    p_device_id,
    v_uid,
    p_type,
    'created',
    now() + make_interval(secs => v_ttl),
    coalesce(p_idempotency_key, gen_random_uuid()::text)
  )
  returning id into v_id;

  insert into public.request_events (request_id, actor_id, event_type)
  values (v_id, v_uid, 'created');

  insert into public.audit_events (device_id, actor_id, action, outcome)
  values (p_device_id, v_uid, 'request.created', 'success');

  return v_id;
end;
$$;

-- State machine, mirrored from packages/domain/lib/src/request_state_machine.dart
--   created   -> delivered | expired
--   delivered -> accepted | rejected | expired
--   accepted  -> completed | failed
-- Terminal states accept nothing.
create or replace function public.transition_request(
  p_request_id uuid,
  p_event text
)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_req public.requests%rowtype;
  v_now timestamptz := now();
begin
  if v_uid is null then
    raise exception 'not authenticated' using errcode = '28000';
  end if;

  select * into v_req
  from public.requests r
  where r.id = p_request_id
  for update;

  if not found then
    raise exception 'request not found' using errcode = 'P0002';
  end if;

  perform 1
  from public.devices d
  where d.id = v_req.device_id
    and d.owner_id = v_uid
    and d.revoked_at is null;

  if not found then
    insert into public.audit_events (device_id, actor_id, action, outcome)
    values (v_req.device_id, v_uid, 'access.denied', 'denied');
    raise exception 'not allowed' using errcode = '42501';
  end if;

  if p_event not in ('delivered', 'accepted', 'rejected', 'expired', 'completed', 'failed') then
    raise exception 'invalid event' using errcode = '22023';
  end if;

  if not (
       (v_req.state = 'created'   and p_event in ('delivered', 'expired'))
    or (v_req.state = 'delivered' and p_event in ('accepted', 'rejected', 'expired'))
    or (v_req.state = 'accepted'  and p_event in ('completed', 'failed'))
  ) then
    raise exception 'illegal transition % -> %', v_req.state, p_event using errcode = '22023';
  end if;

  -- Expiry is decided by the server clock, never by the client.
  if p_event in ('delivered', 'accepted', 'rejected') and v_now >= v_req.expires_at then
    raise exception 'request expired' using errcode = '22023';
  end if;

  update public.requests set state = p_event where id = p_request_id;

  insert into public.request_events (request_id, actor_id, event_type)
  values (p_request_id, v_uid, p_event);

  insert into public.audit_events (device_id, actor_id, action, outcome)
  values (v_req.device_id, v_uid, 'request.' || p_event, 'success');

  return p_event;
end;
$$;

-- Maintenance helper: expire anything past its TTL. Safe to schedule with pg_cron.
create or replace function public.expire_stale_requests()
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_count integer;
begin
  with expired as (
    update public.requests r
       set state = 'expired'
     where r.state in ('created', 'delivered')
       and r.expires_at <= now()
    returning r.id, r.device_id, r.actor_id
  )
  insert into public.request_events (request_id, actor_id, event_type)
  select e.id, e.actor_id, 'expired' from expired e;

  get diagnostics v_count = row_count;
  return v_count;
end;
$$;

-- ---------------------------------------------------------------------------
-- shared files
-- ---------------------------------------------------------------------------
create or replace function public.register_shared_file(
  p_device_id uuid,
  p_storage_path text,
  p_size bigint,
  p_checksum text,
  p_display_name text default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_id uuid;
begin
  if v_uid is null then
    raise exception 'not authenticated' using errcode = '28000';
  end if;

  perform 1
  from public.devices d
  where d.id = p_device_id
    and d.owner_id = v_uid
    and d.revoked_at is null;

  if not found then
    raise exception 'device unavailable' using errcode = '42501';
  end if;

  if p_storage_path not like p_device_id::text || '/%' then
    raise exception 'storage path must be scoped to the device' using errcode = '22023';
  end if;

  insert into public.shared_files (device_id, owner_id, storage_path, size_bytes, checksum, display_name)
  values (p_device_id, v_uid, p_storage_path, p_size, p_checksum, p_display_name)
  returning id into v_id;

  insert into public.audit_events (device_id, actor_id, action, outcome)
  values (p_device_id, v_uid, 'file.shared', 'success');

  return v_id;
end;
$$;

-- ---------------------------------------------------------------------------
-- execute grants — functions are not callable by anon
-- ---------------------------------------------------------------------------
revoke all on function public.hash_token(text) from public;
revoke all on function public.create_enrollment_invitation(uuid, text, text) from public;
revoke all on function public.accept_enrollment(uuid, text, text) from public;
revoke all on function public.reject_enrollment(uuid) from public;
revoke all on function public.heartbeat_device(uuid) from public;
revoke all on function public.revoke_device(uuid) from public;
revoke all on function public.create_request(uuid, text, integer, text) from public;
revoke all on function public.transition_request(uuid, text) from public;
revoke all on function public.expire_stale_requests() from public;
revoke all on function public.register_shared_file(uuid, text, bigint, text, text) from public;

grant execute on function public.create_enrollment_invitation(uuid, text, text) to authenticated;
grant execute on function public.accept_enrollment(uuid, text, text) to authenticated;
grant execute on function public.reject_enrollment(uuid) to authenticated;
grant execute on function public.heartbeat_device(uuid) to authenticated;
grant execute on function public.revoke_device(uuid) to authenticated;
grant execute on function public.create_request(uuid, text, integer, text) to authenticated;
grant execute on function public.transition_request(uuid, text) to authenticated;
grant execute on function public.register_shared_file(uuid, text, bigint, text, text) to authenticated;
grant execute on function public.expire_stale_requests() to service_role;
