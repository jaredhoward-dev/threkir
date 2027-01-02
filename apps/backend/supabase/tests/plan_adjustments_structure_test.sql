-- Pins `structure_from` of apply_plan_adjustment (migrations 20280731100200
-- and 20280806100000, issue #1753; 20280816100000 for the eased week,
-- 20280902100000 for an easy or long run's own steps): a day that takes over a missed key
-- session gets that session's own targets, read from the stored row and never
-- from the call; a shorter day gets fewer of its repeats or less of its
-- steady distance, and stays easy when too little fits; the record
-- lets revert_plan_adjustment put the day back; and a call cannot name
-- anything but a missed key session of the same week and kind (stale), or
-- take one without becoming a key session (22023).

begin;
select plan(93);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values
  ('ad4ad4ad-0000-0000-0000-000000000001', 'authenticated', 'authenticated', 'structure-owner@padj.local', '', now(), now())
on conflict (id) do nothing;
insert into user_profiles (id, display_name, subscription_tier, health_data_consent_at) values
  ('ad4ad4ad-0000-0000-0000-000000000001', 'Structure Owner', 'pro', now())
on conflict (id) do update set health_data_consent_at = excluded.health_data_consent_at;
insert into user_settings (user_id, prefs) values
  ('ad4ad4ad-0000-0000-0000-000000000001', '{"time_zone":"UTC"}')
on conflict (user_id) do update set prefs = excluded.prefs;

-- t0 is today in UTC, the runner's saved zone. Week 0 began four days ago
-- and ends the day after tomorrow.
create temp table padj_day on commit drop as
  select (now() at time zone 'UTC')::date as t0;
grant select on padj_day to authenticated;

insert into training_plans (id, user_id, name, goal_event, goal_distance_m, start_date, end_date, days_per_week, status, is_template, is_public_template)
select 'b3adb3ad-0000-0000-0000-000000000001', 'ad4ad4ad-0000-0000-0000-000000000001', 'Structure', 'distance_10k', 10000,
       t0 - 4, t0 + 16, 5, 'active', false, false
from padj_day;

insert into plan_weeks (id, plan_id, week_index, phase, target_volume_m) values
  ('c3adc3ad-0000-0000-0000-000000000000', 'b3adb3ad-0000-0000-0000-000000000001', 0, 'build', 43000),
  ('c3adc3ad-0000-0000-0000-000000000001', 'b3adb3ad-0000-0000-0000-000000000001', 1, 'build', 16000),
  ('c3adc3ad-0000-0000-0000-000000000002', 'b3adb3ad-0000-0000-0000-000000000001', 2, 'taper', 5000);

-- 07 was run. 08 (timed, no distance) and 01 are the missed tempo sessions.
-- 02 was skipped. 03 and 04 are the easy days still ahead, 05 a tempo still
-- ahead, 11 a tempo of the next week.
insert into plan_workouts (
  id, week_id, scheduled_date, kind, target_distance_m, target_duration_seconds, pace_zone,
  target_pace_sec_per_km, target_pace_tolerance_sec, target_hr_min_bpm, target_hr_max_bpm,
  target_rpe_min, target_rpe_max, structure)
select v.id, v.week_id, t0 + v.off, v.kind::workout_kind, v.m, v.secs, v.zone,
       v.pace, v.tol, v.hr0, v.hr1, v.rpe0, v.rpe1, v.steps::jsonb
from padj_day, (values
  ('d3add3ad-0000-0000-0000-000000000007'::uuid, 'c3adc3ad-0000-0000-0000-000000000000'::uuid, -4, 'tempo', 8000::numeric, 2240::int, 'T'::text, 280::int, 5::int, 160::int, 175::int, 7::int, 8::int,
    '{"steady":{"distance_m":8000,"pace_sec_per_km":280}}'::text),
  ('d3add3ad-0000-0000-0000-000000000008'::uuid, 'c3adc3ad-0000-0000-0000-000000000000'::uuid, -3, 'tempo', null, 2400, 'T', 305, 10, 150, 165, 6, 7,
    '{"steady":{"duration_s":2400,"pace_sec_per_km":305}}'),
  ('d3add3ad-0000-0000-0000-000000000001'::uuid, 'c3adc3ad-0000-0000-0000-000000000000'::uuid, -2, 'tempo', 8000, 2400, 'T', 300, 10, 150, 165, 6, 7,
    '{"warmup":{"distance_m":2000,"pace":"easy"},"steady":{"distance_m":5000,"pace_sec_per_km":300},"cooldown":{"distance_m":1000,"pace":"easy"}}'),
  ('d3add3ad-0000-0000-0000-000000000002'::uuid, 'c3adc3ad-0000-0000-0000-000000000000'::uuid, -1, 'interval', 6000, null, 'I', 270, null, null, null, null, null,
    '{"repeats":{"count":6,"distance_m":800,"pace_sec_per_km":270,"recovery_distance_m":200,"recovery_pace":"jog"}}'),
  ('d3add3ad-0000-0000-0000-000000000003'::uuid, 'c3adc3ad-0000-0000-0000-000000000000'::uuid, 0, 'easy', 8000, 2880, 'E', 360, null, null, null, null, null, null),
  ('d3add3ad-0000-0000-0000-000000000004'::uuid, 'c3adc3ad-0000-0000-0000-000000000000'::uuid, 1, 'easy', 6000, null, 'E', 360, null, null, null, null, null, null),
  ('d3add3ad-0000-0000-0000-000000000005'::uuid, 'c3adc3ad-0000-0000-0000-000000000000'::uuid, 2, 'tempo', 8000, null, 'T', 320, null, null, null, null, null, null),
  ('d3add3ad-0000-0000-0000-000000000010'::uuid, 'c3adc3ad-0000-0000-0000-000000000001'::uuid, 4, 'easy', 8000, null, 'E', 360, null, null, null, null, null, null),
  ('d3add3ad-0000-0000-0000-000000000011'::uuid, 'c3adc3ad-0000-0000-0000-000000000001'::uuid, 5, 'tempo', 8000, null, 'T', 290, null, null, null, null, null, null)
) as v(id, week_id, off, kind, m, secs, zone, pace, tol, hr0, hr1, rpe0, rpe1, steps);

update plan_workouts set manually_completed = true, completed_at = now()
 where id = 'd3add3ad-0000-0000-0000-000000000007';
update plan_workouts set skipped_at = now()
 where id = 'd3add3ad-0000-0000-0000-000000000002';

-- One change of workout `p_id`, taking over the session `p_from` when given.
create function pg_temp.ch(
  p_id text, p_off int, p_kind0 text, p_m0 numeric, p_kind1 text, p_m1 numeric, p_from jsonb default null
) returns jsonb language sql as $$
  select jsonb_build_object(
    'workout_id', 'd3add3ad-0000-0000-0000-0000000000' || p_id,
    'reason', 'move_key_session',
    'before', jsonb_build_object('scheduled_date', t0 + p_off, 'kind', p_kind0, 'target_distance_m', p_m0),
    'after', jsonb_build_object('scheduled_date', t0 + p_off, 'kind', p_kind1, 'target_distance_m', p_m1))
    || case when p_from is null then '{}'::jsonb else jsonb_build_object('structure_from', p_from) end
  from padj_day;
$$;

create function pg_temp.src(p_id text) returns jsonb language sql as $$
  select to_jsonb('d3add3ad-0000-0000-0000-0000000000' || p_id);
$$;

-- "day offset:kind:distance:duration:zone:pace:tolerance:hr:rpe" of a workout.
create function pg_temp.shape(p_id text) returns text language sql as $$
  select concat_ws(':',
    (wo.scheduled_date - t0)::text, wo.kind::text,
    coalesce(wo.target_distance_m::text, '-'), coalesce(wo.target_duration_seconds::text, '-'),
    coalesce(wo.pace_zone, '-'), coalesce(wo.target_pace_sec_per_km::text, '-'),
    coalesce(wo.target_pace_tolerance_sec::text, '-'),
    coalesce(wo.target_hr_min_bpm::text, '-') || '-' || coalesce(wo.target_hr_max_bpm::text, '-'),
    coalesce(wo.target_rpe_min::text, '-') || '-' || coalesce(wo.target_rpe_max::text, '-'))
  from plan_workouts wo, padj_day
  where wo.id::text = 'd3add3ad-0000-0000-0000-0000000000' || p_id;
$$;

create function pg_temp.steps(p_id text) returns jsonb language sql as $$
  select wo.structure from plan_workouts wo
  where wo.id::text = 'd3add3ad-0000-0000-0000-0000000000' || p_id;
$$;

create temp table padj_ids (label text primary key, id uuid) on commit drop;
grant select, insert on padj_ids to authenticated;

select tests.confirm_consent();

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"ad4ad4ad-0000-0000-0000-000000000001","role":"authenticated"}';

