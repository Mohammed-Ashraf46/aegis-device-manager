-- Aegis Device Manager — authorization & state machine tests
-- Run with:  scripts/run_sql_tests.sh
--
-- The whole file runs as the `authenticated` role after fixtures are created,
-- so every SELECT below is evaluated with RLS enabled — exactly like a client.

\set ON_ERROR_STOP on

-- ---------------------------------------------------------------------------
-- fixtures (as the migration owner / superuser)
-- ---------------------------------------------------------------------------
insert into auth.users (id, email) values
  ('11111111-1111-1111-1111-111111111111', 'owner-a@example.test'),
  ('22222222-2222-2222-2222-222222222222', 'owner-b@example.test')
on conflict (id) do nothing;

grant usage on schema public to authenticated;

-- ---------------------------------------------------------------------------
-- 1. enrollment: cross-tenant invitation denied, owner can create
-- ---------------------------------------------------------------------------
set role authenticated;
select set_config('request.jwt.claims', '{"sub":"11111111-1111-1111-1111-111111111111"}', false);

do $$
declare
  v_device uuid := 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa';
  v_row record;
begin
  select * into v_row from public.create_enrollment_invitation(v_device, 'Pixel 9', 'android');
  if v_row.token is null or length(v_row.token) <> 32 then
    raise exception 'FAIL 1a: expected a 32-char token, got %', v_row.token;
  end if;
  if v_row.id is null then
    raise exception 'FAIL 1b: invitation id missing';
  end if;
  -- only the hash is stored
  if (select count(*) from public.enrollments e where e.id = v_row.id and e.token_hash <> v_row.token) <> 1 then
    raise exception 'FAIL 1c: token hash not stored';
  end if;
end $$;

select set_config('request.jwt.claims', '{"sub":"22222222-2222-2222-2222-222222222222"}', false);

do $$
declare
  v_device uuid := 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa';
begin
  begin
    perform * from public.create_enrollment_invitation(v_device, 'Hijack', 'android');
    raise exception 'FAIL 2: user B was able to create an invitation for user A''s device';
  exception when insufficient_privilege then
    null; -- expected
  end;
end $$;

-- ---------------------------------------------------------------------------
-- 2. RLS: user B sees none of user A's rows
-- ---------------------------------------------------------------------------
do $$
begin
  if (select count(*) from public.devices) <> 0 then
    raise exception 'FAIL 3a: user B can see devices';
  end if;
  if (select count(*) from public.enrollments) <> 0 then
    raise exception 'FAIL 3b: user B can see enrollments';
  end if;
  if (select count(*) from public.audit_events) <> 0 then
    raise exception 'FAIL 3c: user B can see audit events';
  end if;
end $$;

-- ---------------------------------------------------------------------------
-- 3. accept enrollment: only the owner device, only once; issues device token
-- ---------------------------------------------------------------------------
select set_config('request.jwt.claims', '{"sub":"11111111-1111-1111-1111-111111111111"}', false);

do $$
declare
  v_device uuid := 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa';
  v_enrollment uuid;
  v_consumed timestamptz;
  v_row record;
begin
  select e.id into v_enrollment
  from public.enrollments e
  where e.device_id = v_device and e.consumed_at is null
  limit 1;

  if v_enrollment is null then
    raise exception 'FAIL 4a: no pending invitation visible to the owner';
  end if;

  select * into v_row from public.accept_enrollment_v2(v_enrollment, 'Pixel 9', 'android');

  if v_row.device_id is null or v_row.device_token is null or length(v_row.device_token) < 64 then
    raise exception 'FAIL 4b: enrollment did not return a device session token';
  end if;

  -- the token is a secret: clients cannot read the device_sessions table at all
  begin
    perform count(*) from public.device_sessions s;
    raise exception 'FAIL 4c: device sessions must not be readable by clients';
  exception when insufficient_privilege then
    null; -- expected
  end;

  perform set_config('test.device_token', v_row.device_token, false);

  select e.consumed_at into v_consumed from public.enrollments e where e.id = v_enrollment;
  if v_consumed is null then
    raise exception 'FAIL 4d: invitation was not consumed';
  end if;

  if (select d.enrolled_at is null from public.devices d where d.id = v_device) then
    raise exception 'FAIL 4e: device not marked enrolled';
  end if;

  -- replay
  begin
    perform * from public.accept_enrollment_v2(v_enrollment, 'Pixel 9', 'android');
    raise exception 'FAIL 4f: replayed invitation accepted';
  exception when unique_violation then
    null; -- expected
  end;

  -- the legacy enrollment function is no longer callable by clients
  begin
    perform public.accept_enrollment(v_enrollment, 'Pixel 9', 'android');
    raise exception 'FAIL 4g: legacy accept_enrollment is still callable';
  exception when insufficient_privilege then
    null; -- expected
  end;
