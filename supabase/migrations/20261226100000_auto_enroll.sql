-- Aegis Device Manager — auto-enrollment (no QR, no pairing step)
--
-- Flow:
--   1. The admin app calls ensure_workspace() once → gets an 8-character
--      enrollment code (shown in the Devices screen).
--   2. The code is baked into the device APK at build time
--      (--dart-define=ENROLL_CODE=XXXXXXXX).
--   3. As soon as the first-run permissions screen is completed, the device
--      app calls auto_enroll(code, label, platform, info). The device row is
--      created under the workspace owner and appears in the admin app at once.
--   4. At most `max_devices` (default 10) active devices per workspace.
--      Revoked devices do not count towards the limit.
--
-- The device app has no Supabase account: every device-side call is
-- authorised by the per-device session token issued by auto_enroll(). Those
-- functions are therefore executable by `anon` as well; each resolves the
-- token through device_session_device() and never trusts a client device id.

-- ---------------------------------------------------------------------------
-- workspaces: one per admin account, holds the shared enrollment code
-- ---------------------------------------------------------------------------
create table if not exists public.workspaces (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null unique references auth.users (id) on delete cascade,
  enroll_code text not null unique,
  max_devices integer not null default 10 check (max_devices between 1 and 50),
  created_at timestamptz not null default now(),
  constraint workspaces_code_format check (enroll_code ~ '^[A-Z0-9]{8}$')
);

alter table public.workspaces enable row level security;
revoke all on table public.workspaces from authenticated, anon;

-- ---------------------------------------------------------------------------
-- devices: structured device info (model, android version, battery, …)
-- ---------------------------------------------------------------------------
alter table public.devices
  add column if not exists device_info jsonb not null default '{}'::jsonb;

-- ---------------------------------------------------------------------------
-- code generator — 8 chars from a 32-symbol alphabet (40 bits, no 0/O/1/I)
-- ---------------------------------------------------------------------------
create or replace function public.generate_enroll_code()
returns text
language plpgsql
volatile
set search_path = ''
as $$
declare
  c_alphabet constant text := 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
  v_code text := '';
  i integer;
begin
  for i in 1..8 loop
    v_code := v_code || substr(c_alphabet, (floor(random() * length(c_alphabet)) + 1)::int, 1);
  end loop;
  return v_code;
end;
$$;

-- ---------------------------------------------------------------------------
-- ensure_workspace: admin app calls this after sign-in. Idempotent.
-- ---------------------------------------------------------------------------
create or replace function public.ensure_workspace(p_code text default null)
returns table (enroll_code text, max_devices integer, device_count integer)
language plpgsql
security definer
set search_path = ''
as $$
#variable_conflict use_column
declare
  v_uid uuid := auth.uid();
  v_owner uuid;
  v_code text;
  v_want text := upper(btrim(coalesce(p_code, '')));
  v_max integer;
  v_count integer;
  v_tries integer := 0;
begin
  if v_uid is null then
    raise exception 'not authenticated' using errcode = '28000';
  end if;

  select w.owner_id, w.enroll_code, w.max_devices
    into v_owner, v_code, v_max
  from public.workspaces w
  where w.owner_id = v_uid;

  if v_owner is null then
    v_max := 10;

    if v_want <> '' then
      -- The admin app can claim the code baked into the APKs at build time.
      if v_want !~ '^[A-Z0-9]{8}$' then
        raise exception 'invalid enrollment code format' using errcode = '22023';
      end if;
      begin
        insert into public.workspaces (owner_id, enroll_code)
        values (v_uid, v_want);
        v_code := v_want;
      exception when unique_violation then
        raise exception 'enrollment code already in use' using errcode = '23505';
      end;
    else
      loop
        v_tries := v_tries + 1;
        v_code := public.generate_enroll_code();
        begin
          insert into public.workspaces (owner_id, enroll_code)
          values (v_uid, v_code);
          exit;
        exception when unique_violation then
          if v_tries >= 10 then
            raise exception 'could not allocate an enrollment code';
          end if;
        end;
      end loop;
    end if;
  end if;

  select count(*)::integer into v_count
  from public.devices d
  where d.owner_id = v_uid and d.revoked_at is null;

  return query select v_code, v_max, v_count;
end;
$$;

-- ---------------------------------------------------------------------------
-- rotate_workspace_code: invalidate the old code (existing devices stay)
-- ---------------------------------------------------------------------------
create or replace function public.rotate_workspace_code()
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_code text;
  v_tries integer := 0;
begin
  if v_uid is null then
    raise exception 'not authenticated' using errcode = '28000';
  end if;

  loop
    v_tries := v_tries + 1;
    v_code := public.generate_enroll_code();
    begin
      update public.workspaces w
         set enroll_code = v_code
       where w.owner_id = v_uid;
      if not found then
        raise exception 'workspace not found' using errcode = 'P0002';
      end if;
      exit;
    exception when unique_violation then
      if v_tries >= 10 then
        raise exception 'could not allocate an enrollment code';
      end if;
    end;
  end loop;

  return v_code;
end;
$$;

