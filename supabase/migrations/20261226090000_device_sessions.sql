-- Aegis Device Manager — device sessions & hardening
--
-- Problem this migration solves:
--   Both apps authenticate with the same Supabase account (the device owner is
--   the admin). Therefore auth.uid() alone can NOT tell "the administrator
--   created this request" apart from "the person holding the device approved
--   it". With the original transition_request() any admin could call
--   transition_request(id, 'accepted') and bypass device approval.
--
-- Fix:
--   * Enrollment (accept_enrollment_v2) issues a per-device secret token.
--     Only its SHA-256 hash is stored (device_sessions).
--   * Device-side events (delivered / accepted / rejected / completed / failed)
--     require that token through device_transition_request().
--   * The owner/scalar transition_request() can only cancel (expire) a request.
--   * Revoking a device revokes its sessions immediately.
--
-- Also in this migration:
--   * request_events and audit_events are append-only (trigger + revoked DML).
--   * shared files: sha256 checksum format + per-device storage quota.

-- ---------------------------------------------------------------------------
-- device_sessions
-- ---------------------------------------------------------------------------
create table if not exists public.device_sessions (
  id uuid primary key default gen_random_uuid(),
  device_id uuid not null references public.devices (id) on delete cascade,
  token_hash text not null unique,
  created_at timestamptz not null default now(),
  revoked_at timestamptz,
  last_seen_at timestamptz
);

create index if not exists device_sessions_device_idx
  on public.device_sessions (device_id) where revoked_at is null;

alter table public.device_sessions enable row level security;
revoke all on table public.device_sessions from authenticated, anon;

-- ---------------------------------------------------------------------------
-- enroll: issue a device session token (returned exactly once)
-- ---------------------------------------------------------------------------
create or replace function public.accept_enrollment_v2(
  p_enrollment_id uuid,
  p_label text,
  p_platform text default 'android'
)
returns table (device_id uuid, device_token text)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_row public.enrollments%rowtype;
  v_device uuid;
  v_token text;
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

  -- 64 hex chars = 256 bits of entropy, generated server-side.
  v_token := replace(gen_random_uuid()::text, '-', '') || replace(gen_random_uuid()::text, '-', '');

  insert into public.device_sessions (device_id, token_hash)
  values (v_device, public.hash_token(v_token));

  insert into public.audit_events (device_id, actor_id, action, outcome)
  values (v_device, v_uid, 'enrollment.redeemed', 'success');

  return query select v_device, v_token;
end;
$$;

revoke all on function public.accept_enrollment(uuid, text, text) from authenticated;
revoke all on function public.accept_enrollment_v2(uuid, text, text) from public;
grant execute on function public.accept_enrollment_v2(uuid, text, text) to authenticated;

-- ---------------------------------------------------------------------------
-- helper: resolve a device session from a raw token
-- ---------------------------------------------------------------------------
create or replace function public.device_session_device(p_token text)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_device uuid;
begin
  if p_token is null or length(p_token) < 32 then
    return null;
  end if;

  select s.device_id into v_device
  from public.device_sessions s
  join public.devices d on d.id = s.device_id
  where s.token_hash = public.hash_token(p_token)
    and s.revoked_at is null
    and d.revoked_at is null;

  return v_device;
end;
$$;
revoke all on function public.device_session_device(text) from public, authenticated, anon;

-- ---------------------------------------------------------------------------
-- device-side transitions: require a valid, non-revoked device session
-- ---------------------------------------------------------------------------
create or replace function public.device_transition_request(
  p_request_id uuid,
  p_device_token text,
  p_event text
)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_device uuid := public.device_session_device(p_device_token);
  v_req public.requests%rowtype;
  v_now timestamptz := now();
  v_owner uuid;