-- ── The whole session moves at its full distance ───────────────────────────
insert into padj_ids
select 'whole', apply_plan_adjustment('b3adb3ad-0000-0000-0000-000000000001', 'missed_session', 0, 'w0-whole',
  jsonb_build_array(pg_temp.ch('03', 0, 'easy', 8000, 'tempo', 8000, pg_temp.src('01'))));

select isnt(
  (select id from padj_ids where label = 'whole'),
  null,
  'an easy day takes over the missed tempo'
);
select is(
  pg_temp.shape('03'),
  '0:tempo:8000.00:2400:T:300:10:150-165:6-7',
  'with the missed session''s duration, zone, pace, heart-rate and effort targets'
);
select is(
  pg_temp.steps('03'),
  pg_temp.steps('01'),
  'and its steps'
);
select is(
  pg_temp.shape('01'),
  '-2:tempo:8000.00:2400:T:300:10:150-165:6-7',
  'the missed session itself is not written'
);
select is(
  (select pa.changes->0->>'structure_from' from plan_adjustments pa
   where pa.id = (select id from padj_ids where label = 'whole')),
  'd3add3ad-0000-0000-0000-000000000001',
  'the record names the session the day took over'
);
select is(
  (select concat_ws(':', pa.changes->0->'restore'->>'pace_zone',
                    pa.changes->0->'restore'->>'target_pace_sec_per_km',
                    pa.changes->0->'restore'->>'target_duration_seconds')
   from plan_adjustments pa
   where pa.id = (select id from padj_ids where label = 'whole')),
  'E:360:2880',
  'and keeps the targets the day had'
);
select is(
  revert_plan_adjustment((select id from padj_ids where label = 'whole')),
  1,
  'reverting the full-distance move puts the day back'
);
select is(
  pg_temp.shape('03'),
  '0:easy:8000.00:2880:E:360:-:---:---',
  'as the easy run it was, with its own targets'
);
select is(
  pg_temp.steps('03'),
  null::jsonb,
  'and no steps'
);
select is(
  pg_temp.shape('01') || ' ' || (pg_temp.steps('01')->'steady'->>'distance_m'),
  '-2:tempo:8000.00:2400:T:300:10:150-165:6-7 5000',
  'the missed session is as it was after the revert too'
);

