-- Pins migrations 20280302100000 and 20280817100400 (decisions § 3106, § NUM-SRV6): what the Claude
-- connector's run tools read through definer functions.
--
--   1. mcp_hidden_run_counts counts only the caller's own activities from the
--      four left-out sources, in weeks and days of the runner's own zone and
--      week start, at most 200 days.
--   2. mcp_personal_records gives the best eligible run per distance, says
--      when a left-out activity is faster, keeps a distance with no eligible
--      run, and marks a typed-in time. With nothing left out it answers
--      exactly what the personal_records cache holds, and the refresher keeps
--      no second copy of the rule.
--   3. mcp_hand_entered_runs, mcp_run_laps and mcp_marked_done_workouts answer
--      for the caller's own rows only, and never for a left-out run.
--   4. A revoked grant reads nothing from any of them.
--   5. Only mcp_connector and service_role can call them; the private helpers
--      are callable by no client role.
begin;
select plan(32);
-- What each consent page opens is mcp_consent_page_test.sql's subject.
select tests.connector_on_newest_page();

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values
  ('3f000000-0000-4000-8000-0000000000a1', 'authenticated', 'authenticated', 'a@mcpr.local', '', now(), now()),
  ('3f000000-0000-4000-8000-0000000000b2', 'authenticated', 'authenticated', 'b@mcpr.local', '', now(), now());

select tests.confirm_consent();

insert into auth.sessions (id, user_id, created_at, updated_at)
values ('3f000000-0000-4000-8000-00000000005a', '3f000000-0000-4000-8000-0000000000a1', now(), now());

insert into user_settings (user_id, prefs) values
  ('3f000000-0000-4000-8000-0000000000a1', '{"week_start_day":"sunday","time_zone":"America/New_York"}'::jsonb);

-- 2026-03-01 is a Sunday. c1 starts Sunday 02:00 UTC, still Saturday the 28th
-- in New York, so it belongs to the week before.
insert into runs (id, user_id, started_at, distance_m, duration_s, source, metadata) values
  ('3f000000-0000-4000-8000-0000000000c1', '3f000000-0000-4000-8000-0000000000a1', '2026-03-01 02:00+00', 42195, 12000, 'garmin', '{"laps":[{"index":1,"start_offset_s":0,"distance_m":1000,"duration_s":280}]}'),
  ('3f000000-0000-4000-8000-0000000000c2', '3f000000-0000-4000-8000-0000000000a1', '2026-03-01 14:00+00', 10000, 2400, 'strava', '{"import_provenance":"manual"}'),
  ('3f000000-0000-4000-8000-0000000000c3', '3f000000-0000-4000-8000-0000000000a1', '2026-03-03 14:00+00', 3000, 900, 'healthkit', null),
  ('3f000000-0000-4000-8000-0000000000c4', '3f000000-0000-4000-8000-0000000000a1', '2026-03-04 14:00+00', 3000, 900, 'healthconnect', null),
  ('3f000000-0000-4000-8000-0000000000c5', '3f000000-0000-4000-8000-0000000000a1', '2026-03-05 14:00+00', 10000, 2700, 'app',
   '{"avg_bpm":150,"laps":[{"index":1,"start_offset_s":0,"distance_m":5000,"duration_s":1400,"avg_bpm":151},"junk",{"index":2,"start_offset_s":1400,"distance_m":5000,"duration_s":1300}]}'),
  ('3f000000-0000-4000-8000-0000000000c6', '3f000000-0000-4000-8000-0000000000a1', '2026-03-06 14:00+00', 5000, 1500, 'app', '{"manual_entry":true}'),
  ('3f000000-0000-4000-8000-0000000000c7', '3f000000-0000-4000-8000-0000000000a1', '2026-03-07 14:00+00', 5000, 1600, 'garmin', null),
  ('3f000000-0000-4000-8000-0000000000d1', '3f000000-0000-4000-8000-0000000000b2', '2026-03-03 14:00+00', 5000, 1000, 'garmin', null),
  ('3f000000-0000-4000-8000-0000000000d2', '3f000000-0000-4000-8000-0000000000b2', '2026-03-03 16:00+00', 5000, 1100, 'app',
   '{"manual_entry":true,"laps":[{"index":1,"start_offset_s":0,"distance_m":5000,"duration_s":1100}]}');

insert into training_plans (id, user_id, name, goal_event, goal_distance_m, start_date, end_date, days_per_week, status, is_template) values
  ('3f000000-0000-4000-8000-000000000001', '3f000000-0000-4000-8000-0000000000a1', 'A plan', 'distance_10k', 10000, '2026-03-01', '2026-03-07', 4, 'active', false),
  ('3f000000-0000-4000-8000-000000000002', '3f000000-0000-4000-8000-0000000000b2', 'B plan', 'distance_10k', 10000, '2026-03-01', '2026-03-07', 4, 'active', false);
