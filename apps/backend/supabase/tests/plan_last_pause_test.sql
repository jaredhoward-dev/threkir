-- Pins migration 20280731100500: a resume keeps the dates of the pause it
-- ended in last_pause_started_at / last_pause_ended_at, paused_at still reads
-- null whenever the plan is not paused, and only a return to active records
-- a pause.

begin;
select plan(16);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values
  ('f0f0f0f0-0000-0000-0000-0000001a0001', 'authenticated', 'authenticated', 'plp-owner@plp.local', '', now(), now()),
  ('f0f0f0f0-0000-0000-0000-0000001a0002', 'authenticated', 'authenticated', 'plp-other@plp.local', '', now(), now())
on conflict (id) do nothing;
insert into user_profiles (id, display_name) values
  ('f0f0f0f0-0000-0000-0000-0000001a0001', 'PLP Owner'),
  ('f0f0f0f0-0000-0000-0000-0000001a0002', 'PLP Other')
on conflict (id) do nothing;

-- Plan 1 is paused and resumed below. Plan 2 stands for a plan paused before
-- paused_at existed (no start to keep) that still carries an older pause.
-- Plan 3, another runner's, is resumed by a plain status update.
insert into training_plans (id, user_id, name, goal_event, goal_distance_m, start_date, end_date, days_per_week, status,
                            paused_at, last_pause_started_at, last_pause_ended_at)
values
  ('f1f1f1f1-0000-0000-0000-0000001a0001', 'f0f0f0f0-0000-0000-0000-0000001a0001', 'Kept', 'distance_10k', 10000, '2035-01-01', '2035-01-21', 4, 'active',
   null, null, null),
  ('f1f1f1f1-0000-0000-0000-0000001a0002', 'f0f0f0f0-0000-0000-0000-0000001a0001', 'Older', 'distance_10k', 10000, '2035-03-05', '2035-03-25', 4, 'paused',
   null, '2034-06-01T08:00:00Z', '2034-06-20T08:00:00Z'),
  ('f1f1f1f1-0000-0000-0000-0000001a0003', 'f0f0f0f0-0000-0000-0000-0000001a0002', 'Theirs', 'distance_10k', 10000, '2035-01-01', '2035-01-21', 4, 'paused',
   '2034-12-01T08:00:00Z', null, null);

select is(
  (select array[last_pause_started_at, last_pause_ended_at] from training_plans where id = 'f1f1f1f1-0000-0000-0000-0000001a0001'),
  array[null, null]::timestamptz[], 'a plan never paused has no last pause');

update training_plans set status = 'paused' where id = 'f1f1f1f1-0000-0000-0000-0000001a0001';
update training_plans set paused_at = now() - interval '10 days' where id = 'f1f1f1f1-0000-0000-0000-0000001a0001';
select is(
  (select array[last_pause_started_at, last_pause_ended_at] from training_plans where id = 'f1f1f1f1-0000-0000-0000-0000001a0001'),
  array[null, null]::timestamptz[], 'a pause still on is not yet a last pause');

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"f0f0f0f0-0000-0000-0000-0000001a0001","role":"authenticated"}';

do $$ begin perform resume_training_plan('f1f1f1f1-0000-0000-0000-0000001a0001'); end $$;
select is((select paused_at from training_plans where id = 'f1f1f1f1-0000-0000-0000-0000001a0001'),
  null, 'the resumed plan no longer reads as paused');
select is((select last_pause_started_at from training_plans where id = 'f1f1f1f1-0000-0000-0000-0000001a0001'),
  now() - interval '10 days', 'the resume keeps when the pause began');
select is((select last_pause_ended_at from training_plans where id = 'f1f1f1f1-0000-0000-0000-0000001a0001'),
  now(), 'and when it ended');

update training_plans set name = 'Kept, renamed' where id = 'f1f1f1f1-0000-0000-0000-0000001a0001';
select is((select last_pause_started_at from training_plans where id = 'f1f1f1f1-0000-0000-0000-0000001a0001'),
  now() - interval '10 days', 'an edit that leaves the status alone keeps the last pause');

update training_plans set status = 'paused' where id = 'f1f1f1f1-0000-0000-0000-0000001a0001';
select isnt((select paused_at from training_plans where id = 'f1f1f1f1-0000-0000-0000-0000001a0001'),
  null, 'a second pause stamps paused_at again');
select is((select last_pause_started_at from training_plans where id = 'f1f1f1f1-0000-0000-0000-0000001a0001'),
  now() - interval '10 days', 'and the last pause is still the one that ended');

update training_plans set status = 'abandoned' where id = 'f1f1f1f1-0000-0000-0000-0000001a0001';
select is((select paused_at from training_plans where id = 'f1f1f1f1-0000-0000-0000-0000001a0001'),
  null, 'abandoning a paused plan clears paused_at');
select is(
  (select array[last_pause_started_at, last_pause_ended_at] from training_plans where id = 'f1f1f1f1-0000-0000-0000-0000001a0001'),
  array[now() - interval '10 days', now()]::timestamptz[],
  'and is no return: the last pause is unchanged');

update training_plans set status = 'active' where id = 'f1f1f1f1-0000-0000-0000-0000001a0002';
select is((select status from training_plans where id = 'f1f1f1f1-0000-0000-0000-0000001a0002'),
  'active', 'a plan paused with no paused_at resumes');
select is(
  (select array[last_pause_started_at, last_pause_ended_at] from training_plans where id = 'f1f1f1f1-0000-0000-0000-0000001a0002'),
  array[null, null]::timestamptz[],
  'and drops the older pause rather than leave it standing as the last one');

select is((select count(*)::int from training_plans where id = 'f1f1f1f1-0000-0000-0000-0000001a0003'),
  0, 'another runner''s plan is not readable');

reset role;
set local role authenticated;
set local "request.jwt.claims" = '{"sub":"f0f0f0f0-0000-0000-0000-0000001a0002","role":"authenticated"}';

update training_plans set status = 'active' where id = 'f1f1f1f1-0000-0000-0000-0000001a0003';
select is((select last_pause_started_at from training_plans where id = 'f1f1f1f1-0000-0000-0000-0000001a0003'),
  '2034-12-01T08:00:00Z'::timestamptz, 'a plain status update back to active records the pause too');
select is((select last_pause_ended_at from training_plans where id = 'f1f1f1f1-0000-0000-0000-0000001a0003'),
  now(), 'with the time of the resume');
select is((select paused_at from training_plans where id = 'f1f1f1f1-0000-0000-0000-0000001a0003'),
  null, 'and reads as not paused');

select * from finish();
rollback;