-- ── A shorter day takes less of the steady part ────────────────────────────
insert into padj_ids
select 'short', apply_plan_adjustment('b3adb3ad-0000-0000-0000-000000000001', 'missed_session', 0, 'w0-short',
  jsonb_build_array(pg_temp.ch('04', 1, 'easy', 6000, 'tempo', 6000, pg_temp.src('01'))));

select is(
  pg_temp.shape('04'),
  '1:tempo:6000.00:-:T:300:10:150-165:6-7',
  'a day shorter than the missed session takes its paces and no duration'
);
select is(
  pg_temp.steps('04'),
  jsonb_set(pg_temp.steps('01'), '{steady,distance_m}', '3000'),
  'and its steps, with the steady part cut to the day'
);
select is(
  revert_plan_adjustment((select id from padj_ids where label = 'short')),
  1,
  'reverting the shortened move puts the day back'
);
select is(
  pg_temp.shape('04'),
  '1:easy:6000.00:-:E:360:-:---:---',
  'with the easy pace it had'
);
select is(pg_temp.steps('04'), null::jsonb, 'and still no steps');

-- ── A change that names no session ─────────────────────────────────────────
insert into padj_ids
select 'plain', apply_plan_adjustment('b3adb3ad-0000-0000-0000-000000000001', 'missed_days', 0, 'w0-plain',
  jsonb_build_array(pg_temp.ch('04', 1, 'easy', 6000, 'easy', 4000)));

select is(
  (select pa.changes->0 ? 'structure_from' from plan_adjustments pa
   where pa.id = (select id from padj_ids where label = 'plain')),
  false,
  'a change that takes over no session records none'
);

-- ── What a call may not name ───────────────────────────────────────────────
select throws_ok(
  $$ select apply_plan_adjustment('b3adb3ad-0000-0000-0000-000000000001', 'missed_session', 0, 'w0-kind',
       jsonb_build_array(pg_temp.ch('03', 0, 'easy', 8000, 'interval', 8000, pg_temp.src('01')))) $$,
  'PADJ3', 'stale',
  'a session of another kind than the day becomes is refused'
);
select throws_ok(
  $$ select apply_plan_adjustment('b3adb3ad-0000-0000-0000-000000000001', 'missed_session', 0, 'w0-skipped',
       jsonb_build_array(pg_temp.ch('03', 0, 'easy', 8000, 'interval', 6000, pg_temp.src('02')))) $$,
  'PADJ3', 'stale',
  'a skipped session is refused'
);
select throws_ok(
  $$ select apply_plan_adjustment('b3adb3ad-0000-0000-0000-000000000001', 'missed_session', 0, 'w0-done',
       jsonb_build_array(pg_temp.ch('03', 0, 'easy', 8000, 'tempo', 8000, pg_temp.src('07')))) $$,
  'PADJ3', 'stale',
  'a session that was run, and was faster, is refused'
);
select throws_ok(
  $$ select apply_plan_adjustment('b3adb3ad-0000-0000-0000-000000000001', 'missed_session', 0, 'w0-ahead',
       jsonb_build_array(pg_temp.ch('03', 0, 'easy', 8000, 'tempo', 8000, pg_temp.src('05')))) $$,
  'PADJ3', 'stale',
  'a session still ahead is refused'
);
select throws_ok(
  $$ select apply_plan_adjustment('b3adb3ad-0000-0000-0000-000000000001', 'missed_session', 1, 'w1-other-week',
       jsonb_build_array(pg_temp.ch('10', 4, 'easy', 8000, 'tempo', 8000, pg_temp.src('01')))) $$,
  'PADJ3', 'stale',
  'a missed session of another plan week is refused'
);
select throws_ok(
  $$ select apply_plan_adjustment('b3adb3ad-0000-0000-0000-000000000001', 'missed_session', 0, 'w0-same-kind',
       jsonb_build_array(pg_temp.ch('05', 2, 'tempo', 8000, 'tempo', 8000, pg_temp.src('01')))) $$,
  '22023', 'apply_plan_adjustment: workout d3add3ad-0000-0000-0000-000000000005 takes a session without becoming a key session',
  'a session that keeps its kind cannot take a faster one''s paces'
);
select throws_ok(
  $$ select apply_plan_adjustment('b3adb3ad-0000-0000-0000-000000000001', 'missed_session', 0, 'w0-self',
       jsonb_build_array(pg_temp.ch('03', 0, 'easy', 8000, 'tempo', 8000, pg_temp.src('03')))) $$,
  '22023', 'apply_plan_adjustment: workout d3add3ad-0000-0000-0000-000000000003 takes a session without becoming a key session',
  'a day cannot name itself'
);
select throws_ok(
  $$ select apply_plan_adjustment('b3adb3ad-0000-0000-0000-000000000001', 'missed_session', 0, 'w0-twice',
       jsonb_build_array(
         pg_temp.ch('03', 0, 'easy', 8000, 'tempo', 8000, pg_temp.src('01')),
         pg_temp.ch('04', 1, 'easy', 4000, 'tempo', 4000, pg_temp.src('01')))) $$,
  '22023', 'apply_plan_adjustment: session d3add3ad-0000-0000-0000-000000000001 is taken twice',
  'one missed session cannot be taken by two days'
);
select throws_ok(
  $$ select apply_plan_adjustment('b3adb3ad-0000-0000-0000-000000000001', 'missed_session', 0, 'w0-not-id',
       jsonb_build_array(pg_temp.ch('03', 0, 'easy', 8000, 'tempo', 8000, '{"target_pace_sec_per_km":200}'::jsonb))) $$,
  '22023', 'apply_plan_adjustment: workout d3add3ad-0000-0000-0000-000000000003 names a session that is not an id',
  'targets sent in place of a session id are refused'
);