end $$;

-- ---------------------------------------------------------------------------
-- 4. cross-tenant request creation denied
-- ---------------------------------------------------------------------------
select set_config('request.jwt.claims', '{"sub":"22222222-2222-2222-2222-222222222222"}', false);

do $$
declare
  v_device uuid := 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa';
begin
  begin
    perform public.create_request(v_device, 'screen_share', 300, 'b-attempt');
    raise exception 'FAIL 5: user B created a request on user A''s device';
  exception when insufficient_privilege then
    null;
  end;
end $$;

-- ---------------------------------------------------------------------------
-- 5. request lifecycle — approval requires the device session, never the owner
-- ---------------------------------------------------------------------------
select set_config('request.jwt.claims', '{"sub":"11111111-1111-1111-1111-111111111111"}', false);

do $$
declare
  v_device uuid := 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa';
  v_request uuid;
  v_again uuid;
  v_token text := current_setting('test.device_token', true);
begin
  v_request := public.create_request(v_device, 'screen_share', 300, 'a-key-1');
  v_again := public.create_request(v_device, 'screen_share', 300, 'a-key-1');

  if v_request <> v_again then
    raise exception 'FAIL 6a: idempotency key did not dedupe';
  end if;

  -- CRITICAL: the admin/owner account must NOT be able to approve its own request
  begin
    perform public.transition_request(v_request, 'accepted');
    raise exception 'FAIL 6b: owner account accepted its own request (approval bypass)';
  exception when insufficient_privilege then
    null;
  end;

  -- ... nor mark it delivered/completed
  begin
    perform public.transition_request(v_request, 'delivered');
    raise exception 'FAIL 6c: owner account delivered its own request';
  exception when insufficient_privilege then
    null;
  end;

  -- a wrong device token is rejected
  begin
    perform public.device_transition_request(
      v_request, 'ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff', 'delivered');
    raise exception 'FAIL 6d: a bogus device token was accepted';
  exception when insufficient_privilege then
    null;
  end;

  -- illegal jump: created -> completed (with a valid device token)
  begin
    perform public.device_transition_request(v_request, v_token, 'completed');
    raise exception 'FAIL 6e: created -> completed was allowed';
  exception when invalid_parameter_value then
    null;
  end;

  -- consent path, driven by the device session
  perform public.device_transition_request(v_request, v_token, 'delivered');
  perform public.device_transition_request(v_request, v_token, 'accepted');
  perform public.device_transition_request(v_request, v_token, 'completed');

  if (select r.state from public.requests r where r.id = v_request) <> 'completed' then
    raise exception 'FAIL 6f: request did not reach completed';
  end if;

  -- terminal states accept nothing
  begin
    perform public.device_transition_request(v_request, v_token, 'accepted');
    raise exception 'FAIL 6g: completed request accepted another transition';
  exception when invalid_parameter_value then
    null;
  end;

  -- only three events were recorded after the initial one (delivered/accepted/completed)
  if (select count(*) from public.request_events e where e.request_id = v_request) <> 4 then
    raise exception 'FAIL 6h: unexpected number of request events';
  end if;
end $$;

-- ---------------------------------------------------------------------------
-- 6. owner may only cancel (expire), and expiry is enforced server-side
-- ---------------------------------------------------------------------------
do $$
declare
  v_device uuid := 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa';
  v_request uuid;
  v_token text := current_setting('test.device_token', true);