begin
  select * into v_req
  from public.requests r
  where r.id = p_request_id
  for update;

  if not found then
    raise exception 'request not found' using errcode = 'P0002';
  end if;

  if v_device is null or v_device <> v_req.device_id then
    insert into public.audit_events (device_id, actor_id, action, outcome)
    values (v_req.device_id, null, 'access.denied', 'denied');
    raise exception 'device session not valid for this request' using errcode = '42501';
  end if;

  select d.owner_id into v_owner from public.devices d where d.id = v_device;
  if v_owner is null then
    raise exception 'device unavailable' using errcode = '42501';
  end if;

  if p_event not in ('delivered', 'accepted', 'rejected', 'completed', 'failed') then
    raise exception 'invalid device event' using errcode = '22023';
  end if;

  if not (
       (v_req.state = 'created'   and p_event = 'delivered')
    or (v_req.state = 'delivered' and p_event in ('accepted', 'rejected'))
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
  values (p_request_id, v_owner, p_event);

  insert into public.audit_events (device_id, actor_id, action, outcome)
  values (v_device, v_owner, 'request.' || p_event, 'success');

  update public.device_sessions s
     set last_seen_at = v_now
   where s.token_hash = public.hash_token(p_device_token);

  return p_event;
end;
$$;

revoke all on function public.device_transition_request(uuid, text, text) from public;
grant execute on function public.device_transition_request(uuid, text, text) to authenticated;

-- ---------------------------------------------------------------------------
-- owner/scalar transition: cancellation only (never an approval)
-- ---------------------------------------------------------------------------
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

  -- The owner may only cancel. Approval/rejection belongs to the device and
  -- requires its session token (device_transition_request).
  if p_event <> 'expired' then
    raise exception 'only the device can record %', p_event using errcode = '42501';
  end if;

  if v_req.state not in ('created', 'delivered') then
    raise exception 'illegal transition % -> expired', v_req.state using errcode = '22023';
  end if;

  update public.requests set state = 'expired' where id = p_request_id;

  insert into public.request_events (request_id, actor_id, event_type)
  values (p_request_id, v_uid, 'expired');

  insert into public.audit_events (device_id, actor_id, action, outcome)
  values (v_req.device_id, v_uid, 'request.expired', 'success');

  return 'expired';
end;
$$;

-- ---------------------------------------------------------------------------
-- heartbeat from the device itself (token-bound)
-- ---------------------------------------------------------------------------
create or replace function public.heartbeat_device_token(
  p_device_id uuid,
  p_device_token text
)
returns timestamptz
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_device uuid := public.device_session_device(p_device_token);
  v_now timestamptz := now();
begin
  if v_device is null or v_device <> p_device_id then
    raise exception 'device session not valid' using errcode = '42501';
  end if;

  update public.devices d
     set last_seen_at = v_now
   where d.id = p_device_id
     and d.revoked_at is null
     and d.enrolled_at is not null;

  if not found then
    raise exception 'device unavailable' using errcode = '42501';
  end if;

  update public.device_sessions s
     set last_seen_at = v_now
   where s.token_hash = public.hash_token(p_device_token);

  return v_now;
end;
$$;

revoke all on function public.heartbeat_device_token(uuid, text) from public;
grant execute on function public.heartbeat_device_token(uuid, text) to authenticated;

-- ---------------------------------------------------------------------------
-- revoke_device: also kill every device session
-- ---------------------------------------------------------------------------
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

  update public.device_sessions s
     set revoked_at = now()
   where s.device_id = p_device_id and s.revoked_at is null;

  update public.requests r
     set state = 'expired'
   where r.device_id = p_device_id
     and r.state in ('created', 'delivered');

  insert into public.audit_events (device_id, actor_id, action, outcome)
  values (p_device_id, v_uid, 'device.revoked', 'success');
end;
$$;

-- ---------------------------------------------------------------------------
-- append-only: request_events + audit_events
-- ---------------------------------------------------------------------------
create or replace function public.forbid_mutation()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  raise exception '% is append-only', tg_table_name using errcode = '42501';
end;
$$;

drop trigger if exists request_events_append_only on public.request_events;
create trigger request_events_append_only
  before update or delete on public.request_events
  for each row execute function public.forbid_mutation();

drop trigger if exists audit_events_append_only on public.audit_events;
create trigger audit_events_append_only
  before update or delete on public.audit_events
  for each row execute function public.forbid_mutation();

revoke update, delete on public.request_events from authenticated, anon;
revoke update, delete on public.audit_events from authenticated, anon;

-- ---------------------------------------------------------------------------
-- shared files: checksum convention + per-device quota (server side)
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
  v_used bigint;
  -- 500 MB per device
  c_quota constant bigint := 524288000;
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

  -- Checksum convention: lowercase hex SHA-256 of the plaintext object.
  if p_checksum is null or p_checksum !~ '^[0-9a-f]{64}$' then
    raise exception 'checksum must be a lowercase hex sha256 digest' using errcode = '22023';
  end if;

  if p_size is null or p_size < 0 then
    raise exception 'invalid file size' using errcode = '22023';
  end if;

  select coalesce(sum(sf.size_bytes), 0)
    into v_used
  from public.shared_files sf
  where sf.device_id = p_device_id;

  if v_used + p_size > c_quota then
    insert into public.audit_events (device_id, actor_id, action, outcome)
    values (p_device_id, v_uid, 'file.quota_exceeded', 'denied');
    raise exception 'storage quota exceeded' using errcode = '54000';
  end if;

  insert into public.shared_files (device_id, owner_id, storage_path, size_bytes, checksum, display_name)
  values (p_device_id, v_uid, p_storage_path, p_size, p_checksum, p_display_name)
  returning id into v_id;

  insert into public.audit_events (device_id, actor_id, action, outcome)
  values (p_device_id, v_uid, 'file.shared', 'success');

  return v_id;
end;
$$;

revoke all on function public.register_shared_file(uuid, text, bigint, text, text) from public;
grant execute on function public.register_shared_file(uuid, text, bigint, text, text) to authenticated;
