-- Pins 20280217100000 (issue #1638, decisions § 3018): safety messages and
-- pushes are claimed before an import's matching work, the import is still
-- drained under constant urgent load, and a requeue keeps its lane.

begin;
select plan(17);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values ('1a000000-0000-0000-0000-0000000000a1', 'authenticated', 'authenticated',
        'lanes@jobs.local', '', now(), now());
insert into user_profiles (id, display_name)
values ('1a000000-0000-0000-0000-0000000000a1', 'Lanes');
select tests.confirm_consent();

insert into runs (id, user_id, started_at, duration_s, distance_m, source, metadata) values
  ('1a000000-0000-0000-0000-00000000f001', '1a000000-0000-0000-0000-0000000000a1',
   now() - interval '3 years', 1500, 5000, 'strava', '{"imported_from":"strava"}'),
  ('1a000000-0000-0000-0000-00000000f002', '1a000000-0000-0000-0000-0000000000a1',
   now() - interval '3 years', 1500, 5000, 'app', '{"imported_from":"csv"}'),
  ('1a000000-0000-0000-0000-00000000f003', '1a000000-0000-0000-0000-0000000000a1',
   now() - interval '3 years', 1500, 5000, 'app', '{}'),
  ('1a000000-0000-0000-0000-00000000f004', '1a000000-0000-0000-0000-0000000000a1',
   now() - interval '2 hours', 1500, 5000, 'strava', '{"imported_from":"strava"}');
delete from jobs;

select is(private.job_lane('map_match', '{"run_id":"1a000000-0000-0000-0000-00000000f001"}'), 2::smallint,
  'matching an old Strava import is bulk');
select is(private.job_lane('segment_match', '{"run_id":"1a000000-0000-0000-0000-00000000f002"}'), 2::smallint,
  'scoring a run from a file is bulk');
select is(private.job_lane('segment_match', '{"coverage_run_id":"1a000000-0000-0000-0000-00000000f001"}'), 2::smallint,
  'route coverage of an old import is bulk');
select is(private.job_lane('map_match', '{"run_id":"1a000000-0000-0000-0000-00000000f003"}'), 1::smallint,
  'an old run recorded in the app is not');
select is(private.job_lane('map_match', '{"run_id":"1a000000-0000-0000-0000-00000000f004"}'), 1::smallint,
  'nor is an import of today''s run');
select is(private.job_lane('segment_match', '{"run_id":"not-a-uuid"}'), 1::smallint,
  'a payload the worker will refuse still queues');
select is(private.job_lane('safety_sms', '{}'), 0::smallint, 'a safety message is urgent');

-- An import arrives first, then a push, an ordinary job and a safety message.
insert into jobs (kind, payload, scheduled_at)
select 'segment_match',
       jsonb_build_object('run_id', '1a000000-0000-0000-0000-00000000f001', 'n', g),
       now() - interval '1 hour'
  from generate_series(1, 1) g;
insert into jobs (kind, payload, scheduled_at)
select 'map_match',
       jsonb_build_object('run_id', '1a000000-0000-0000-0000-00000000f001', 'n', g),
       now() - interval '1 hour'
  from generate_series(1, 1) g;
insert into jobs (kind, payload, scheduled_at) values
  ('web_push', '{"notification_id":"1"}', now() - interval '2 minutes'),
  ('lifecycle_email', '{}', now() - interval '2 minutes'),
  ('safety_email', '{}', now() - interval '3 minutes');

select setval('private.job_claim_turn', 10);
create temp table claimed as select 0 as n, ''::text as kind limit 0;
insert into claimed select 1, c.kind from claim_next_job('w') c;
insert into claimed select 2, c.kind from claim_next_job('w') c;
insert into claimed select 3, c.kind from claim_next_job('w') c;
select is((select string_agg(kind, ',' order by n) from claimed),
  'safety_email,web_push,lifecycle_email',
  'urgent work goes first, then ordinary work, both ahead of an import queued an hour earlier');

select is((select count(*)::int from claim_next_job('w2', 'lane:urgent')), 0,
  'the urgent filter takes nothing when only import work is left');
insert into jobs (kind, payload) values ('native_push', '{"notification_id":"2"}');
select is((select kind from claim_next_job('w2', 'lane:urgent')), 'native_push',
  'and takes a push while import work waits');

-- Constant urgent and ordinary load does not starve the import.
insert into jobs (kind, payload, scheduled_at)
select 'safety_email', '{}', now() - interval '5 minutes' from generate_series(1, 30);
insert into jobs (kind, payload, scheduled_at)
select 'lifecycle_email', '{}', now() - interval '5 minutes' from generate_series(1, 30);
select setval('private.job_claim_turn', 10);
truncate claimed;
do $$
begin
  for i in 1..10 loop
    insert into claimed select i, c.kind from claim_next_job('w') c;
  end loop;
end $$;
select is((select count(*)::int from claimed where kind = 'safety_email'), 8,
  'eight claims in ten are urgent while urgent work waits');
select is((select kind from claimed where n = 5), 'lifecycle_email', 'one in ten is ordinary work');
select is((select kind from claimed where n = 10), 'segment_match', 'and one in ten is the import');

-- Retries stay in their lane.
insert into jobs (kind, payload, scheduled_at, status, attempts, locked_at, locked_by)
values ('segment_match', '{"run_id":"1a000000-0000-0000-0000-00000000f002"}', now(), 'running', 1, now(), 'w');
select is((select defer_job(id, 0) from jobs
            where payload ->> 'run_id' = '1a000000-0000-0000-0000-00000000f002'),
  'queued', 'a deferred job is queued again');
select is((select lane from jobs where payload ->> 'run_id' = '1a000000-0000-0000-0000-00000000f002'),
  2::smallint, 'in the bulk lane');

select is((select kind from claim_next_job('w3', 'segment_match') limit 1), 'segment_match',
  'a kind filter still works');
select ok(
  not has_function_privilege('authenticated', 'public.claim_next_job(text, text)', 'execute')
  and has_function_privilege('service_role', 'public.claim_next_job(text, text)', 'execute'),
  'only the service role claims jobs');

select * from finish();
rollback;