-- ── A session the day cannot take ──────────────────────────────────────────
select throws_ok(
  $$ select apply_plan_adjustment('b3adb3ad-0000-0000-0000-000000000001', 'missed_session', 0, 'w0-timed',
       jsonb_build_array(pg_temp.ch('03', 0, 'easy', 8000, 'tempo', 8000, pg_temp.src('08')))) $$,
  'PADJ3', 'stale',
  'a missed session with no distance cannot be measured against the day'
);
select throws_ok(
  $$ select apply_plan_adjustment('b3adb3ad-0000-0000-0000-000000000001', 'missed_session', 0, 'w0-too-short',
       jsonb_build_array(pg_temp.ch('04', 1, 'easy', 4000, 'tempo', 4000, pg_temp.src('01')))) $$,
  'PADJ3', 'stale',
  'a day that holds less than half of the steady part is refused'
);
select is(
  pg_temp.shape('04'),
  '1:easy:4000.00:-:E:360:-:---:---',
  'and stays the easy run it was, paces included'
);

-- ── Intervals on a shorter day lose repeats ────────────────────────────────
reset role;
update plan_workouts set kind = 'interval', target_distance_m = 10000, target_duration_seconds = 3300,
  pace_zone = 'I', target_pace_sec_per_km = 270, target_pace_tolerance_sec = 5,
  structure = '{"warmup":{"distance_m":1500,"pace":"easy"},"repeats":{"count":5,"distance_m":1000,"pace_sec_per_km":270,"recovery_distance_m":400,"recovery_pace":"jog"},"cooldown":{"distance_m":1500,"pace":"easy"}}'
 where id = 'd3add3ad-0000-0000-0000-000000000008';
set local role authenticated;

insert into padj_ids
select 'reps', apply_plan_adjustment('b3adb3ad-0000-0000-0000-000000000001', 'missed_session', 0, 'w0-reps',
  jsonb_build_array(pg_temp.ch('03', 0, 'easy', 8000, 'interval', 8000, pg_temp.src('08'))));

select is(
  pg_temp.shape('03'),
  '0:interval:7200.00:-:I:270:5:150-165:6-7',
  'the day runs what the kept repeats add up to, not the distance the call sent'
);
select is(
  pg_temp.steps('03'),
  jsonb_set(pg_temp.steps('08'), '{repeats,count}', '3'),
  'with three of the five repeats and everything else as it was'
);
select is(
  (select (pa.changes->0->'after'->>'target_distance_m')::numeric from plan_adjustments pa
   where pa.id = (select id from padj_ids where label = 'reps')),
  7200::numeric,
  'the record the card reads holds the stored distance'
);
select is(
  revert_plan_adjustment((select id from padj_ids where label = 'reps')),
  1,
  'reverting puts the day back'
);
select is(
  pg_temp.shape('03') || ' ' || coalesce(pg_temp.steps('03')::text, 'no steps'),
  '0:easy:8000.00:2880:E:360:-:---:--- no steps',
  'exactly as it was'
);
select is(
  pg_temp.steps('08')->'repeats'->>'count',
  '5',
  'and the missed session keeps its five'
);
select throws_ok(
  $$ select apply_plan_adjustment('b3adb3ad-0000-0000-0000-000000000001', 'missed_session', 0, 'w0-two-reps',
       jsonb_build_array(pg_temp.ch('04', 1, 'easy', 4000, 'interval', 4000, pg_temp.src('08')))) $$,
  'PADJ3', 'stale',
  'a day too short for enough repeats is refused'
);
select is(
  (select count(*)::int from plan_adjustments where occurrence_key in ('w0-timed', 'w0-too-short', 'w0-two-reps')),
  0,
  'and a refused day leaves no record'
);

-- ── Steps saved before the table checked them ──────────────────────────────
-- 08 holds the older spelling of its repeats and 04 an older spelling of its
-- strides, neither of which can be written today.
reset role;
alter table plan_workouts disable trigger plan_workouts_check_structure;
update plan_workouts set structure =
  '{"warmup":{"distance_m":1500,"pace":"easy"},"repeats":{"count":5,"rep":{"distance_m":1000,"pace_sec_per_km":270},"recovery":{"distance_m":400,"pace":"jog"}},"cooldown":{"distance_m":1500,"pace":"easy"}}'
 where id = 'd3add3ad-0000-0000-0000-000000000008';
update plan_workouts set target_distance_m = 10000, structure =
  '{"repeats":{"count":4,"rep":{"distance_m":100}},"note":"strides"}'
 where id = 'd3add3ad-0000-0000-0000-000000000004';
alter table plan_workouts enable trigger plan_workouts_check_structure;
set local role authenticated;

