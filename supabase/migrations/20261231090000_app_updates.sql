-- Aegis Device Manager — OTA app updates metadata & public bucket
--
-- Enables in-app update notifications and APK/IPA/OTA delivery for Aegis Admin.
-- Reads are allowed via get_latest_app_release() for authenticated/anon clients;
-- publishing releases is restricted to service_role (SQL Editor or CI).

create table if not exists public.app_releases (
  id uuid primary key default gen_random_uuid(),
  app_id text not null check (app_id in ('admin_app')),
  platform text not null check (platform in ('android', 'ios')),
  version_name text not null,
  build_number integer not null check (build_number > 0),
  download_url text not null,
  release_notes text not null default '',
  mandatory boolean not null default false,
  file_size_bytes bigint check (file_size_bytes is null or file_size_bytes >= 0),
  sha256 text check (sha256 is null or sha256 ~ '^[0-9a-f]{64}$'),
  created_at timestamptz not null default now(),
  constraint app_releases_unique unique (app_id, platform, build_number)
);

create index if not exists app_releases_lookup_idx
  on public.app_releases (app_id, platform, build_number desc, created_at desc);

alter table public.app_releases enable row level security;
revoke all on table public.app_releases from authenticated, anon;

drop policy if exists app_releases_select_all on public.app_releases;
create policy app_releases_select_all on public.app_releases
  for select to authenticated, anon
  using (true);

grant select on public.app_releases to authenticated, anon;

create or replace function public.get_latest_app_release(
  p_app_id text default 'admin_app',
  p_platform text default 'android'
)
returns setof public.app_releases
language sql
security definer
set search_path = ''
as $$
  select r.*
  from public.app_releases r
  where r.app_id = lower(btrim(coalesce(p_app_id, 'admin_app')))
    and r.platform = lower(btrim(coalesce(p_platform, 'android')))
  order by r.build_number desc, r.created_at desc
  limit 1;
$$;

revoke all on function public.get_latest_app_release(text, text) from public;
grant execute on function public.get_latest_app_release(text, text) to authenticated, anon;

-- Optional Storage bucket for hosting admin update binaries directly in Supabase.
insert into storage.buckets (id, name, public, file_size_limit)
values ('app-updates', 'app-updates', true, 157286400)
on conflict (id) do update
  set public = true,
      file_size_limit = 157286400;
