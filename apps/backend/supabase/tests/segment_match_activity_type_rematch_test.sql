-- Pins migration 20280108081455_runs_activity_type_rematch.sql (issue #1455,
-- decisions § 2616 / § 2617): an owner changing a run's activity type queues
-- the segment_match job that re-scores its efforts under the new activity's
-- physics rule, and an unrelated update queues nothing.

begin;
select plan(10);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values ('5c000000-0000-0000-0000-0000000000a1', 'authenticated', 'authenticated',
        'rematch-owner@sm.local', '', now(), now());
insert into user_profiles (id, display_name)
values ('5c000000-0000-0000-0000-0000000000a1', 'Rematch Owner');
select tests.confirm_consent();

insert into runs (id, user_id, started_at, distance_m, duration_s, source, activity_type, track_url)
values
  ('5d000000-0000-0000-0000-000000000001', '5c000000-0000-0000-0000-0000000000a1',
   '2026-09-01 09:00:00+00', 5000, 1800, 'app', 'cycle',
   '5c000000-0000-0000-0000-0000000000a1/5d000000-0000-0000-0000-000000000001.json.gz'),
  ('5d000000-0000-0000-0000-000000000002', '5c000000-0000-0000-0000-0000000000a1',
   '2026-09-02 09:00:00+00', 5000, 1800, 'app', 'cycle', null);

select is(
  (select count(*)::int from jobs
    where kind = 'segment_match' and payload ->> 'run_id' = '5d000000-0000-0000-0000-000000000001'),
  1, 'the ride with a track queued its first scoring job on insert');

-- The first pass ran: nothing is queued for the run now.
update jobs set status = 'done'
 where kind = 'segment_match' and payload ->> 'run_id' = '5d000000-0000-0000-0000-000000000001';

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"5c000000-0000-0000-0000-0000000000a1","role":"authenticated"}';

update runs set metadata = metadata || '{"title":"renamed"}'::jsonb
 where id = '5d000000-0000-0000-0000-000000000001';
update runs set activity_type = 'cycle'
 where id = '5d000000-0000-0000-0000-000000000001';

reset role;
select is(
  (select count(*)::int from jobs
    where kind = 'segment_match' and status = 'queued'
      and payload ->> 'run_id' = '5d000000-0000-0000-0000-000000000001'),
  0, 'an unrelated column update, or one naming the same activity type, queues nothing');

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"5c000000-0000-0000-0000-0000000000a1","role":"authenticated"}';

update runs set activity_type = 'run'
 where id = '5d000000-0000-0000-0000-000000000001';

reset role;
select is(
  (select activity_type from runs where id = '5d000000-0000-0000-0000-000000000001'),
  'run', 'the owner can change a run''s activity type');
select is(
  (select count(*)::int from jobs
    where kind = 'segment_match' and status = 'queued'
      and payload ->> 'run_id' = '5d000000-0000-0000-0000-000000000001'),
  1, 'the owner changing a ride to a run queues a segment_match job for it');
select is(
  (select payload from jobs
    where kind = 'segment_match' and status = 'queued'
      and payload ->> 'run_id' = '5d000000-0000-0000-0000-000000000001'),
  jsonb_build_object('run_id', '5d000000-0000-0000-0000-000000000001'),
  'with the same payload the track trigger queues');

-- A second change while that job is still queued is absorbed by it.
update runs set activity_type = 'walk' where id = '5d000000-0000-0000-0000-000000000001';
select is(
  (select count(*)::int from jobs
    where kind = 'segment_match' and status = 'queued'
      and payload ->> 'run_id' = '5d000000-0000-0000-0000-000000000001'),
  1, 'a second change while the job is queued is absorbed by it');

update runs set activity_type = 'run' where id = '5d000000-0000-0000-0000-000000000002';
select is(
  (select count(*)::int from jobs
    where kind = 'segment_match' and payload ->> 'run_id' = '5d000000-0000-0000-0000-000000000002'),
  0, 'a run with no track queues nothing on an activity type change');

-- A failing enqueue never fails the owner's save.
create function pg_temp.fail_segment_enqueue() returns trigger language plpgsql as $$
begin
  if new.kind = 'segment_match' then
    raise exception 'injected';
  end if;
  return new;
end;
$$;
create trigger fail_segment_enqueue before insert on jobs
  for each row execute function pg_temp.fail_segment_enqueue();
update jobs set status = 'done'
 where kind = 'segment_match' and payload ->> 'run_id' = '5d000000-0000-0000-0000-000000000001';
select lives_ok(
  $$ update runs set activity_type = 'cycle' where id = '5d000000-0000-0000-0000-000000000001' $$,
  'the activity type change is saved when the segment_match enqueue fails');
drop trigger fail_segment_enqueue on jobs;
select is(
  (select activity_type from runs where id = '5d000000-0000-0000-0000-000000000001'),
  'cycle', 'and the new activity type is what is stored');

select ok(
  not has_function_privilege('authenticated', 'public.runs_activity_type_enqueue_segment_match()', 'execute')
  and not has_function_privilege('anon', 'public.runs_activity_type_enqueue_segment_match()', 'execute'),
  'the trigger function is not executable by a client role');

select * from finish();
rollback;
