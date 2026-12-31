-- Aegis Device Manager — Row Level Security
-- Every exposed table is locked down: a signed-in user can only read rows
-- that belong to devices they own. Writes go through the SECURITY DEFINER
-- functions in 20261225090100_functions.sql.

alter table public.profiles       enable row level security;
alter table public.devices        enable row level security;
alter table public.enrollments    enable row level security;
alter table public.requests       enable row level security;
alter table public.request_events enable row level security;
alter table public.shared_files   enable row level security;
alter table public.audit_events   enable row level security;

-- ---------------------------------------------------------------------------
-- profiles: read your own row only
-- ---------------------------------------------------------------------------
drop policy if exists profiles_select_own on public.profiles;
create policy profiles_select_own on public.profiles
  for select to authenticated
  using (id = auth.uid());

-- ---------------------------------------------------------------------------
-- devices: read your own devices only
-- ---------------------------------------------------------------------------
drop policy if exists devices_select_own on public.devices;
create policy devices_select_own on public.devices
  for select to authenticated
  using (owner_id = auth.uid());

-- ---------------------------------------------------------------------------
-- enrollments: visible through the owning device
-- ---------------------------------------------------------------------------
drop policy if exists enrollments_select_own on public.enrollments;
create policy enrollments_select_own on public.enrollments
  for select to authenticated
  using (
    exists (
      select 1 from public.devices d
      where d.id = enrollments.device_id and d.owner_id = auth.uid()
    )
  );

-- ---------------------------------------------------------------------------
-- requests: visible through the owning device
-- ---------------------------------------------------------------------------
drop policy if exists requests_select_own on public.requests;
create policy requests_select_own on public.requests
  for select to authenticated
  using (
    exists (
      select 1 from public.devices d
      where d.id = requests.device_id and d.owner_id = auth.uid()
    )
  );

-- ---------------------------------------------------------------------------
-- request_events: visible when the parent request is visible
-- ---------------------------------------------------------------------------
drop policy if exists request_events_select_own on public.request_events;
create policy request_events_select_own on public.request_events
  for select to authenticated
  using (
    exists (
      select 1
      from public.requests r
      join public.devices d on d.id = r.device_id
      where r.id = request_events.request_id and d.owner_id = auth.uid()
    )
  );

-- ---------------------------------------------------------------------------
-- shared_files: read and delete your own rows; inserts come from the RPC
-- ---------------------------------------------------------------------------
drop policy if exists shared_files_select_own on public.shared_files;
create policy shared_files_select_own on public.shared_files
  for select to authenticated
  using (owner_id = auth.uid());

drop policy if exists shared_files_delete_own on public.shared_files;
create policy shared_files_delete_own on public.shared_files
  for delete to authenticated
  using (owner_id = auth.uid());

-- ---------------------------------------------------------------------------
-- audit_events: read events for your own devices
-- ---------------------------------------------------------------------------
drop policy if exists audit_events_select_own on public.audit_events;
create policy audit_events_select_own on public.audit_events
  for select to authenticated
  using (
    exists (
      select 1 from public.devices d
      where d.id = audit_events.device_id and d.owner_id = auth.uid()
    )
  );