insert into plan_weeks (id, plan_id, week_index, phase) values
  ('3f000000-0000-4000-8000-000000000011', '3f000000-0000-4000-8000-000000000001', 0, 'base'),
  ('3f000000-0000-4000-8000-000000000012', '3f000000-0000-4000-8000-000000000002', 0, 'base');
insert into plan_workouts (week_id, scheduled_date, kind, target_distance_m, manually_completed, completed_run_id) values
  ('3f000000-0000-4000-8000-000000000011', '2026-03-02', 'easy', 6000, true, null),
  ('3f000000-0000-4000-8000-000000000011', '2026-03-05', 'tempo', 10000, true, '3f000000-0000-4000-8000-0000000000c5'),
  ('3f000000-0000-4000-8000-000000000011', '2026-03-06', 'easy', 5000, false, null),
  ('3f000000-0000-4000-8000-000000000012', '2026-03-02', 'easy', 7000, true, null);

-- The cache as the refresher left it, read before dropping to the role.
create temp table cached on commit drop as
  select user_id, distance, best_time_s, achieved_at from personal_records
   where user_id in ('3f000000-0000-4000-8000-0000000000a1', '3f000000-0000-4000-8000-0000000000b2');
grant select on cached to mcp_connector;

select is((select best_time_s from cached where user_id = '3f000000-0000-4000-8000-0000000000a1' and distance = '10k'), 2400,
  'the cache still holds the fastest run whatever its source: the refresher ranks the same candidates');

grant usage on schema extensions to mcp_connector;
set local role mcp_connector;
set local "request.jwt.claims" = '{"sub":"3f000000-0000-4000-8000-0000000000a1","role":"mcp_connector","session_id":"3f000000-0000-4000-8000-00000000005a","client_id":"c1"}';

-- ── 1. Hidden counts ──
select results_eq(
  $$ select week_start, hidden_count from mcp_hidden_run_counts('2026-02-22', '2026-03-07') $$,
  $$ values ('2026-02-22'::date, 1), ('2026-03-01'::date, 4) $$,
  'hidden activities are counted per week, on the runner''s week start and zone, without the other runner''s');
select results_eq(
  $$ select week_start, hidden_count from mcp_hidden_run_counts('2026-03-02', '2026-03-03') $$,
  $$ values ('2026-03-01'::date, 1) $$,
  'both bounds are days, included');
select is((select sum(hidden_count)::int from mcp_hidden_run_counts('2020-01-01', '2026-03-07')), 5,
  'a longer window is cut to 200 days and still answers');
select results_eq(
  $$ select week_start, hidden_count from mcp_hidden_run_counts('2026-02-28', '2026-02-28') $$,
  $$ values ('2026-02-22'::date, 1) $$,
  'a run at 02:00 UTC on the 1st is on the 28th in New York');

-- ── 2. Records ──
select results_eq(
  $$ select distance, best_time_s, entered_by_hand, faster_hidden from mcp_personal_records() $$,
  $$ values ('10k'::text, 2700, false, true), ('5k'::text, 1500, true, false), ('marathon'::text, null::integer, false, true) $$,
  'the best eligible run stands in for a hidden record, a slower hidden run changes nothing, and a distance with none left keeps its row');
select is((select achieved_at from mcp_personal_records() where distance = '10k'), '2026-03-05 14:00+00'::timestamptz,
  'the eligible run''s own date');
select is((select achieved_at from mcp_personal_records() where distance = 'marathon'), null,
  'nothing about the hidden run but that it exists');

-- ── 3. By hand, laps, ticked workouts ──
select results_eq(
  $$ select run_id from mcp_hand_entered_runs(array[
       '3f000000-0000-4000-8000-0000000000c2', '3f000000-0000-4000-8000-0000000000c5',
       '3f000000-0000-4000-8000-0000000000c6', '3f000000-0000-4000-8000-0000000000d2']::uuid[]) $$,
  $$ values ('3f000000-0000-4000-8000-0000000000c6'::uuid) $$,
  'only the caller''s own typed-in run: not a recorded one, a hidden one or another runner''s');
select results_eq(
  $$ select lap from mcp_run_laps('3f000000-0000-4000-8000-0000000000c5') $$,
  $$ values ('{"index":1,"start_offset_s":0,"distance_m":5000,"duration_s":1400}'::jsonb),
            ('{"index":2,"start_offset_s":1400,"distance_m":5000,"duration_s":1300}'::jsonb) $$,
  'laps in order, four keys each: no heart rate, no malformed entry');
