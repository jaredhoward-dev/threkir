-- Pins 20280324100000 to 20280324100200 (issue #1638, decisions § 3129): the
-- bulk lane takes turns between importers, so a second runner's import moves
-- while the first's 300 jobs are still draining, and a claim still returns a
-- row whenever the turn's runner has none to give.

begin;
select plan(14);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values
  ('6b000000-0000-4000-8000-0000000000a1', 'authenticated', 'authenticated', 'first@rotation.local', '', now(), now()),
  ('6b000000-0000-4000-8000-0000000000b2', 'authenticated', 'authenticated', 'second@rotation.local', '', now(), now());
select tests.confirm_consent();
delete from jobs;

create or replace function pg_temp.import_run(g int)
returns uuid language sql immutable as $$
  select ('6b000000-0000-4000-8000-' || lpad(g::text, 12, '0'))::uuid
$$;

-- A claim clears jobs.owner, so whose a claimed job was is read from a copy
-- taken before the claims.
create temp table owned (id bigint primary key, owner uuid);

create or replace function pg_temp.who(p_job bigint)
returns text language sql as $$
  select case o.owner
           when '6b000000-0000-4000-8000-0000000000a1' then 'A'
           when '6b000000-0000-4000-8000-0000000000b2' then 'B'
           else '-'
         end
    from owned o where o.id = p_job
$$;

-- Runs 1 to 150 are the first runner's, 1001 to 1005 the second's.
create temp table imported as
select g, case when g <= 150 then '6b000000-0000-4000-8000-0000000000a1'::uuid
               else '6b000000-0000-4000-8000-0000000000b2'::uuid end as user_id
  from generate_series(1, 1005) g
 where g <= 150 or g > 1000;

insert into storage.objects (bucket_id, name, version)
select 'runs', i.user_id || '/' || pg_temp.import_run(i.g) || '.json.gz', 'v1' from imported i;

insert into runs (id, user_id, started_at, distance_m, duration_s, source, track_url, metadata)
select pg_temp.import_run(i.g), i.user_id,
       now() - interval '3 years' + i.g * interval '1 hour', 5000, 1800, 'garmin',
       i.user_id || '/' || pg_temp.import_run(i.g) || '.json.gz',
       '{"activity_type":"run"}'
  from imported i;

delete from jobs where kind not in ('run_climb', 'run_motion');

select is(
  (select count(*)::int from jobs
    where lane = 2 and owner = '6b000000-0000-4000-8000-0000000000a1'),
  300, 'the first runner''s 300 import jobs carry their owner');
select is(
  (select count(*)::int from jobs
    where lane = 2 and owner = '6b000000-0000-4000-8000-0000000000b2'),
  10, 'and the second runner''s 10 carry theirs');
select is(private.job_owner('{"run_id":"not-a-uuid"}'), null::uuid,
  'a payload the worker will refuse has no owner');

update jobs set scheduled_at = now() - interval '1 hour'
 where owner = '6b000000-0000-4000-8000-0000000000a1';
update jobs set scheduled_at = now() - interval '1 minute'
 where owner = '6b000000-0000-4000-8000-0000000000b2';
insert into jobs (kind, payload, scheduled_at) values
  ('lifecycle_email', '{}', now() - interval '2 minutes'),
  ('safety_email', '{}', now() - interval '2 minutes');

select is((select count(*)::int from jobs where lane < 2 and owner is null), 2,
  'the urgent and the ordinary job have no owner');

create temp table claimed (n int, id bigint, kind text);

select setval('private.job_claim_turn', 10);
insert into claimed select 1, c.id, c.kind from claim_next_job('w') c;
insert into claimed select 2, c.id, c.kind from claim_next_job('w') c;
select is((select kind from claimed where n = 1), 'safety_email',
  'the safety message is claimed ahead of both imports');
select is((select kind from claimed where n = 2), 'lifecycle_email',
  'then ordinary work, on an ordinary turn');

-- Only bulk work is left. Turns 2 to 21 alternate between the two runners in
-- id order (even: the first, odd: the second) until the second has none left.
truncate claimed;
insert into owned select j.id, j.owner from jobs j;
select setval('private.job_bulk_turn', 1);
do $$
begin
  for i in 1..24 loop
    insert into claimed select i, c.id, c.kind from claim_next_job('w') c;
  end loop;
end;
$$;

select is(
  (select string_agg(pg_temp.who(id), '' order by n) from claimed where n <= 20),
  'ABABABABABABABABABAB',
  'the second runner''s import is claimed every other turn while the first''s 300 are still queued');
select is(
  (select array_agg(c.id order by c.n) from claimed c where pg_temp.who(c.id) = 'B'),
  (select array_agg(j.id order by j.scheduled_at, j.id) from jobs j
    join owned o on o.id = j.id
    where o.owner = '6b000000-0000-4000-8000-0000000000b2'),
  'a runner''s own jobs are still claimed oldest first');
select is(
  (select string_agg(pg_temp.who(id), '' order by n) from claimed where n > 20),
  'AAAA',
  'with the second import done, every turn is the first runner''s');

select is(
  (select count(*) filter (where j.owner is null)::int from jobs j
    where j.status = 'running' and j.lane = 2),
  24, 'a claimed bulk job no longer carries its owner');

-- The second runner's three rows are all scheduled later, so that runner
-- takes no slot; two rows without an owner are newer than every row of the
-- first runner, so the lane's oldest-first query would not reach them. Turns
-- 3 to 6 over two slots: no owner, the first runner, no owner, the first.
update jobs set owner = '6b000000-0000-4000-8000-0000000000b2', scheduled_at = now() + interval '1 hour'
 where id in (select id from jobs where status = 'queued' and lane = 2 order by id desc limit 3);
update jobs set owner = null, scheduled_at = now() - interval '1 minute'
 where id in (select id from jobs
               where status = 'queued' and lane = 2
                 and owner = '6b000000-0000-4000-8000-0000000000a1'
               order by id desc limit 2);
truncate claimed;
truncate owned;
insert into owned select j.id, j.owner from jobs j;
select setval('private.job_bulk_turn', 2);
do $$
begin
  for i in 1..4 loop
    insert into claimed select i, c.id, c.kind from claim_next_job('w') c;
  end loop;
end;
$$;
select is(
  (select string_agg(pg_temp.who(id), '' order by n) from claimed),
  '-A-A',
  'jobs without an owner get a turn of their own though a runner''s are older, and a runner whose jobs are all scheduled later gets none');

-- A lock held by another session cannot be taken inside one test transaction,
-- so the fall-through is driven by the kind filter: the turn's runner has
-- jobs due now, none of the kind asked for.
update jobs set owner = '6b000000-0000-4000-8000-0000000000b2', scheduled_at = now() - interval '1 minute'
 where id in (select id from jobs
               where status = 'queued' and lane = 2 and kind = 'run_climb'
                 and owner = '6b000000-0000-4000-8000-0000000000a1'
               order by id desc limit 2);
truncate claimed;
truncate owned;
insert into owned select j.id, j.owner from jobs j;
select setval('private.job_bulk_turn', 2);
insert into claimed select 1, c.id, c.kind from claim_next_job('w', 'run_motion') c;
select is((select kind from claimed), 'run_motion',
  'when the turn''s runner has nothing claimable of the kind asked for, the claim still returns that kind');
select is((select pg_temp.who(id) from claimed), 'A',
  'and it is the oldest bulk job of that kind, another runner''s');
select is((select count(*)::int from claim_next_job('w', 'lane:urgent')), 0,
  'and the urgent filter takes no bulk work');

select * from finish();
rollback;
