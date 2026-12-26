-- Pins migration 20280109210003_runs_keep_import_provenance.sql: a
-- server-written runs.metadata.import_provenance (the Strava importers, as
-- the service role) survives the owner's writes, a phone-written one stays
-- owner-editable, and only the trigger sets the import_provenance_by marker
-- (issue #1455, decisions § 2623, docs/backend/metadata.md).
--
-- Run s: a Strava import the server flagged.
-- Run p: a phone import marked `manual` by the client, which also tries to
--        send the marker itself.

begin;
select plan(16);

insert into auth.users (id, email, encrypted_password, email_confirmed_at,
                        instance_id, aud, role)
values
  ('b6000000-0000-0000-0000-0000000000a1', 'keep-provenance@test.local', '', now(),
   '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated');

select tests.confirm_consent();

-- The server's insert (no end-user JWT).
insert into runs (id, user_id, started_at, distance_m, duration_s, source,
                  activity_type, metadata)
values
  ('b6000001-0000-0000-0000-000000000001', 'b6000000-0000-0000-0000-0000000000a1',
   '2026-09-01 09:00:00+00', 5000, 1800, 'strava', 'run',
   '{"activity_type":"run","import_provenance":"flagged"}');

-- The phone's insert, under the owner's JWT.
set local "request.jwt.claims" = '{"sub":"b6000000-0000-0000-0000-0000000000a1","role":"authenticated"}';
insert into runs (id, user_id, started_at, distance_m, duration_s, source,
                  activity_type, metadata)
values
  ('b6000001-0000-0000-0000-000000000002', 'b6000000-0000-0000-0000-0000000000a1',
   '2026-09-02 09:00:00+00', 5000, 1800, 'healthconnect', 'run',
   '{"activity_type":"run","import_provenance":"manual","import_provenance_by":"server"}');
set local "request.jwt.claims" = '';

-- 1.
select is((select metadata ->> 'import_provenance_by' from runs where id = 'b6000001-0000-0000-0000-000000000001'),
  'server', 'a server insert with a provenance is marked as server-written');

-- 2.
select ok((select not (metadata ? 'import_provenance_by') from runs where id = 'b6000001-0000-0000-0000-000000000002'),
  'a client insert cannot set the server marker');

-- ── the owner, signed in ──

set local role authenticated;
select set_config('request.jwt.claims',
  '{"sub":"b6000000-0000-0000-0000-0000000000a1","role":"authenticated"}', true);

update runs
   set metadata = '{"activity_type":"run","title":"Easy"}'
 where id = 'b6000001-0000-0000-0000-000000000001';

-- 3.
select is((select metadata ->> 'import_provenance' from runs where id = 'b6000001-0000-0000-0000-000000000001'),
  'flagged', 'an owner write that drops a server-written provenance keeps it');

-- 4.
select is((select metadata ->> 'title' from runs where id = 'b6000001-0000-0000-0000-000000000001'),
  'Easy', 'the rest of that write still lands');

update runs
   set metadata = metadata || '{"import_provenance":"recorded","import_provenance_by":null}'
 where id = 'b6000001-0000-0000-0000-000000000001';

-- 5.
select is((select metadata ->> 'import_provenance' || ':' || (metadata ->> 'import_provenance_by')
             from runs where id = 'b6000001-0000-0000-0000-000000000001'),
  'flagged:server', 'an owner write that sets a server-written provenance to recorded keeps the server value and marker');

update runs
   set metadata = metadata - 'import_provenance'
 where id = 'b6000001-0000-0000-0000-000000000002';

-- 6.
select ok((select not (metadata ? 'import_provenance') from runs where id = 'b6000001-0000-0000-0000-000000000002'),
  'a phone-written provenance stays owner-editable');

reset role;
set local "request.jwt.claims" = '';

-- 7.
select is(private.run_counts_on_boards('b6000001-0000-0000-0000-000000000001'), false,
  'the flagged Strava run still counts on no board after the owner''s writes');

-- ── the server ──

update runs
   set metadata = metadata || '{"title":"Re-synced"}'
 where id = 'b6000001-0000-0000-0000-000000000001';

-- 8.
select is((select metadata ->> 'import_provenance_by' from runs where id = 'b6000001-0000-0000-0000-000000000001'),
  'server', 'a server write that leaves the provenance unchanged keeps the marker');

update runs
   set metadata = metadata || '{"import_provenance":"recorded"}'
 where id = 'b6000001-0000-0000-0000-000000000001';

-- 9.
select is((select metadata ->> 'import_provenance' || ':' || (metadata ->> 'import_provenance_by')
             from runs where id = 'b6000001-0000-0000-0000-000000000001'),
  'recorded:server', 'the server can change its own provenance, and the value stays marked');

update runs
   set metadata = metadata - 'import_provenance'
 where id = 'b6000001-0000-0000-0000-000000000001';

-- 10.
select ok((select not (metadata ? 'import_provenance_by') from runs where id = 'b6000001-0000-0000-0000-000000000001'),
  'a server write that removes the provenance removes the marker');

-- ── strava_audience: the server's too (20280629140000, decisions § 3425) ──

update runs set metadata = metadata || '{"strava_audience":"everyone"}' where id = 'b6000001-0000-0000-0000-000000000001';

set local role authenticated;
select set_config('request.jwt.claims',
  '{"sub":"b6000000-0000-0000-0000-0000000000a1","role":"authenticated"}', true);

update runs set metadata = '{"title":"Old copy","strava_audience":"only_me"}' where id = 'b6000001-0000-0000-0000-000000000001';
-- 11.
select is((select metadata ->> 'strava_audience' from runs where id = 'b6000001-0000-0000-0000-000000000001'),
  'everyone', 'an older copy cannot put back an audience Strava has since changed');

insert into runs (id, user_id, started_at, distance_m, duration_s, source, activity_type, metadata)
values ('b6000001-0000-0000-0000-000000000001', 'b6000000-0000-0000-0000-0000000000a1',
        '2026-09-01 09:00:00+00', 5000, 1800, 'strava', 'run', '{"title":"Upserted"}')
on conflict (id) do update set metadata = excluded.metadata;
-- 12.
select is((select metadata ->> 'strava_audience' || ':' || (metadata ->> 'title') from runs where id = 'b6000001-0000-0000-0000-000000000001'),
  'everyone:Upserted', 'nor does an upsert from before the key drop it');

update runs set metadata = metadata || '{"strava_audience":"everyone"}' where id = 'b6000001-0000-0000-0000-000000000002';
-- 13.
select ok((select not (metadata ? 'strava_audience') from runs where id = 'b6000001-0000-0000-0000-000000000002'),
  'a client cannot give a run an audience the server never saw');

insert into runs (id, user_id, started_at, distance_m, duration_s, source, activity_type, metadata)
values ('b6000001-0000-0000-0000-000000000003', 'b6000000-0000-0000-0000-0000000000a1',
        '2026-09-03 09:00:00+00', 5000, 1800, 'strava', 'run', '{"strava_audience":"only_me"}');
-- 14.
select ok((select not (metadata ? 'strava_audience') from runs where id = 'b6000001-0000-0000-0000-000000000003'),
  'nor on a new run');

reset role;
set local "request.jwt.claims" = '';

update runs set metadata = metadata || '{"strava_audience":"followers"}' where id = 'b6000001-0000-0000-0000-000000000001';
-- 15.
select is((select metadata ->> 'strava_audience' from runs where id = 'b6000001-0000-0000-0000-000000000001'),
  'followers', 'the server changes it');
update runs set metadata = metadata - 'strava_audience' where id = 'b6000001-0000-0000-0000-000000000001';
-- 16.
select ok((select not (metadata ? 'strava_audience') from runs where id = 'b6000001-0000-0000-0000-000000000001'),
  'and removes it');

select * from finish();
rollback;