insert into padj_ids
select 'older', apply_plan_adjustment('b3adb3ad-0000-0000-0000-000000000001', 'missed_session', 0, 'w0-older',
  jsonb_build_array(pg_temp.ch('04', 1, 'easy', 10000, 'interval', 10000, pg_temp.src('08'))));
select is(
  pg_temp.shape('04') || ' ' || coalesce(pg_temp.steps('04')::text, 'no steps'),
  '1:interval:10000.00:3300:I:270:5:150-165:6-7 '
    || '{"warmup":{"distance_m":1500,"pace":"easy"},"repeats":{"count":5,"distance_m":1000,"pace_sec_per_km":270,"recovery_distance_m":400,"recovery_pace":"jog"},"cooldown":{"distance_m":1500,"pace":"easy"}}'::jsonb::text,
  'a full-length day keeps the intervals of a session in the older spelling'
);
select is(
  revert_plan_adjustment((select id from padj_ids where label = 'older')),
  1,
  'a day that had steps in an older spelling can be put back'
);
select is(
  pg_temp.shape('04') || ' ' || coalesce(pg_temp.steps('04')::text, 'no steps'),
  '1:easy:10000.00:-:E:360:-:---:--- ' || '{"repeats":{"count":4,"distance_m":100}}'::jsonb::text,
  'with the same steps in the form the table takes'
);

-- Steps no client can run: they fit no day, and a day that had them is put
-- back without them.
reset role;
alter table plan_workouts disable trigger plan_workouts_check_structure;
update plan_workouts set structure = '{"reps":5}'
 where id in ('d3add3ad-0000-0000-0000-000000000008', 'd3add3ad-0000-0000-0000-000000000004');
alter table plan_workouts enable trigger plan_workouts_check_structure;
set local role authenticated;
select throws_ok(
  $$ select apply_plan_adjustment('b3adb3ad-0000-0000-0000-000000000001', 'missed_session', 0, 'w0-broken',
       jsonb_build_array(pg_temp.ch('04', 1, 'easy', 10000, 'interval', 10000, pg_temp.src('08')))) $$,
  'PADJ3', 'stale',
  'a session whose steps cannot be read is refused on a full-length day too'
);
insert into padj_ids
select 'broken', apply_plan_adjustment('b3adb3ad-0000-0000-0000-000000000001', 'missed_days', 0, 'w0-broken-day',
  jsonb_build_array(pg_temp.ch('04', 1, 'easy', 10000, 'easy', 9000)));
select is(
  revert_plan_adjustment((select id from padj_ids where label = 'broken')),
  1,
  'a day that had unreadable steps can be put back'
);
select is(
  pg_temp.shape('04') || ' ' || coalesce(pg_temp.steps('04')::text, 'no steps'),
  '1:easy:10000.00:-:E:360:-:---:--- no steps',
  'at its own distance and pace'
);
-- An adjustment recorded before steps were stored in the form the table takes.
insert into padj_ids
select 'older record', apply_plan_adjustment('b3adb3ad-0000-0000-0000-000000000001', 'missed_days', 0, 'w0-older-record',
  jsonb_build_array(pg_temp.ch('04', 1, 'easy', 10000, 'easy', 9000)));
reset role;
update plan_adjustments
   set changes = jsonb_set(changes, '{0,restore,structure}',
     '{"repeats":{"count":4,"rep":{"distance_m":100},"recovery":{}}}')
 where id = (select id from padj_ids where label = 'older record');
set local role authenticated;
select is(
  revert_plan_adjustment((select id from padj_ids where label = 'older record')),
  1,
  'an adjustment recorded with older steps can still be undone'
);
select is(
  pg_temp.steps('04'),
  '{"repeats":{"count":4,"distance_m":100}}'::jsonb,
  'and its steps come back in the form the table takes'
);
reset role;
update plan_workouts set target_distance_m = 4000 where id = 'd3add3ad-0000-0000-0000-000000000004';
update plan_workouts set structure =
  '{"warmup":{"distance_m":1500,"pace":"easy"},"repeats":{"count":5,"distance_m":1000,"pace_sec_per_km":270,"recovery_distance_m":400,"recovery_pace":"jog"},"cooldown":{"distance_m":1500,"pace":"easy"}}'
 where id = 'd3add3ad-0000-0000-0000-000000000008';
set local role authenticated;

-- The distance freed for another run is counted from what is stored, so a
-- call that understates the session cannot spend the difference elsewhere.
select throws_ok(
  $$ select apply_plan_adjustment('b3adb3ad-0000-0000-0000-000000000001', 'missed_session', 0, 'w0-understated',
       jsonb_build_array(
         pg_temp.ch('03', 0, 'easy', 8000, 'interval', 3000, pg_temp.src('08')),
         pg_temp.ch('04', 1, 'easy', 4000, 'easy', 9000))) $$,
  '22023', 'apply_plan_adjustment: the changes add distance',
  'an understated session distance frees nothing for another run'
);

