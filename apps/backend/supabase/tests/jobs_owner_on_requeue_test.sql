-- Pins 20280326100000 (issue #1638, decisions § 3149): a bulk job that
-- returns to the queue carries its runner again, so it takes that runner's
-- turn and is found by owner, and a job outside the bulk lane never does.

begin;
select plan(8);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values
  ('6c000000-0000-4000-8000-0000000000a1', 'authenticated', 'authenticated', 'first@requeue.local', '', now(), now());
select tests.confirm_consent();
delete from jobs;

create or replace function pg_temp.import_run(g int)
returns uuid language sql immutable as $$
  select ('6c000000-0000-4000-8000-' || lpad(g::text, 12, '0'))::uuid
$$;

insert into storage.objects (bucket_id, name, version)
select 'runs', '6c000000-0000-4000-8000-0000000000a1/' || pg_temp.import_run(g) || '.json.gz', 'v1'
  from generate_series(1, 3) g;

insert into runs (id, user_id, started_at, distance_m, duration_s, source, track_url, metadata)
select pg_temp.import_run(g), '6c000000-0000-4000-8000-0000000000a1',
       now() - interval '3 years' + g * interval '1 hour', 5000, 1800, 'garmin',
       '6c000000-0000-4000-8000-0000000000a1/' || pg_temp.import_run(g) || '.json.gz',
       '{"activity_type":"run"}'
  from generate_series(1, 3) g;

delete from jobs where kind <> 'run_climb';
update jobs set scheduled_at = now() - interval '1 minute';

select is(
  (select count(*)::int from jobs
    where lane = 2 and owner = '6c000000-0000-4000-8000-0000000000a1'),
  3, 'three queued import jobs carry their owner');

create temp table claimed (n int, id bigint);
insert into claimed select 1, c.id from claim_next_job('w', 'run_climb') c;
insert into claimed select 2, c.id from claim_next_job('w', 'run_climb') c;
insert into claimed select 3, c.id from claim_next_job('w', 'run_climb') c;

select is(
  (select count(*)::int from jobs where status = 'running' and owner is null), 3,
  'a claimed bulk job carries no owner');

do $$
begin
  perform defer_job((select id from claimed where n = 1), 60, 'osrm timeout');
end;
$$;
select is(
  (select owner from jobs where id = (select id from claimed where n = 1)),
  '6c000000-0000-4000-8000-0000000000a1'::uuid,
  'a deferred bulk job is queued again with its owner');
select is(
  (select status from jobs where id = (select id from claimed where n = 1)), 'queued',
  'and it is queued');

update jobs set status = 'queued', locked_at = null, locked_by = null
 where id = (select id from claimed where n = 2);
select is(
  (select owner from jobs where id = (select id from claimed where n = 2)),
  '6c000000-0000-4000-8000-0000000000a1'::uuid,
  'any other path back to the queue derives the owner too');

do $$
begin
  perform finish_job((select id from claimed where n = 3), 'done', null);
end;
$$;
select is(
  (select owner from jobs where id = (select id from claimed where n = 3)), null::uuid,
  'a finished bulk job still carries no owner');

update jobs set status = 'running', owner = null,
       payload = '{"run_id":"6c000000-0000-4000-8000-00000000dead"}'
 where id = (select id from claimed where n = 2);
update jobs set status = 'queued' where id = (select id from claimed where n = 2);
select is(
  (select count(*)::int from jobs
    where id = (select id from claimed where n = 2) and status = 'queued' and owner is null),
  1, 'a job naming a run that is not there comes back without an owner');

insert into jobs (kind, payload, scheduled_at)
values ('lifecycle_email', '{}', now() - interval '1 minute');
update jobs set status = 'running' where kind = 'lifecycle_email';
update jobs set status = 'queued' where kind = 'lifecycle_email';
select is(
  (select count(*)::int from jobs where kind = 'lifecycle_email' and owner is not null), 0,
  'a job outside the bulk lane never gets an owner');

select * from finish();
rollback;