begin
  v_request := public.create_request(v_device, 'camera_snapshot', 30, 'a-key-expiring');
  perform public.device_transition_request(v_request, v_token, 'delivered');

  reset role;
  update public.requests
     set created_at = now() - interval '10 minutes',
         expires_at = now() - interval '1 minute'
   where id = v_request;
  set role authenticated;

  begin
    perform public.device_transition_request(v_request, v_token, 'accepted');
    raise exception 'FAIL 7a: an expired request was accepted';
  exception when invalid_parameter_value then
    null;
  end;

  -- owner cancellation is allowed and is the only owner-side transition
  perform public.transition_request(v_request, 'expired');
  if (select r.state from public.requests r where r.id = v_request) <> 'expired' then
    raise exception 'FAIL 7b: owner could not cancel a pending request';
  end if;
end $$;

-- ---------------------------------------------------------------------------
-- 7. append-only audit / request events
-- ---------------------------------------------------------------------------
do $$
begin
  begin
    update public.audit_events set outcome = 'error';
    raise exception 'FAIL 8a: audit_events can be mutated';
  exception when insufficient_privilege then
    null;
  end;

  begin
    delete from public.audit_events;
    raise exception 'FAIL 8b: audit_events can be deleted';
  exception when insufficient_privilege then
    null;
  end;

  begin
    update public.request_events set event_type = 'failed';
    raise exception 'FAIL 8c: request_events can be mutated';
  exception when insufficient_privilege then
    null;
  end;
end $$;

-- ---------------------------------------------------------------------------
-- 8. revoked device: no new requests, and its device sessions stop working
-- ---------------------------------------------------------------------------
do $$
declare
  v_device uuid := 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa';
  v_token text := current_setting('test.device_token', true);
  v_request uuid;
begin
  v_request := public.create_request(v_device, 'file_pull', 300, 'a-key-before-revoke');
  perform public.device_transition_request(v_request, v_token, 'delivered');

  perform public.revoke_device(v_device);

  -- an already-valid token must stop working immediately
  begin
    perform public.device_transition_request(v_request, v_token, 'accepted');
    raise exception 'FAIL 9a: revoked device session was still accepted';
  exception when insufficient_privilege then
    null;
  end;

  begin
    perform public.heartbeat_device_token(v_device, v_token);
    raise exception 'FAIL 9b: revoked device session still heartbeats';
  exception when insufficient_privilege then
    null;
  end;

  begin
    perform public.create_request(v_device, 'file_pull', 300, 'a-key-after-revoke');
    raise exception 'FAIL 9c: revoked device accepted a new request';
  exception when insufficient_privilege then
    null;
  end;
end $$;

-- ---------------------------------------------------------------------------
-- 9. shared files: scoped path, sha256 checksum convention, quota
-- ---------------------------------------------------------------------------
do $$
declare
  v_device uuid := 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb';
  v_enrollment uuid;
  v_row record;
  v_ok constant text := 'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855';
begin
  perform * from public.create_enrollment_invitation(v_device, 'Second device', 'android');
  select e.id into v_enrollment
  from public.enrollments e
  where e.device_id = v_device and e.consumed_at is null
  limit 1;

  select * into v_row from public.accept_enrollment_v2(v_enrollment, 'Second device', 'android');
  perform set_config('test.device_token_2', v_row.device_token, false);

  perform public.register_shared_file(v_device, v_device::text || '/ok.bin', 10, v_ok, 'ok.bin');

  -- path outside the device scope
  begin
    perform public.register_shared_file(v_device, 'someone-else/ok.bin', 10, v_ok, 'ok.bin');
    raise exception 'FAIL 10a: storage path outside the device scope was accepted';
  exception when invalid_parameter_value then
    null;
  end;

  -- checksum must be a lowercase hex sha256
  begin
    perform public.register_shared_file(v_device, v_device::text || '/bad.bin', 10, 'abc', 'bad.bin');
    raise exception 'FAIL 10b: non-sha256 checksum was accepted';
  exception when invalid_parameter_value then
    null;
  end;

  -- quota: 500 MB per device
  begin
    perform public.register_shared_file(
      v_device, v_device::text || '/huge.bin', 600000000, v_ok, 'huge.bin');
    raise exception 'FAIL 10c: storage quota was not enforced';
  exception when program_limit_exceeded then
    null;
  end;
end $$;

-- ---------------------------------------------------------------------------
-- 10. storage policies: cross-tenant upload denied, owner upload allowed
-- ---------------------------------------------------------------------------
do $$
declare
  v_device uuid := 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb';