-- ── Targets the call sends are not read ────────────────────────────────────
insert into padj_ids
select 'smuggle', apply_plan_adjustment('b3adb3ad-0000-0000-0000-000000000001', 'missed_session', 0, 'w0-smuggle',
  jsonb_build_array(jsonb_set(
    pg_temp.ch('03', 0, 'easy', 8000, 'tempo', 8000, pg_temp.src('01')),
    '{after}',
    pg_temp.ch('03', 0, 'easy', 8000, 'tempo', 8000)->'after' || jsonb_build_object(
      'target_pace_sec_per_km', 200,
      'pace_zone', 'R',
      'target_duration_seconds', 9000,
      'structure', '{"repeats":{"count":30,"distance_m":1000,"pace_sec_per_km":200,"recovery_distance_m":0,"recovery_pace":"jog"}}'::jsonb))));

select is(
  pg_temp.shape('03'),
  '0:tempo:8000.00:2400:T:300:10:150-165:6-7',
  'a faster pace and a longer duration sent in the call are ignored'
);
select is(
  pg_temp.steps('03'),
  pg_temp.steps('01'),
  'and so are harder steps: the day holds the missed session''s own'
);

-- ── Back from a pause, an eased key session keeps its steps ─────────────────
-- Gives 05 a session and forgets the eases before, which would leave it out.
reset role;
create function pg_temp.session(p_kind text, p_m numeric, p_steps text) returns void
language plpgsql security definer as $$
begin
  delete from public.plan_adjustments where trigger = 'pause_return';
  update public.plan_workouts set kind = p_kind::public.workout_kind, target_distance_m = p_m,
    target_duration_seconds = 3300, pace_zone = 'I', target_pace_sec_per_km = 270, target_pace_tolerance_sec = 5,
    target_hr_min_bpm = 150, target_hr_max_bpm = 165, target_rpe_min = 6, target_rpe_max = 7,
    structure = p_steps::jsonb
  where id = 'd3add3ad-0000-0000-0000-000000000005';
end;
$$;
set local role authenticated;
create function pg_temp.ease(p_kind0 text, p_m0 numeric, p_kind1 text, p_m1 numeric) returns uuid language sql as $$
  select apply_plan_adjustment('b3adb3ad-0000-0000-0000-000000000001', 'pause_return', 0, 'w0-eased',
    jsonb_build_array(pg_temp.ch('05', 2, p_kind0, p_m0, p_kind1, p_m1) || '{"reason":"ramp_after_pause"}'));
$$;
create function pg_temp.keep() returns int language sql as $$
  select revert_plan_adjustment((select id from plan_adjustments where occurrence_key = 'w0-eased'));
$$;
create temp table padj_steps on commit drop as select
  '{"warmup":{"distance_m":1500,"pace":"easy"},"repeats":{"count":5,"distance_m":1000,"pace_sec_per_km":270,"recovery_distance_m":400,"recovery_pace":"jog"},"cooldown":{"distance_m":1500,"pace":"easy"}}'::text as reps;
grant select on padj_steps to authenticated;

select pg_temp.session('interval', 10000, reps) from padj_steps;
select isnt(pg_temp.ease('interval', 10000, 'interval', 8500), null, 'an interval day is eased after a pause');
select is(pg_temp.shape('05'), '2:interval:7200.00:-:I:270:5:150-165:6-7',
  'it keeps its paces and runs what the kept repeats add up to');
select is(pg_temp.steps('05'), (select jsonb_set(reps::jsonb, '{repeats,count}', '3') from padj_steps),
  'with three of its five repeats');
select is(
  (select (pa.changes->0->'after'->>'target_distance_m')::numeric from plan_adjustments pa where pa.occurrence_key = 'w0-eased'),
  7200::numeric, 'and the record of the eased day holds that distance');
select is(pg_temp.keep(), 1, 'Keep the original week puts the eased session back');
select is(pg_temp.shape('05'), '2:interval:10000.00:3300:I:270:5:150-165:6-7', 'to the distance and time it had');
select is(pg_temp.steps('05'), (select reps::jsonb from padj_steps), 'with all five repeats');

select pg_temp.session('interval', 10000, reps) from padj_steps;
select isnt(pg_temp.ease('interval', 10000, 'interval', 5000), null, 'a released app halves the day after a layoff');
select is(pg_temp.shape('05') || ' ' || coalesce(pg_temp.steps('05')::text, 'no steps'),
  '2:easy:5000.00:-:-:-:-:---:--- no steps',
  'a day too short for its session is an easy run of that distance, without the interval pace');
select is(
  (select pa.changes->0->'after'->>'kind' from plan_adjustments pa where pa.occurrence_key = 'w0-eased'),
  'easy', 'and the record says so');
select is(pg_temp.keep(), 1, 'the easy run can be put back');
select is(pg_temp.shape('05') || ' ' || (pg_temp.steps('05')->'repeats'->>'count'),
  '2:interval:10000.00:3300:I:270:5:150-165:6-7 5', 'as the whole session it was');

select pg_temp.session('interval', 10000, reps) from padj_steps;
select isnt(pg_temp.ease('interval', 10000, 'easy', 5000), null, 'a day the app already made easy is taken as sent');

-- The engine's own figure for the same session (plan_auto_adjust.test.ts).
select pg_temp.session('tempo', 8046.72,
  '{"warmup":{"distance_m":1609.34,"pace":"easy"},"repeats":{"count":3,"distance_m":1609.34,"pace_sec_per_km":240},"cooldown":{"distance_m":1609.34,"pace":"easy"}}');
select pg_temp.ease('tempo', 8046.72, 'tempo', 6800);
select is(pg_temp.shape('05') || ' ' || (pg_temp.steps('05')->'repeats'->>'count'),
  '2:tempo:6437.37:-:I:270:5:150-165:6-7 2', 'a session in miles is cut as the engine cuts it');

