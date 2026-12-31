-- Pins migration 20280731100300 (issue #1753, decisions § 3596): a plan a
-- coach assigned adjusts itself like any other, the coach who assigned it is
-- told with one 'plan_adjusted' notice per plan, and a revert takes back a
-- notice the coach has not read only when it no longer describes the plan.
-- What a coach who had read it is told is plan_adjustments_revert_notice_test.

begin;
select plan(30);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values
  ('ad3ad3ad-0000-0000-0000-000000000001', 'authenticated', 'authenticated', 'cadj-coach@padj.local', '', now(), now()),
  ('ad3ad3ad-0000-0000-0000-000000000002', 'authenticated', 'authenticated', 'cadj-coached@padj.local', '', now(), now()),
  ('ad3ad3ad-0000-0000-0000-000000000003', 'authenticated', 'authenticated', 'cadj-free@padj.local', '', now(), now()),
  ('ad3ad3ad-0000-0000-0000-000000000004', 'authenticated', 'authenticated', 'cadj-former@padj.local', '', now(), now())
on conflict (id) do nothing;
insert into user_profiles (id, display_name, subscription_tier) values
  ('ad3ad3ad-0000-0000-0000-000000000001', 'Cadj Coach', 'pro'),
  ('ad3ad3ad-0000-0000-0000-000000000002', 'Cadj Coached', 'pro'),
  ('ad3ad3ad-0000-0000-0000-000000000003', 'Cadj Free', 'free'),
  ('ad3ad3ad-0000-0000-0000-000000000004', 'Cadj Former', 'pro')
on conflict (id) do nothing;
insert into user_settings (user_id, prefs)
select id, '{"time_zone":"UTC"}'::jsonb from auth.users where id::text like 'ad3ad3ad-%'
on conflict (user_id) do update set prefs = excluded.prefs;
insert into coach_athletes (coach_id, athlete_id, status, invite_token, accepted_at) values
  ('ad3ad3ad-0000-0000-0000-000000000001', 'ad3ad3ad-0000-0000-0000-000000000002', 'active', 'cadj-tok-2', now()),
  ('ad3ad3ad-0000-0000-0000-000000000001', 'ad3ad3ad-0000-0000-0000-000000000003', 'active', 'cadj-tok-3', now()),
  ('ad3ad3ad-0000-0000-0000-000000000001', 'ad3ad3ad-0000-0000-0000-000000000004', 'ended', 'cadj-tok-4', now());

create temp table cadj_day on commit drop as
  select ((now() at time zone 'UTC')::date + 7) as d0;
grant select on cadj_day to authenticated;

-- Plan 1 is the coached runner's, from their active coach; plan 2 a free
-- runner's from the same coach; plan 3 from a coach whose link ended; plan 4
-- one the coached runner made for themselves, starting after plan 1 ends
-- because a runner's active plans may not overlap.
insert into training_plans (id, user_id, name, goal_event, goal_distance_m, start_date, end_date, days_per_week, status, is_template, is_public_template, assigned_by_coach_id)
select v.id, v.user_id, v.name, 'distance_10k', 10000, d0 + v.s, d0 + v.s + 20, 4, 'active', false, false, v.coach
from cadj_day, (values
  ('b3adb3ad-0000-0000-0000-000000000001'::uuid, 'ad3ad3ad-0000-0000-0000-000000000002'::uuid, 'From my coach', 'ad3ad3ad-0000-0000-0000-000000000001'::uuid, 0),
  ('b3adb3ad-0000-0000-0000-000000000002'::uuid, 'ad3ad3ad-0000-0000-0000-000000000003'::uuid, 'Free from a coach', 'ad3ad3ad-0000-0000-0000-000000000001'::uuid, 0),
  ('b3adb3ad-0000-0000-0000-000000000003'::uuid, 'ad3ad3ad-0000-0000-0000-000000000004'::uuid, 'From a former coach', 'ad3ad3ad-0000-0000-0000-000000000001'::uuid, 0),
  ('b3adb3ad-0000-0000-0000-000000000004'::uuid, 'ad3ad3ad-0000-0000-0000-000000000002'::uuid, 'My own', null::uuid, 28)
) as v(id, user_id, name, coach, s);

insert into plan_weeks (id, plan_id, week_index, phase, target_volume_m) values
  ('c3adc3ad-0000-0000-0000-000000000010', 'b3adb3ad-0000-0000-0000-000000000001', 0, 'base', 30000),
  ('c3adc3ad-0000-0000-0000-000000000020', 'b3adb3ad-0000-0000-0000-000000000002', 0, 'base', 6000),
  ('c3adc3ad-0000-0000-0000-000000000030', 'b3adb3ad-0000-0000-0000-000000000003', 0, 'base', 6000),
  ('c3adc3ad-0000-0000-0000-000000000040', 'b3adb3ad-0000-0000-0000-000000000004', 0, 'base', 6000);

insert into plan_workouts (id, week_id, scheduled_date, kind, target_distance_m)
select v.id, v.week_id, d0 + v.off, v.kind::workout_kind, v.m
from cadj_day, (values
  ('d3add3ad-0000-0000-0000-000000000011'::uuid, 'c3adc3ad-0000-0000-0000-000000000010'::uuid, 1, 'easy', 6000::numeric),
  ('d3add3ad-0000-0000-0000-000000000012'::uuid, 'c3adc3ad-0000-0000-0000-000000000010'::uuid, 2, 'easy', 6000),
  ('d3add3ad-0000-0000-0000-000000000013'::uuid, 'c3adc3ad-0000-0000-0000-000000000010'::uuid, 3, 'easy', 6000),
  ('d3add3ad-0000-0000-0000-000000000014'::uuid, 'c3adc3ad-0000-0000-0000-000000000010'::uuid, 4, 'easy', 6000),
  ('d3add3ad-0000-0000-0000-000000000015'::uuid, 'c3adc3ad-0000-0000-0000-000000000010'::uuid, 5, 'easy', 6000),
  ('d3add3ad-0000-0000-0000-000000000021'::uuid, 'c3adc3ad-0000-0000-0000-000000000020'::uuid, 1, 'easy', 6000),
  ('d3add3ad-0000-0000-0000-000000000031'::uuid, 'c3adc3ad-0000-0000-0000-000000000030'::uuid, 1, 'easy', 6000),
  ('d3add3ad-0000-0000-0000-000000000041'::uuid, 'c3adc3ad-0000-0000-0000-000000000040'::uuid, 29, 'easy', 6000)
) as v(id, week_id, off, kind, m);

-- One easy run of 6 km on day p_off, eased to p_m.
create function pg_temp.ease(p_id text, p_off int, p_m numeric) returns jsonb language sql as $$
  select jsonb_build_array(jsonb_build_object(
    'workout_id', 'd3add3ad-0000-0000-0000-0000000000' || p_id,
    'reason', 'reduce_after_gap',
    'before', jsonb_build_object('scheduled_date', d0 + p_off, 'kind', 'easy', 'target_distance_m', 6000),
    'after', jsonb_build_object('scheduled_date', d0 + p_off, 'kind', 'easy', 'target_distance_m', p_m)))
  from cadj_day;
$$;

-- The coach's 'plan_adjusted' notices about one plan, as (unread, count).
create function pg_temp.notices(p_plan text) returns table (unread boolean, n int) language sql as $$
  select nt.read_at is null, count(*)::int
  from notifications nt
  where nt.kind = 'plan_adjusted'
    and nt.user_id = 'ad3ad3ad-0000-0000-0000-000000000001'
    and nt.plan_id = ('b3adb3ad-0000-0000-0000-00000000000' || p_plan)::uuid
  group by 1 order by 1;
$$;

create temp table cadj_ids (label text primary key, id uuid) on commit drop;
grant select, insert on cadj_ids to authenticated;

select tests.confirm_consent();

-- ── The plan adjusts and the coach is told ─────────────────────────────────
set local role authenticated;
set local "request.jwt.claims" = '{"sub":"ad3ad3ad-0000-0000-0000-000000000002","role":"authenticated"}';

insert into cadj_ids
select 'first', apply_plan_adjustment('b3adb3ad-0000-0000-0000-000000000001', 'missed_days', 0, 'coach-first', pg_temp.ease('11', 1, 5000));
select isnt((select id from cadj_ids where label = 'first'), null, 'a plan an active coach assigned adjusts');
select is(
  (select target_distance_m from plan_workouts where id = 'd3add3ad-0000-0000-0000-000000000011'),
  5000::numeric,
  'and its workout reads as the change'
);
select is_empty(
  $$ select 1 from notifications where kind = 'plan_adjusted' $$,
  'the runner cannot read the coach''s notice'
);

reset role;
select results_eq(
  $$ select nt.user_id, nt.actor_id, nt.plan_id, nt.read_at is null
     from notifications nt where nt.kind = 'plan_adjusted' $$,
  $$ values ('ad3ad3ad-0000-0000-0000-000000000001'::uuid, 'ad3ad3ad-0000-0000-0000-000000000002'::uuid,
             'b3adb3ad-0000-0000-0000-000000000001'::uuid, true) $$,
  'the coach has one unread notice, from the runner, about the plan'
);
update notifications set created_at = now() - interval '1 day' where kind = 'plan_adjusted';

set local role authenticated;
select is(
  apply_plan_adjustment('b3adb3ad-0000-0000-0000-000000000001', 'missed_days', 0, 'coach-first', pg_temp.ease('12', 2, 5000)),
  (select id from cadj_ids where label = 'first'),
  'a repeat of the occurrence returns the first id'
);
reset role;
select results_eq(
  $$ select count(*)::int, bool_and(created_at < now() - interval '23 hours') from notifications where kind = 'plan_adjusted' $$,
  $$ values (1, true) $$,
  'and tells the coach nothing new'
);

set local role authenticated;
insert into cadj_ids
select 'second', apply_plan_adjustment('b3adb3ad-0000-0000-0000-000000000001', 'missed_session', 0, 'coach-second', pg_temp.ease('12', 2, 5000));
reset role;
select results_eq(
  $$ select count(*)::int, bool_and(created_at > now() - interval '1 hour') from notifications where kind = 'plan_adjusted' $$,
  $$ values (1, true) $$,
  'a second adjustment refreshes the unread notice and adds none'
);

-- ── What a revert does to the notice ───────────────────────────────────────
set local role authenticated;
select is(
  revert_plan_adjustment((select id from cadj_ids where label = 'second')),
  1,
  'the runner takes the second adjustment back'
);
reset role;
select results_eq(
  $$ select * from pg_temp.notices('1') $$,
  $$ values (true, 1) $$,
  'the notice stays while the first adjustment is still in place'
);

set local role authenticated;
select is(
  revert_plan_adjustment((select id from cadj_ids where label = 'first')),
  1,
  'the runner takes the first back too'
);
reset role;
select is_empty(
  $$ select * from pg_temp.notices('1') $$,
  'with nothing left in place the unread notice is withdrawn'
);
select is(
  array(select kind::text from notifications where plan_id = 'b3adb3ad-0000-0000-0000-000000000001' order by kind),
  '{plan_assigned}'::text[],
  'and the coach, who never read it, is told nothing: only the runner''s own notice is left'
);

-- A week that goes back only in part still differs from the coach's plan.
set local role authenticated;
insert into cadj_ids
select 'partial', apply_plan_adjustment('b3adb3ad-0000-0000-0000-000000000001', 'missed_days', 0, 'coach-partial',
  pg_temp.ease('13', 3, 5000) || pg_temp.ease('14', 4, 5000));
reset role;
update plan_workouts set manually_completed = true, completed_at = now() where id = 'd3add3ad-0000-0000-0000-000000000014';
set local role authenticated;
select is(
  revert_plan_adjustment((select id from cadj_ids where label = 'partial')),
  1,
  'one of two workouts goes back'
);
reset role;
select results_eq(
  $$ select * from pg_temp.notices('1') $$,
  $$ values (true, 1) $$,
  'and the coach keeps the notice about the part that stayed'
);

-- A notice the coach has read is theirs to keep.
update notifications set read_at = now() where kind = 'plan_adjusted';
set local role authenticated;
insert into cadj_ids
select 'read', apply_plan_adjustment('b3adb3ad-0000-0000-0000-000000000001', 'missed_session', 0, 'coach-read', pg_temp.ease('15', 5, 5000));
reset role;
select results_eq(
  $$ select * from pg_temp.notices('1') $$,
  $$ values (false, 1), (true, 1) $$,
  'an adjustment after the coach read the last one is a new notice'
);
update notifications set read_at = now() where kind = 'plan_adjusted';
set local role authenticated;
select is(
  revert_plan_adjustment((select id from cadj_ids where label = 'read')),
  1,
  'a revert after the coach read it'
);
reset role;
select results_eq(
  $$ select * from pg_temp.notices('1') $$,
  $$ values (false, 2) $$,
  'leaves both read notices where they are'
);
select is(
  (select count(*)::int from notifications
   where kind = 'plan_adjustment_reverted' and read_at is null
     and user_id = 'ad3ad3ad-0000-0000-0000-000000000001'
     and plan_id = 'b3adb3ad-0000-0000-0000-000000000001'),
  1,
  'and tells the coach the week was put back'
);

-- ── Who is not told, and who is still refused ──────────────────────────────
set local role authenticated;
set local "request.jwt.claims" = '{"sub":"ad3ad3ad-0000-0000-0000-000000000003","role":"authenticated"}';
select throws_ok(
  $$ select apply_plan_adjustment('b3adb3ad-0000-0000-0000-000000000002', 'missed_days', 0, 'coach-free', pg_temp.ease('21', 1, 5000)) $$,
  'PADJ1', 'pro_required',
  'a free runner on a coach''s plan is still refused with pro_required'
);
reset role;
select is_empty(
  $$ select * from pg_temp.notices('2') $$,
  'and the coach hears nothing of the refusal'
);

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"ad3ad3ad-0000-0000-0000-000000000004","role":"authenticated"}';
select lives_ok(
  $$ select apply_plan_adjustment('b3adb3ad-0000-0000-0000-000000000003', 'missed_days', 0, 'coach-former', pg_temp.ease('31', 1, 5000)) $$,
  'a plan from a coach whose link ended adjusts'
);
select is(
  (select target_distance_m from plan_workouts where id = 'd3add3ad-0000-0000-0000-000000000031'),
  5000::numeric,
  'the former coach''s plan reads as the change'
);
reset role;
select is_empty(
  $$ select * from pg_temp.notices('3') $$,
  'and the former coach is not told'
);

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"ad3ad3ad-0000-0000-0000-000000000002","role":"authenticated"}';
select lives_ok(
  $$ select apply_plan_adjustment('b3adb3ad-0000-0000-0000-000000000004', 'missed_days', 0, 'coach-own', pg_temp.ease('41', 29, 5000)) $$,
  'the runner''s own plan adjusts'
);
select is(
  (select target_distance_m from plan_workouts where id = 'd3add3ad-0000-0000-0000-000000000041'),
  5000::numeric,
  'the runner''s own plan reads as the change'
);
reset role;
select is_empty(
  $$ select * from pg_temp.notices('4') $$,
  'and tells nobody'
);

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"ad3ad3ad-0000-0000-0000-000000000001","role":"authenticated"}';
select throws_ok(
  $$ select apply_plan_adjustment('b3adb3ad-0000-0000-0000-000000000001', 'missed_days', 0, 'coach-self', pg_temp.ease('11', 1, 5000)) $$,
  '42501', 'apply_plan_adjustment: not the plan owner',
  'the coach cannot adjust the runner''s plan'
);
select throws_ok(
  format('select revert_plan_adjustment(%L)', (select id from cadj_ids where label = 'partial')),
  '42501', 'revert_plan_adjustment: not the adjustment''s owner',
  'or take an adjustment back'
);

reset role;
select ok(
  not has_function_privilege('authenticated', 'private.notify_coach_of_plan_adjustment(uuid)', 'execute')
  and not has_function_privilege('anon', 'private.notify_coach_of_plan_adjustment(uuid)', 'execute')
  and not has_function_privilege('authenticated', 'private.settle_plan_adjustment_notice(uuid)', 'execute')
  and not has_function_privilege('anon', 'private.settle_plan_adjustment_notice(uuid)', 'execute'),
  'no client role can call the two notice functions'
);
select is(
  (select convalidated from pg_constraint where conname = 'notifications_kind_check'),
  true,
  'the widened kind list is validated'
);

select * from finish();
rollback;