begin
  insert into storage.objects (bucket_id, name) values ('shared-files', v_device::text || '/ok.bin');

  if (select count(*) from storage.objects where name like v_device::text || '/%') <> 1 then
    raise exception 'FAIL 11a: owner could not upload to their own device prefix';
  end if;

  -- an unrelated prefix is rejected by the policy
  begin
    insert into storage.objects (bucket_id, name) values ('shared-files', 'some-other-device/file.bin');
    raise exception 'FAIL 11b: upload outside the owned device prefix was allowed';
  exception when insufficient_privilege then
    null;
  end;
end $$;

select set_config('request.jwt.claims', '{"sub":"22222222-2222-2222-2222-222222222222"}', false);

do $$
begin
  if (select count(*) from storage.objects) <> 0 then
    raise exception 'FAIL 12: user B can see user A''s storage objects';
  end if;
end $$;

-- ---------------------------------------------------------------------------
-- 13. workspace + auto-enrollment (no QR): code ownership, idempotency,
--     token-only device RPCs, 10-device limit, code rotation, revocation.
--
-- State at this point: owner A already has 1 active device (bbbb…) and 1
-- revoked device (aaaa…). Owner B has no workspace yet.
-- ---------------------------------------------------------------------------
select set_config('request.jwt.claims', '{"sub":"11111111-1111-1111-1111-111111111111"}', false);

do $$
declare
  v_row record;
begin
  -- claiming the code baked into the APKs
  select * into v_row from public.ensure_workspace('TESTCODE');
  if v_row.enroll_code <> 'TESTCODE' then
    raise exception 'FAIL 13a: expected TESTCODE, got %', v_row.enroll_code;
  end if;
  if v_row.max_devices <> 10 then
    raise exception 'FAIL 13b: expected max_devices 10, got %', v_row.max_devices;
  end if;
  if v_row.device_count <> 1 then
    raise exception 'FAIL 13c: expected 1 active device, got %', v_row.device_count;
  end if;

  -- idempotent: a second call never changes the code
  select * into v_row from public.ensure_workspace('OTHERC0D');
  if v_row.enroll_code <> 'TESTCODE' then
    raise exception 'FAIL 13d: workspace changed code on second call';
  end if;

  -- clients cannot read or write the workspaces table directly
  begin
    perform count(*) from public.workspaces w;
    raise exception 'FAIL 13e: workspaces readable by a client';
  exception when insufficient_privilege then
    null;
  end;
end $$;

-- owner B cannot claim a code that already belongs to owner A
select set_config('request.jwt.claims', '{"sub":"22222222-2222-2222-2222-222222222222"}', false);

do $$
declare
  v_row record;
begin
  begin
    perform * from public.ensure_workspace('TESTCODE');
    raise exception 'FAIL 13f: owner B claimed owner A''s enrollment code';
  exception when unique_violation then
    null;
  end;

  -- without a requested code, a fresh one is generated
  select * into v_row from public.ensure_workspace('');
  if length(v_row.enroll_code) <> 8 or v_row.enroll_code = 'TESTCODE' then
    raise exception 'FAIL 13g: generated code is invalid (%)', v_row.enroll_code;
  end if;
  if v_row.device_count <> 0 then
    raise exception 'FAIL 13h: owner B should have 0 devices';
  end if;
  perform set_config('test.b_code', v_row.enroll_code, false);
end $$;

-- ---------------------------------------------------------------------------
-- 14. auto_enroll runs as `anon` (the device app has no account)
-- ---------------------------------------------------------------------------
set role anon;

do $$
declare
  v_row record;
  v_bad record;
  v_device uuid;
  v_token text;
  v_self record;
