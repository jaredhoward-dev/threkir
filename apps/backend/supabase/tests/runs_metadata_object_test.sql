-- Pins migrations 20280110140000 + 20280110140001: runs.metadata is a JSON
-- object or SQL NULL, so the server-written import_provenance on a Strava run
-- cannot be lost by the owner writing an array or a scalar bag (decisions
-- § 2638, follows § 2623; docs/backend/metadata.md).
--
-- Run s: a Strava import the server flagged (marked import_provenance_by =
-- server by runs_keep_import_provenance).

begin;
select plan(7);

insert into auth.users (id, email, encrypted_password, email_confirmed_at,
                        instance_id, aud, role)
values
  ('b6100000-0000-0000-0000-0000000000a1', 'metadata-object@test.local', '', now(),
   '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated');

select tests.confirm_consent();

-- The server's insert (no end-user JWT).
insert into runs (id, user_id, started_at, distance_m, duration_s, source,
                  activity_type, metadata)
values
  ('b6100001-0000-0000-0000-000000000001', 'b6100000-0000-0000-0000-0000000000a1',
   '2026-09-01 09:00:00+00', 5000, 1800, 'strava', 'run',
   '{"activity_type":"run","import_provenance":"flagged"}');

-- ── the owner, signed in ──

set local role authenticated;
select set_config('request.jwt.claims',
  '{"sub":"b6100000-0000-0000-0000-0000000000a1","role":"authenticated"}', true);

-- 1.
select throws_ok(
  $$ update runs set metadata = '[]' where id = 'b6100001-0000-0000-0000-000000000001' $$,
  '22023', 'runs.metadata must be a JSON object',
  'the owner cannot replace a server-marked run''s metadata with an array'
);

-- 2.
select throws_ok(
  $$ update runs set metadata = '"x"' where id = 'b6100001-0000-0000-0000-000000000001' $$,
  '22023', 'runs.metadata must be a JSON object',
  'the owner cannot replace a server-marked run''s metadata with a string'
);

-- 3.
select throws_ok(
  $$ update runs set metadata = '1' where id = 'b6100001-0000-0000-0000-000000000001' $$,
  '22023', 'runs.metadata must be a JSON object',
  'the owner cannot replace a server-marked run''s metadata with a number'
);

update runs
   set metadata = '{"title":"Easy","import_provenance":"recorded"}'
 where id = 'b6100001-0000-0000-0000-000000000001';

-- 4.
select is(
  (select metadata ->> 'import_provenance' || ':' || (metadata ->> 'import_provenance_by')
                   || ':' || (metadata ->> 'title')
     from runs where id = 'b6100001-0000-0000-0000-000000000001'),
  'flagged:server:Easy',
  'an object write from the owner lands but keeps the server-written provenance and marker'
);

reset role;
select set_config('request.jwt.claims', '', true);

-- ── the server ──

-- 5.
select throws_ok(
  $$ update runs set metadata = 'null'::jsonb where id = 'b6100001-0000-0000-0000-000000000001' $$,
  '22023', 'runs.metadata must be a JSON object',
  'a server write of JSON null is refused too (a run with no bag is SQL NULL)'
);

update runs
   set metadata = metadata || '{"import_provenance":"manual"}'
 where id = 'b6100001-0000-0000-0000-000000000001';

-- 6.
select is(
  (select metadata ->> 'import_provenance' || ':' || (metadata ->> 'import_provenance_by')
     from runs where id = 'b6100001-0000-0000-0000-000000000001'),
  'manual:server',
  'a server object write still changes the provenance and keeps it marked'
);

-- 7.
select is(
  (select convalidated from pg_constraint
    where conrelid = 'public.runs'::regclass and conname = 'runs_metadata_is_object'),
  true,
  'runs_metadata_is_object exists and is validated'
);

select * from finish();
rollback;