select pg_temp.session('tempo', 8000, null);
select pg_temp.ease('tempo', 8000, 'tempo', 6800);
select is(pg_temp.shape('05'), '2:tempo:6800.00:-:I:270:5:150-165:6-7', 'a tempo with no steps runs the eased distance');

select pg_temp.session('interval', 10000, reps) from padj_steps;
select pg_temp.ease('interval', 10000, 'interval', 8500);
reset role;
update plan_workouts set structure = jsonb_set(structure, '{repeats,count}', '4')
 where id = 'd3add3ad-0000-0000-0000-000000000005';
set local role authenticated;
select is(pg_temp.keep(), 0, 'steps changed since are the runner''s and are not replaced');
select is(pg_temp.steps('05')->'repeats'->>'count', '4', 'so they stay');

-- A day that became easy and that the runner has given a target of their own.
create function pg_temp.edit(p_set text) returns void language plpgsql security definer as $$
begin
  execute 'update public.plan_workouts set ' || p_set || ' where id = ''d3add3ad-0000-0000-0000-000000000005''';
end;
$$;
select pg_temp.session('interval', 10000, reps) from padj_steps;
select pg_temp.ease('interval', 10000, 'interval', 5000);
select pg_temp.edit('target_pace_sec_per_km = 360');
select is(pg_temp.keep(), 0, 'a pace set since on the easy day is the runner''s and is not replaced');
select is(pg_temp.shape('05'), '2:easy:5000.00:-:-:360:-:---:---', 'so the day stays as they left it');
select pg_temp.session('interval', 10000, reps) from padj_steps;
select pg_temp.ease('interval', 10000, 'interval', 5000);
select pg_temp.edit('target_hr_min_bpm = 120, target_hr_max_bpm = 135');
select is(pg_temp.keep(), 0, 'nor is a heart rate');
select pg_temp.session('interval', 10000, reps) from padj_steps;
select pg_temp.ease('interval', 10000, 'interval', 5000);
select pg_temp.edit('target_rpe_min = 2, target_rpe_max = 3');
select is(pg_temp.keep(), 0, 'nor an effort');

-- ── An easy, long or recovery run keeps steps of its own ───────────────────
create temp table padj_own on commit drop as select
  '{"warmup":{"distance_m":15000,"pace":"easy"},"steady":{"distance_m":5000,"pace_sec_per_km":240}}'::text as finish,
  '{"warmup":{"distance_m":6800,"pace":"easy"},"repeats":{"count":6,"distance_m":100,"recovery_distance_m":100,"recovery_pace":"jog"}}'::text as strides;
grant select on padj_own to authenticated;

select pg_temp.session('long', 20000, finish) from padj_own;
select pg_temp.ease('long', 20000, 'long', 17000);
select is(pg_temp.shape('05') || ' ' || pg_temp.steps('05')::text,
  '2:long:17000.00:-:I:270:5:150-165:6-7 ' ||
  '{"steady": {"distance_m": 4200, "pace_sec_per_km": 240}, "warmup": {"pace": "easy", "distance_m": 12800}}',
  'an eased long run keeps its faster finish, no larger a share than it was');
select is(
  (select pa.changes->0->'steps' from plan_adjustments pa where pa.occurrence_key = 'w0-eased'),
  pg_temp.steps('05'), 'and the record holds the steps it wrote');
select is(pg_temp.keep(), 1, 'it can be put back');
select is(pg_temp.shape('05'), '2:long:20000.00:3300:I:270:5:150-165:6-7', 'at its own distance and time');
select is(pg_temp.steps('05'), (select finish::jsonb from padj_own), 'with the steps it had');

select pg_temp.session('recovery', 8000, strides) from padj_own;
select pg_temp.ease('recovery', 8000, 'recovery', 4000);
select is(pg_temp.steps('05'),
  '{"warmup":{"distance_m":3200,"pace":"easy"},"repeats":{"count":4,"distance_m":100,"recovery_distance_m":100,"recovery_pace":"jog"}}'::jsonb,
  'a halved recovery run keeps as many strides as fill a fifth of it');
select pg_temp.edit('structure = jsonb_set(structure, ''{repeats,count}'', ''3'')');
select is(pg_temp.keep(), 0, 'strides changed since are the runner''s and are not replaced');

select pg_temp.session('easy', 8000, '{"warmup":{"duration_s":600,"pace":"easy"},"repeats":{"count":6,"distance_m":100}}');
select pg_temp.ease('easy', 8000, 'easy', 6800);
select is(pg_temp.steps('05'), null::jsonb, 'steps that can''t be resized are cleared');
select is(pg_temp.keep(), 1, 'and come back');
select is(pg_temp.steps('05'),
  '{"warmup":{"duration_s":600,"pace":"easy"},"repeats":{"count":6,"distance_m":100}}'::jsonb, 'as they were');

select pg_temp.session('long', 20000, finish) from padj_own;
reset role;
update plan_workouts set kind = 'easy', target_distance_m = 8000, target_duration_seconds = null,
  pace_zone = null, target_pace_sec_per_km = 360, structure = (select strides::jsonb from padj_own)
 where id = 'd3add3ad-0000-0000-0000-000000000004';
