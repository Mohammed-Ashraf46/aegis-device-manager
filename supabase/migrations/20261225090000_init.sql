-- Aegis Device Manager — initial schema
-- Conventions:
--   * Every exposed table has RLS enabled (see the RLS migration).
--   * Clients never supply a role or owner id; owner_id always comes from auth.uid().
--   * There is no generic "command" table: request types are a closed enum-like set.

-- ---------------------------------------------------------------------------
-- profiles
-- ---------------------------------------------------------------------------
create table if not exists public.profiles (
  id uuid primary key references auth.users (id) on delete cascade,
  role text not null default 'owner' check (role in ('owner', 'admin')),
  created_at timestamptz not null default now()
);

-- ---------------------------------------------------------------------------
-- devices
-- ---------------------------------------------------------------------------
create table if not exists public.devices (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references auth.users (id) on delete cascade,
  public_label text not null default 'Unnamed device',
  platform text not null default 'android'
    check (platform in ('android', 'ios', 'windows', 'linux', 'macos')),
  enrolled_at timestamptz,
  revoked_at timestamptz,
  last_seen_at timestamptz,
  created_at timestamptz not null default now(),
  constraint devices_label_length check (char_length(public_label) between 1 and 64)
);

create index if not exists devices_owner_idx on public.devices (owner_id);
create index if not exists devices_owner_active_idx
  on public.devices (owner_id) where revoked_at is null;

-- ---------------------------------------------------------------------------
-- enrollments (pairing invitations). Only the SHA-256 hash of the token is
-- stored; the raw token is returned exactly once to the admin app.
-- ---------------------------------------------------------------------------
create table if not exists public.enrollments (
  id uuid primary key default gen_random_uuid(),
  device_id uuid not null references public.devices (id) on delete cascade,
  token_hash text not null unique,
  expires_at timestamptz not null,
  consumed_at timestamptz,
  created_at timestamptz not null default now()
);

create index if not exists enrollments_device_idx on public.enrollments (device_id);
create index if not exists enrollments_pending_idx
  on public.enrollments (device_id, expires_at) where consumed_at is null;

-- ---------------------------------------------------------------------------
-- support requests
-- ---------------------------------------------------------------------------
create table if not exists public.requests (
  id uuid primary key default gen_random_uuid(),
  device_id uuid not null references public.devices (id) on delete cascade,
  actor_id uuid not null references auth.users (id) on delete cascade,
  type text not null check (type in (
    'screen_share', 'camera_snapshot', 'audio_clip', 'file_pull', 'location_ping'
  )),
  state text not null default 'created' check (state in (
    'created', 'delivered', 'accepted', 'rejected', 'expired', 'completed', 'failed'
  )),
  created_at timestamptz not null default now(),
  expires_at timestamptz not null,
  idempotency_key text not null,
  constraint requests_idempotency unique (device_id, idempotency_key),
  constraint requests_expiry_after_creation check (expires_at > created_at)
);

create index if not exists requests_device_created_idx
  on public.requests (device_id, created_at desc);
create index if not exists requests_open_idx
  on public.requests (device_id, state) where state in ('created', 'delivered', 'accepted');

-- ---------------------------------------------------------------------------
-- request_events — append-only transition log
-- ---------------------------------------------------------------------------
create table if not exists public.request_events (
  id uuid primary key default gen_random_uuid(),
  request_id uuid not null references public.requests (id) on delete cascade,
  actor_id uuid not null references auth.users (id) on delete cascade,
  event_type text not null check (event_type in (
    'created', 'delivered', 'accepted', 'rejected', 'expired', 'completed', 'failed'
  )),
  created_at timestamptz not null default now()
);

create index if not exists request_events_request_idx
  on public.request_events (request_id, created_at);

-- ---------------------------------------------------------------------------
-- shared_files — metadata for objects in the private `shared-files` bucket
-- ---------------------------------------------------------------------------
create table if not exists public.shared_files (
  id uuid primary key default gen_random_uuid(),
  device_id uuid not null references public.devices (id) on delete cascade,
  owner_id uuid not null references auth.users (id) on delete cascade,
  storage_path text not null unique,
  size_bytes bigint not null check (size_bytes >= 0),
  checksum text not null,
  created_at timestamptz not null default now(),
  display_name text,
  constraint shared_files_path_prefix check (storage_path like device_id::text || '/%')
);

create index if not exists shared_files_device_idx
  on public.shared_files (device_id, created_at desc);

-- ---------------------------------------------------------------------------
-- audit_events — append-only
-- ---------------------------------------------------------------------------
create table if not exists public.audit_events (
  id uuid primary key default gen_random_uuid(),
  device_id uuid references public.devices (id) on delete set null,
  actor_id uuid references auth.users (id) on delete set null,
  action text not null,
  outcome text not null check (outcome in ('success', 'denied', 'error')),
  created_at timestamptz not null default now()
);

create index if not exists audit_events_device_created_idx
  on public.audit_events (device_id, created_at desc);
