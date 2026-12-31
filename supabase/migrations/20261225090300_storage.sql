-- Aegis Device Manager — Storage bucket and policies
-- The bucket is private; every object lives under "<device_id>/…" and is only
-- reachable by the device owner. Downloads go through short-lived signed URLs.

insert into storage.buckets (id, name, public, file_size_limit)
values ('shared-files', 'shared-files', false, 104857600)
on conflict (id) do update
  set public = false,
      file_size_limit = 104857600;

-- Read: only rows that exist in shared_files and belong to the caller.
drop policy if exists "shared-files: owner read" on storage.objects;
create policy "shared-files: owner read" on storage.objects
  for select to authenticated
  using (
    bucket_id = 'shared-files'
    and exists (
      select 1 from public.shared_files sf
      where sf.storage_path = storage.objects.name
        and sf.owner_id = auth.uid()
    )
  );

-- Upload: path must start with a device id owned by the caller, and that
-- device must not be revoked.
drop policy if exists "shared-files: owner upload" on storage.objects;
create policy "shared-files: owner upload" on storage.objects
  for insert to authenticated
  with check (
    bucket_id = 'shared-files'
    and exists (
      select 1 from public.devices d
      where d.owner_id = auth.uid()
        and d.revoked_at is null
        and storage.objects.name like d.id::text || '/%'
    )
  );

-- Delete: only objects that are registered and owned by the caller.
drop policy if exists "shared-files: owner delete" on storage.objects;
create policy "shared-files: owner delete" on storage.objects
  for delete to authenticated
  using (
    bucket_id = 'shared-files'
    and exists (
      select 1 from public.shared_files sf
      where sf.storage_path = storage.objects.name
        and sf.owner_id = auth.uid()
    )
  );

-- No update policy on purpose: objects are immutable; upload a new file instead.