begin
  -- wrong code is refused
  begin
    perform * from public.auto_enroll('BADCODE1', 'x', 'android', '{}'::jsonb);
    raise exception 'FAIL 14a: an invalid code was accepted';
  exception when no_data_found then
    null;
  end;

  -- the code is normalised (lowercase + surrounding spaces are trimmed)
  select * into v_row from public.auto_enroll(' testcode ', 'Pixel 9', 'android',
    jsonb_build_object('model', 'Pixel 9', 'android_version', '15'));
  if v_row.device_id is null then
    raise exception 'FAIL 14b: auto_enroll returned no device';
  end if;
  if v_row.device_token is null or length(v_row.device_token) <> 64 then
    raise exception 'FAIL 14c: expected a 64-char device token, got %', v_row.device_token;
  end if;

  v_device := v_row.device_id;
  v_token := v_row.device_token;
  perform set_config('test.enrolled_device', v_device::text, false);
  perform set_config('test.enrolled_token', v_token, false);

  -- device_self returns the caller's own row only
  select * into v_self from public.device_self(v_token);
  if v_self.id <> v_device then
    raise exception 'FAIL 14d: device_self returned the wrong device';
  end if;
  if v_self.owner_id <> '11111111-1111-1111-1111-111111111111' then
    raise exception 'FAIL 14e: device is not owned by the workspace owner';
  end if;
  if v_self.device_info ->> 'model' <> 'Pixel 9' then
    raise exception 'FAIL 14f: device_info was not stored';
  end if;

  -- a bogus / missing token sees nothing and cannot mutate anything
  if (select count(*) from public.device_self('deadbeef')) <> 0 then
    raise exception 'FAIL 14g: a short token resolved a device';
  end if;
  if (select count(*) from public.device_self(repeat('f', 64))) <> 0 then
    raise exception 'FAIL 14h: a wrong token resolved a device';
  end if;

  begin
    perform public.device_update_info(repeat('f', 64), '{"model":"hijack"}'::jsonb, 'x');
    raise exception 'FAIL 14i: device_update_info accepted a wrong token';
  exception when insufficient_privilege then
    null;
  end;

  -- heartbeat is bound to the device id AND the token
  perform public.heartbeat_device_token(v_device, v_token);
  begin
    perform public.heartbeat_device_token(gen_random_uuid(), v_token);
    raise exception 'FAIL 14j: heartbeat accepted a mismatched device id';
  exception when insufficient_privilege then
    null;
  end;

  -- info + label refresh
  perform public.device_update_info(v_token,
    '{"model":"Pixel 9","android_version":"15","battery_level":88}'::jsonb, 'My phone');
  select * into v_self from public.device_self(v_token);
  if v_self.public_label <> 'My phone'
     or (v_self.device_info ->> 'battery_level') <> '88' then
    raise exception 'FAIL 14k: device_update_info did not persist';
  end if;
end $$;