set local role authenticated;
select apply_plan_adjustment('b3adb3ad-0000-0000-0000-000000000001', 'missed_long_run', 0, 'w0-longer',
  jsonb_build_array(pg_temp.ch('05', 2, 'long', 20000, 'long', 21000), pg_temp.ch('04', 1, 'easy', 8000, 'easy', 7000)));
select is(pg_temp.steps('05'), (select jsonb_set(finish::jsonb, '{warmup,distance_m}', '16000') from padj_own),
  'a longer long run adds easy distance and leaves its finish alone');
select is(pg_temp.steps('04'), (select jsonb_set(strides::jsonb, '{warmup,distance_m}', '5800') from padj_own),
  'and the easy run that pays for it keeps its strides');
select is(revert_plan_adjustment((select id from plan_adjustments where occurrence_key = 'w0-longer')), 2, 'both go back');
select is(jsonb_build_array(pg_temp.steps('05'), pg_temp.steps('04')),
  (select jsonb_build_array(finish::jsonb, strides::jsonb) from padj_own), 'with the steps they had');

-- Heart-rate prescription switched off between the ease and the put back.
reset role;
create function pg_temp.hr_flag(p_on boolean) returns void language sql security definer as $$
  update private.feature_flags set enabled = p_on where name = 'hr_prescription';
$$;
set local role authenticated;
select pg_temp.session('interval', 10000, reps) from padj_steps;
select pg_temp.ease('interval', 10000, 'interval', 5000);
select pg_temp.hr_flag(false);
select is(pg_temp.keep(), 1, 'with heart-rate prescription off the session still goes back');
select is(pg_temp.shape('05'), '2:interval:10000.00:3300:I:270:5:---:6-7', 'without its heart-rate targets');
select pg_temp.hr_flag(true);

-- A missed session that has targets is taken by a day while it is off.
reset role;
update plan_workouts set kind = 'easy', target_distance_m = 8000, target_duration_seconds = null, structure = null,
  pace_zone = null, target_pace_sec_per_km = null, target_pace_tolerance_sec = null,
  target_hr_min_bpm = null, target_hr_max_bpm = null, target_rpe_min = null, target_rpe_max = null
 where id = 'd3add3ad-0000-0000-0000-000000000003';
select pg_temp.hr_flag(false);
set local role authenticated;
select lives_ok($$
  select apply_plan_adjustment('b3adb3ad-0000-0000-0000-000000000001', 'missed_session', 0, 'w0-hr-off',
    jsonb_build_array(pg_temp.ch('03', 0, 'easy', 8000, 'tempo', 8000, pg_temp.src('01')))) $$,
  'a missed session with heart-rate targets can be moved while prescription is off');
select is(pg_temp.shape('03'), '0:tempo:8000.00:2400:T:300:10:---:6-7', 'and arrives without them');
select pg_temp.hr_flag(true);

-- Consent withdrawn between the ease and the put back.
select pg_temp.session('interval', 10000, reps) from padj_steps;
select pg_temp.ease('interval', 10000, 'interval', 5000);
select is((select pa.changes->0->'restore'->>'target_hr_max_bpm' from plan_adjustments pa where pa.occurrence_key = 'w0-eased'),
  '165', 'the record holds the heart-rate targets while consent stands');
create temp table padj_kept on commit drop as
  select changes #- '{0,restore,target_hr_min_bpm}' #- '{0,restore,target_hr_max_bpm}' as changes
  from plan_adjustments where occurrence_key = 'w0-eased';
select withdraw_health_data_consent();
select is((select string_agg(pa.changes::text, ' ') from plan_adjustments pa
           where pa.changes::text ~ '_bpm": *[0-9]'), null, 'withdrawing it leaves none in any record');
select is((select pa.changes #- '{0,restore,target_hr_min_bpm}' #- '{0,restore,target_hr_max_bpm}'
           from plan_adjustments pa where pa.occurrence_key = 'w0-eased'),
  (select changes from padj_kept), 'and nothing else of the record changes');
-- A target left in the record all the same, so the put back decides alone.
reset role;
update plan_adjustments set changes = jsonb_set(jsonb_set(changes,
  '{0,restore,target_hr_min_bpm}', '150'), '{0,restore,target_hr_max_bpm}', '165')
 where occurrence_key = 'w0-eased';
set local role authenticated;
select is(pg_temp.keep(), 1, 'a session whose heart-rate targets may no longer be stored still goes back');
select is(pg_temp.shape('05'), '2:interval:10000.00:3300:I:270:5:---:6-7', 'without them');

-- What a withdrawal before migration 20280816110000 left behind.
reset role;
update plan_adjustments set changes = jsonb_set(changes, '{0,restore,target_hr_max_bpm}', '165')
 where occurrence_key = 'w0-eased';
select private.erase_values_held_without_consent();
select is((select string_agg(pa.changes::text, ' ') from plan_adjustments pa
           where pa.changes::text ~ '_bpm": *[0-9]'), null, 'the clean-up clears a target held without consent');
update user_profiles set health_data_consent_at = now() where id = 'ad4ad4ad-0000-0000-0000-000000000001';
update plan_adjustments set changes = jsonb_set(changes, '{0,restore,target_hr_max_bpm}', '165')
 where occurrence_key = 'w0-eased';
select private.erase_values_held_without_consent();
select is((select pa.changes->0->'restore'->>'target_hr_max_bpm' from plan_adjustments pa where pa.occurrence_key = 'w0-eased'),
  '165', 'and keeps one held with it');

select * from finish();
rollback;
