-- Pins 20280220100000 (issue #1656, decisions § 3041): a session check-in
-- score is health data, so gym_workouts keeps `metadata.session_checkin` only
-- for a runner with health-data consent, withdrawal clears it, and the plan's
-- question survives a club template clone. Both the strip and the erase move
-- the row's client-stamped last_modified_at strictly past the phone's copy,
-- so the mobile store's newer-wins takes the server's copy without the score.
begin;
select plan(9);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at) values
  ('3041aaaa-0000-0000-0000-0000000000a1', 'authenticated', 'authenticated', 'yes@checkin.local', '', now(), now()),
  ('3041aaaa-0000-0000-0000-0000000000a2', 'authenticated', 'authenticated', 'no@checkin.local', '', now(), now())
on conflict (id) do nothing;
insert into user_profiles (id, display_name, health_data_consent_at, age_confirmed_at, terms_accepted_at) values
  ('3041aaaa-0000-0000-0000-0000000000a1', 'Checkin Consent', now(), now(), now()),
  ('3041aaaa-0000-0000-0000-0000000000a2', 'Checkin Withheld', null, now(), now())
on conflict (id) do update set health_data_consent_at = excluded.health_data_consent_at,
  age_confirmed_at = excluded.age_confirmed_at, terms_accepted_at = excluded.terms_accepted_at;

insert into session_plans (id, author_id, title, checkin_label) values
  ('3041bbbb-0000-0000-0000-0000000000a1', '3041aaaa-0000-0000-0000-0000000000a1', 'Back rehab', 'How is your back? 0 = fine, 10 = worst');

select throws_ok(
  $$ insert into session_plans (author_id, title, checkin_label)
     values ('3041aaaa-0000-0000-0000-0000000000a1', 'Blank question', '   ') $$,
  '23514',
  null,
  'session_plans: a blank check-in question is refused');

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"3041aaaa-0000-0000-0000-0000000000a1","role":"authenticated"}';

-- The clone runs in its own statement: called inside the read's WHERE it
-- would run once per scanned row, and that read's snapshot predates its insert.
create temp table checkin_clone on commit drop as
  select clone_session_template('3041bbbb-0000-0000-0000-0000000000a1') as id;

select is(
  (select checkin_label from session_plans
    where id = (select id from checkin_clone)),
  'How is your back? 0 = fine, 10 = worst',
  'clone_session_template copies the check-in question');

-- Client clocks set ahead of the server's now(), the case a tie would lose.
insert into gym_workouts (id, user_id, title, started_at, metadata, last_modified_at) values
  ('3041cccc-0000-0000-0000-0000000000a1', '3041aaaa-0000-0000-0000-0000000000a1', 'Back rehab', now(),
   '{"session_plan_id":"3041bbbb-0000-0000-0000-0000000000a1","session_checkin":{"label":"Back?","score":4}}',
   '2099-02-01T00:00:00Z'),
  ('3041cccc-0000-0000-0000-0000000000a3', '3041aaaa-0000-0000-0000-0000000000a1', 'No check-in', now(),
   '{"session_plan_id":"3041bbbb-0000-0000-0000-0000000000a1"}',
   '2099-03-01T00:00:00Z');

select is(
  (select metadata -> 'session_checkin' from gym_workouts where id = '3041cccc-0000-0000-0000-0000000000a1'),
  '{"label":"Back?","score":4}'::jsonb,
  'a consenting runner''s check-in is kept');

set local "request.jwt.claims" = '{"sub":"3041aaaa-0000-0000-0000-0000000000a2","role":"authenticated"}';

insert into gym_workouts (id, user_id, title, started_at, metadata, last_modified_at) values
  ('3041cccc-0000-0000-0000-0000000000a2', '3041aaaa-0000-0000-0000-0000000000a2', 'Back rehab', now(),
   '{"session_plan_id":"3041bbbb-0000-0000-0000-0000000000a1","session_checkin":{"label":"Back?","score":4}}',
   '2099-01-01T00:00:00Z');

select is(
  (select metadata ? 'session_checkin' from gym_workouts where id = '3041cccc-0000-0000-0000-0000000000a2'),
  false,
  'a runner without consent keeps no check-in: the key is stripped on write');
select is(
  (select metadata ->> 'session_plan_id' from gym_workouts where id = '3041cccc-0000-0000-0000-0000000000a2'),
  '3041bbbb-0000-0000-0000-0000000000a1',
  'the rest of the workout''s metadata is kept');
select ok(
  (select last_modified_at > '2099-01-01T00:00:00Z'::timestamptz
     from gym_workouts where id = '3041cccc-0000-0000-0000-0000000000a2'),
  'a stripped write moves last_modified_at past the clock the phone stamped');

set local "request.jwt.claims" = '{"sub":"3041aaaa-0000-0000-0000-0000000000a1","role":"authenticated"}';
select withdraw_health_data_consent();

reset role;
select is(
  (select metadata ? 'session_checkin' from gym_workouts where id = '3041cccc-0000-0000-0000-0000000000a1'),
  false,
  'withdrawing health-data consent clears the stored check-in');
select ok(
  (select last_modified_at > '2099-02-01T00:00:00Z'::timestamptz
     from gym_workouts where id = '3041cccc-0000-0000-0000-0000000000a1'),
  'the erase moves last_modified_at past the phone''s copy, so the phone takes the erased row');
select is(
  (select last_modified_at from gym_workouts where id = '3041cccc-0000-0000-0000-0000000000a3'),
  '2099-03-01T00:00:00Z'::timestamptz,
  'a workout with no check-in keeps its clock through the erase');

select * from finish();
rollback;