select is_empty($$ select * from mcp_run_laps('3f000000-0000-4000-8000-0000000000c6') $$, 'a run with no laps has none');
select is_empty($$ select * from mcp_run_laps('3f000000-0000-4000-8000-0000000000c1') $$, 'a hidden run''s laps are not returned');
select is_empty($$ select * from mcp_run_laps('3f000000-0000-4000-8000-0000000000d2') $$, 'another runner''s laps are not returned');
select results_eq(
  $$ select scheduled_date, kind, target_distance_m from mcp_marked_done_workouts('2026-03-01', '2026-03-07') $$,
  $$ values ('2026-03-02'::date, 'easy'::text, 6000::double precision) $$,
  'only the caller''s workout ticked done with no linked run');
select is_empty($$ select * from mcp_marked_done_workouts('2026-03-03', '2026-03-07') $$, 'outside the window, nothing');

select throws_ok($$ select * from private.personal_record_candidates('3f000000-0000-4000-8000-0000000000b2') $$, '42501', null,
  'the role cannot rank another runner''s records');

-- ── 4. The tables themselves, as a token calling the API directly reads them ──
select results_eq(
  $$ select id from runs order by started_at $$,
  $$ values ('3f000000-0000-4000-8000-0000000000c5'::uuid), ('3f000000-0000-4000-8000-0000000000c6'::uuid) $$,
  'the runs policy leaves out the four sources the tools leave out');
select results_eq(
  $$ select distance, best_time_s from mcp_personal_records() where best_time_s is not null order by distance $$,
  $$ values ('10k'::text, 2700), ('5k', 1500) $$,
  'a record set in a left-out run is not readable either');
select throws_ok($$ select distance from personal_records $$, '42501', null,
  'and the cache, which holds it, is refused outright');
reset role;
grant select (distance, best_time_s) on personal_records to mcp_connector;
set local role mcp_connector;
select results_eq(
  $$ select distance, best_time_s from personal_records order by distance $$,
  $$ values ('5k'::text, 1500) $$,
  'and with the column granted again its policy would still leave that record out');
reset role;
revoke select (distance, best_time_s) on personal_records from mcp_connector;

-- ── 5. A revoked grant ──
reset role;
delete from auth.sessions where id = '3f000000-0000-4000-8000-00000000005a';
set local role mcp_connector;
select is_empty($$ select * from mcp_hidden_run_counts('2026-02-22', '2026-03-07') $$, 'revoked: no hidden counts');
select is_empty($$ select * from mcp_personal_records() $$, 'revoked: no records');
select is_empty($$ select * from mcp_hand_entered_runs(array['3f000000-0000-4000-8000-0000000000c6']::uuid[]) $$, 'revoked: no typed-in runs');
select is_empty($$ select * from mcp_run_laps('3f000000-0000-4000-8000-0000000000c5') $$, 'revoked: no laps');
select is_empty($$ select * from mcp_marked_done_workouts('2026-03-01', '2026-03-07') $$, 'revoked: no ticked workouts');

-- With nothing hidden, the function and the cache agree row for row.
reset role;
delete from runs where user_id = '3f000000-0000-4000-8000-0000000000a1' and source in ('garmin', 'strava', 'healthkit', 'healthconnect');
insert into auth.sessions (id, user_id, created_at, updated_at)
values ('3f000000-0000-4000-8000-00000000005a', '3f000000-0000-4000-8000-0000000000a1', now(), now());
create temporary table cached_after as
  select distance, best_time_s, achieved_at from personal_records
   where user_id = '3f000000-0000-4000-8000-0000000000a1';
grant select on cached_after to mcp_connector;
set local role mcp_connector;
select results_eq(
  $$ select distance, best_time_s, achieved_at from mcp_personal_records() order by 1 $$,
  $$ select distance, best_time_s, achieved_at from cached_after order by 1 $$,
  'with no hidden run the answer is the personal_records cache');

-- ── 5. Grants ──
reset role;
select ok(
  (select p.prosrc like '%private.personal_record_candidates(%' and p.prosrc not like '%fastest_5k_s%'
     from pg_proc p where p.oid = 'public.refresh_personal_records_for_user(uuid)'::regprocedure),
  'the cache refresher ranks private.personal_record_candidates, not a copy of its rule');
select is(
  array(select r from unnest(array['anon', 'authenticated', 'mcp_connector', 'service_role']) r
         where has_function_privilege(r, f.sig, 'execute') order by r),
  array['mcp_connector', 'service_role'],
  f.sig || ' is callable by mcp_connector and service_role only')
from (values
  ('public.mcp_hidden_run_counts(date, date)'),
  ('public.mcp_personal_records()'),
  ('public.mcp_hand_entered_runs(uuid[])'),
  ('public.mcp_run_laps(uuid)'),
  ('public.mcp_marked_done_workouts(date, date)')) f(sig);

select * from finish();
rollback;
