-- Pins 20280323100000 (issue #1638, decisions § 3126): every job an imported
-- history queues waits in the bulk lane, so a 500-job backlog from one runner
-- is claimed after a safety message and after another runner's run, and is
-- still drained.

begin;
select plan(8);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values
  ('5e000000-0000-4000-8000-0000000000a1', 'authenticated', 'authenticated', 'importer@backlog.local', '', now(), now()),
  ('5e000000-0000-4000-8000-0000000000b2', 'authenticated', 'authenticated', 'runner@backlog.local', '', now(), now());
select tests.confirm_consent();
delete from jobs;

create or replace function pg_temp.import_run(g int)
returns uuid language sql immutable as $$
  select ('5e000000-0000-4000-8000-' || lpad(g::text, 12, '0'))::uuid
$$;

create or replace function pg_temp.is_import_job(p_payload jsonb)
returns boolean language sql as $$
  select exists (
    select 1 from runs r
     where r.user_id = '5e000000-0000-4000-8000-0000000000a1'
       and r.id::text = coalesce(p_payload ->> 'run_id', p_payload ->> 'coverage_run_id')
  )
$$;

insert into storage.objects (bucket_id, name, version)
select 'runs', '5e000000-0000-4000-8000-0000000000a1/' || pg_temp.import_run(g) || '.json.gz', 'v1'
  from generate_series(1, 250) g;
insert into storage.objects (bucket_id, name, version) values
  ('runs', '5e000000-0000-4000-8000-0000000000b2/5e000000-0000-4000-8000-0000000000d1.json.gz', 'v1');

insert into runs (id, user_id, started_at, distance_m, duration_s, source, track_url, metadata)
select pg_temp.import_run(g), '5e000000-0000-4000-8000-0000000000a1',
       now() - interval '3 years' + g * interval '1 day', 5000, 1800, 'garmin',
       '5e000000-0000-4000-8000-0000000000a1/' || pg_temp.import_run(g) || '.json.gz',
       '{"activity_type":"run"}'
  from generate_series(1, 250) g;

select is((select count(*)::int from jobs where kind = 'run_motion' and pg_temp.is_import_job(payload)), 250,
  'each imported run queues a moving-time job');
select is((select count(*)::int from jobs where kind = 'run_climb' and pg_temp.is_import_job(payload)), 250,
  'and a climb job');
select is((select count(*)::int from jobs where pg_temp.is_import_job(payload) and lane <> 2), 0,
  'no job naming an imported run is outside the bulk lane');

insert into runs (id, user_id, started_at, distance_m, duration_s, source, track_url, metadata) values
  ('5e000000-0000-4000-8000-0000000000d1', '5e000000-0000-4000-8000-0000000000b2',
   now() - interval '1 hour', 5000, 1800, 'app',
   '5e000000-0000-4000-8000-0000000000b2/5e000000-0000-4000-8000-0000000000d1.json.gz',
   '{"activity_type":"run"}');
select is(
  (select count(*)::int from jobs
    where kind in ('run_motion', 'run_climb')
      and payload ->> 'run_id' = '5e000000-0000-4000-8000-0000000000d1'
      and lane = 1),
  2, 'a run recorded today queues both as normal work');

update jobs set scheduled_at = now() - interval '1 hour' where pg_temp.is_import_job(payload);
update jobs set scheduled_at = now() - interval '1 minute' where not pg_temp.is_import_job(payload);
insert into jobs (kind, payload, scheduled_at) values ('safety_email', '{}', now() - interval '2 minutes');

select setval('private.job_claim_turn', 10);
create temp table claimed as select 0 as n, ''::text as kind, '{}'::jsonb as payload limit 0;
insert into claimed select 1, c.kind, c.payload from claim_next_job('w') c;
insert into claimed select 2, c.kind, c.payload from claim_next_job('w') c;
insert into claimed select 3, c.kind, c.payload from claim_next_job('w') c;

select is((select kind from claimed where n = 1), 'safety_email',
  'the safety message is claimed ahead of 500 import jobs queued an hour earlier');
select is((select count(*)::int from claimed where n in (2, 3) and payload ->> 'run_id' = '5e000000-0000-4000-8000-0000000000d1'), 2,
  'then the other runner''s work, not the import');
select cmp_ok((select count(*)::int from jobs where status = 'queued' and pg_temp.is_import_job(payload)), '>=', 500,
  'the whole import is still waiting');

select setval('private.job_claim_turn', 19);
select ok((select pg_temp.is_import_job(c.payload) from claim_next_job('w') c),
  'and the import''s turn still comes');

select * from finish();
rollback;