-- ---------------------------------------------------------------------------
-- auto_enroll: called by the device app with the shared workspace code.
-- Returns the device id and its per-device session token (shown once).
-- ---------------------------------------------------------------------------
create or replace function public.auto_enroll(
  p_code text,
  p_label text default 'Android device',
  p_platform text default 'android',
  p_info jsonb default null
)
returns table (device_id uuid, device_token text)
language plpgsql
security definer
set search_path = ''
as $$
#variable_conflict use_column
declare
  v_code text := upper(btrim(coalesce(p_code, '')));
  v_owner uuid;
  v_max integer;
  v_count integer;
  v_device uuid;
  v_token text;
  v_label text := coalesce(nullif(btrim(p_label), ''), 'Android device');
  v_platform text := coalesce(nullif(btrim(p_platform), ''), 'android');
begin
  if v_code = '' then
    raise exception 'enrollment code required' using errcode = '22023';
  end if;

  select w.owner_id, w.max_devices
    into v_owner, v_max
  from public.workspaces w
  where w.enroll_code = v_code;

  if v_owner is null then
    insert into public.audit_events (device_id, actor_id, action, outcome)
    values (null, null, 'enrollment.bad_code', 'denied');
    raise exception 'invalid enrollment code' using errcode = 'P0002';
  end if;

  if v_platform not in ('android', 'ios', 'windows', 'linux', 'macos') then
    raise exception 'unsupported platform' using errcode = '22023';
  end if;

  select count(*)::integer into v_count
  from public.devices d
  where d.owner_id = v_owner and d.revoked_at is null;

  if v_count >= v_max then
    insert into public.audit_events (device_id, actor_id, action, outcome)
    values (null, v_owner, 'enrollment.limit_reached', 'denied');
    raise exception 'device limit reached' using errcode = '54000';
  end if;

  insert into public.devices (owner_id, public_label, platform, enrolled_at, last_seen_at, device_info)
  values (v_owner, left(v_label, 64), v_platform, now(), now(), coalesce(p_info, '{}'::jsonb))
  returning public.devices.id into v_device;

  -- 64 hex chars = 256 bits of entropy, generated server-side.
  v_token := replace(gen_random_uuid()::text, '-', '') || replace(gen_random_uuid()::text, '-', '');

  insert into public.device_sessions (device_id, token_hash)
  values (v_device, public.hash_token(v_token));

  insert into public.audit_events (device_id, actor_id, action, outcome)
  values (v_device, v_owner, 'device.auto_enrolled', 'success');

  return query select v_device, v_token;
end;
$$;

-- ---------------------------------------------------------------------------
-- token-only device accessors (device app has no auth session)
-- ---------------------------------------------------------------------------
create or replace function public.device_self(p_device_token text)
returns setof public.devices
language sql
security definer
set search_path = ''
as $$
  select d.*
  from public.devices d
  where d.id = public.device_session_device(p_device_token);
$$;

create or replace function public.device_list_requests(p_device_token text)
returns setof public.requests
language sql
security definer
set search_path = ''
as $$
  select r.*
  from public.requests r
  where r.device_id = public.device_session_device(p_device_token)
  order by r.created_at desc
  limit 50;
$$;

create or replace function public.device_list_shared_files(p_device_token text)
returns setof public.shared_files
language sql
security definer
set search_path = ''
as $$
  select f.*
  from public.shared_files f
  where f.device_id = public.device_session_device(p_device_token)
  order by f.created_at desc
  limit 100;
$$;

create or replace function public.device_list_audit(p_device_token text)
returns setof public.audit_events
language sql
security definer
set search_path = ''
as $$
  select a.*
  from public.audit_events a
  where a.device_id = public.device_session_device(p_device_token)
  order by a.created_at desc
  limit 100;
$$;

create or replace function public.device_update_info(
  p_device_token text,
  p_info jsonb,
  p_label text default null
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_device uuid := public.device_session_device(p_device_token);
begin
  if v_device is null then
    raise exception 'device session not valid' using errcode = '42501';
  end if;

  update public.devices d
     set device_info = coalesce(p_info, d.device_info),
         public_label = coalesce(nullif(btrim(p_label), ''), d.public_label),
         last_seen_at = now()
   where d.id = v_device
     and d.revoked_at is null;

  if not found then
    raise exception 'device unavailable' using errcode = '42501';
  end if;
end;
$$;

-- ---------------------------------------------------------------------------
-- grants
-- ---------------------------------------------------------------------------
revoke all on function public.generate_enroll_code() from public;
revoke all on function public.ensure_workspace(text) from public;
revoke all on function public.rotate_workspace_code() from public;
revoke all on function public.auto_enroll(text, text, text, jsonb) from public;
revoke all on function public.device_self(text) from public;
revoke all on function public.device_list_requests(text) from public;
revoke all on function public.device_list_shared_files(text) from public;
revoke all on function public.device_list_audit(text) from public;
revoke all on function public.device_update_info(text, jsonb, text) from public;

grant execute on function public.ensure_workspace(text) to authenticated;
grant execute on function public.rotate_workspace_code() to authenticated;

grant execute on function public.auto_enroll(text, text, text, jsonb) to anon, authenticated;
grant execute on function public.device_self(text) to anon, authenticated;
grant execute on function public.device_list_requests(text) to anon, authenticated;
grant execute on function public.device_list_shared_files(text) to anon, authenticated;
grant execute on function public.device_list_audit(text) to anon, authenticated;
grant execute on function public.device_update_info(text, jsonb, text) to anon, authenticated;

-- existing token-bound RPCs: the device app calls them without a Supabase
-- account, so allow the anon role as well
grant execute on function public.heartbeat_device_token(uuid, text) to anon;
grant execute on function public.device_transition_request(uuid, text, text) to anon;