-- ---------------------------------------------------------------------------
-- 15. the 10-device cap is enforced server-side (revoked devices don't count)
-- ---------------------------------------------------------------------------
do $$
declare
  i integer;
begin
  -- owner A: 1 existing active + 1 from §14 + 8 more = 10
  for i in 1..8 loop
    perform * from public.auto_enroll('TESTCODE', 'Extra ' || i, 'android', '{}'::jsonb);
  end loop;
end $$;

-- counting is done as the owner: anon has no table access at all
set role authenticated;
select set_config('request.jwt.claims', '{"sub":"11111111-1111-1111-1111-111111111111"}', false);

do $$
declare
  v_count integer;
begin
  select count(*) into v_count from public.devices d
  where d.owner_id = '11111111-1111-1111-1111-111111111111' and d.revoked_at is null;
  if v_count <> 10 then
    raise exception 'FAIL 15a: expected 10 active devices, got %', v_count;
  end if;
end $$;

set role anon;

do $$
begin
  begin
    perform * from public.auto_enroll('TESTCODE', 'Eleventh', 'android', '{}'::jsonb);
    raise exception 'FAIL 15b: the 11th device was enrolled';
  exception when program_limit_exceeded then
    null;
  end;
end $$;

-- ---------------------------------------------------------------------------
-- 16. rotate the code: old code stops enrolling, linked devices keep working
-- ---------------------------------------------------------------------------
set role authenticated;
select set_config('request.jwt.claims', '{"sub":"11111111-1111-1111-1111-111111111111"}', false);

do $$
declare
  v_new text;
  v_device uuid := current_setting('test.enrolled_device')::uuid;
  v_token text := current_setting('test.enrolled_token');
begin
  v_new := public.rotate_workspace_code();
  if length(v_new) <> 8 or v_new = 'TESTCODE' then
    raise exception 'FAIL 16a: rotate returned an invalid code (%)', v_new;
  end if;
  perform set_config('test.new_code', v_new, false);

  -- the old code is dead
  begin
    perform * from public.auto_enroll('TESTCODE', 'Stale code', 'android', '{}'::jsonb);
    raise exception 'FAIL 16b: the rotated-out code still enrolls devices';
  exception when no_data_found then
    null;
  end;

  -- revoking a device kills its session token immediately and frees a slot
  perform public.revoke_device(v_device);
  if (select count(*) from public.device_self(v_token)) <> 0 then
    raise exception 'FAIL 16c: a revoked device token still resolves';
  end if;
end $$;

set role anon;

do $$
declare
  v_new text := current_setting('test.new_code');
  v_row record;
  v_count integer;
begin
  -- old code is still dead, the new one works now that a slot is free
  begin
    perform * from public.auto_enroll('TESTCODE', 'Stale code', 'android', '{}'::jsonb);
    raise exception 'FAIL 16d: the old code enrolls on the anon path';
  exception when no_data_found then
    null;
  end;

  select * into v_row from public.auto_enroll(v_new, 'Replacement', 'android', '{}'::jsonb);
  if v_row.device_id is null then
    raise exception 'FAIL 16e: the rotated code did not enroll the replacement device';
  end if;
end $$;

set role authenticated;
select set_config('request.jwt.claims', '{"sub":"11111111-1111-1111-1111-111111111111"}', false);

do $$
declare
  v_count integer;
begin
  select count(*) into v_count from public.devices d
  where d.owner_id = '11111111-1111-1111-1111-111111111111' and d.revoked_at is null;
  if v_count <> 10 then
    raise exception 'FAIL 16f: expected 10 active devices after replacement, got %', v_count;
  end if;
end $$;

-- ---------------------------------------------------------------------------
-- 17. app_releases: readable by clients, writable only by service_role/owner
-- ---------------------------------------------------------------------------
reset role;
insert into public.app_releases
  (app_id, platform, version_name, build_number, download_url, release_notes, mandatory)
values
  ('admin_app', 'android', '0.3.0', 3, 'https://example.test/admin.apk', 'OTA test', false),
  ('admin_app', 'ios', '0.3.0', 3, 'https://example.test/admin.ipa', 'iOS OTA test', true)
on conflict (app_id, platform, build_number) do nothing;

set role authenticated;

do $$
declare
  v_row record;
begin
  select * into v_row from public.get_latest_app_release('admin_app', 'android');
  if v_row.version_name <> '0.3.0' or v_row.build_number <> 3 then
    raise exception 'FAIL 17a: get_latest_app_release returned unexpected row';
  end if;

  begin
    insert into public.app_releases
      (app_id, platform, version_name, build_number, download_url)
    values ('admin_app', 'android', '9.9.9', 99, 'https://evil.test/fake.apk');
    raise exception 'FAIL 17b: authenticated client inserted into app_releases';
  exception when insufficient_privilege then
    null;
  end;
end $$;

reset role;

-- ---------------------------------------------------------------------------
-- 18. new command types (show_message, set_wallpaper) are accepted, and an
--     unsupported type is still rejected
-- ---------------------------------------------------------------------------
select set_config('request.jwt.claims', '{"sub":"11111111-1111-1111-1111-111111111111"}', false);

do $$
declare
  v_device uuid;
  v_id uuid;
begin
  select id into v_device
  from public.devices d
  where d.owner_id = auth.uid() and d.revoked_at is null
  limit 1;
  if v_device is null then
    raise exception 'FAIL 18a: no active device for owner A';
  end if;

  v_id := public.create_command(v_device, 'show_message', '{"message":"hello"}'::jsonb);
  if v_id is null then
    raise exception 'FAIL 18b: show_message not accepted';
  end if;

  v_id := public.create_command(v_device, 'set_wallpaper', '{"image_base64":"AAA"}'::jsonb);
  if v_id is null then
    raise exception 'FAIL 18c: set_wallpaper not accepted';
  end if;

  begin
    perform public.create_command(v_device, 'not_a_real_type', '{}'::jsonb);
    raise exception 'FAIL 18d: unsupported type accepted';
  exception when sqlstate '22023' then
    null;
  end;
end $$;

reset role;
\echo 'RLS_TEST_OK'
