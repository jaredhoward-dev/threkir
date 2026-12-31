-- Pins migration 20280802100000 (issue #1753, decisions § 3612): the coach who
-- assigned a plan reads its plan_adjustments rows while their link with the
-- runner is active, and nobody else gains anything: not a coach who did not
-- assign the plan, not a former coach, not a stranger, not anon, and no role
-- gains a write.

begin;
select plan(23);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values
  ('ad5ad5ad-0000-0000-0000-000000000001', 'authenticated', 'authenticated', 'crd-coach@padj.local', '', now(), now()),
  ('ad5ad5ad-0000-0000-0000-000000000002', 'authenticated', 'authenticated', 'crd-runner@padj.local', '', now(), now()),
  ('ad5ad5ad-0000-0000-0000-000000000003', 'authenticated', 'authenticated', 'crd-second-coach@padj.local', '', now(), now()),
  ('ad5ad5ad-0000-0000-0000-000000000004', 'authenticated', 'authenticated', 'crd-former-coach@padj.local', '', now(), now()),
  ('ad5ad5ad-0000-0000-0000-000000000005', 'authenticated', 'authenticated', 'crd-stranger@padj.local', '', now(), now()),
  ('ad5ad5ad-0000-0000-0000-000000000006', 'authenticated', 'authenticated', 'crd-other-runner@padj.local', '', now(), now())
on conflict (id) do nothing;
insert into user_profiles (id, display_name, subscription_tier) values
  ('ad5ad5ad-0000-0000-0000-000000000001', 'Crd Coach', 'pro'),
  ('ad5ad5ad-0000-0000-0000-000000000002', 'Crd Runner', 'pro'),
  ('ad5ad5ad-0000-0000-0000-000000000003', 'Crd Second Coach', 'pro'),
  ('ad5ad5ad-0000-0000-0000-000000000004', 'Crd Former Coach', 'pro'),
  ('ad5ad5ad-0000-0000-0000-000000000005', 'Crd Stranger', 'pro'),
  ('ad5ad5ad-0000-0000-0000-000000000006', 'Crd Other Runner', 'pro')
on conflict (id) do nothing;
insert into user_settings (user_id, prefs)
select id, '{"time_zone":"UTC"}'::jsonb from auth.users where id::text like 'ad5ad5ad-%'
on conflict (user_id) do update set prefs = excluded.prefs;

-- Coach 1 and coach 3 both coach the runner; only coach 1 assigned a plan.
-- Coach 4 assigned the other runner's plan and their link has ended.
insert into coach_athletes (coach_id, athlete_id, status, invite_token, accepted_at) values
  ('ad5ad5ad-0000-0000-0000-000000000001', 'ad5ad5ad-0000-0000-0000-000000000002', 'active', 'crd-tok-1', now()),
  ('ad5ad5ad-0000-0000-0000-000000000003', 'ad5ad5ad-0000-0000-0000-000000000002', 'active', 'crd-tok-3', now()),
  ('ad5ad5ad-0000-0000-0000-000000000004', 'ad5ad5ad-0000-0000-0000-000000000006', 'ended', 'crd-tok-4', now());

create temp table crd_day on commit drop as
  select ((now() at time zone 'UTC')::date + 7) as d0;
grant select on crd_day to authenticated, anon;

-- Plan 1: the runner's, from coach 1. Plan 2: one the runner made, later,
-- because a runner's active plans may not overlap. Plan 3: the other
-- runner's, from the former coach. Plan 4: a template of the runner's that
-- names coach 1, paused because a template may not be active.
insert into training_plans (id, user_id, name, goal_event, goal_distance_m, start_date, end_date, days_per_week, status, is_template, is_public_template, assigned_by_coach_id)
select v.id, v.user_id, v.name, 'distance_10k', 10000, d0 + v.s, d0 + v.s + 20, 4, v.status, v.template, false, v.coach
from crd_day, (values
  ('b5adb5ad-0000-0000-0000-000000000001'::uuid, 'ad5ad5ad-0000-0000-0000-000000000002'::uuid, 'From my coach', 'ad5ad5ad-0000-0000-0000-000000000001'::uuid, 0, 'active', false),
  ('b5adb5ad-0000-0000-0000-000000000002'::uuid, 'ad5ad5ad-0000-0000-0000-000000000002'::uuid, 'My own', null::uuid, 28, 'active', false),
  ('b5adb5ad-0000-0000-0000-000000000003'::uuid, 'ad5ad5ad-0000-0000-0000-000000000006'::uuid, 'From a former coach', 'ad5ad5ad-0000-0000-0000-000000000004'::uuid, 0, 'active', false),
  ('b5adb5ad-0000-0000-0000-000000000004'::uuid, 'ad5ad5ad-0000-0000-0000-000000000002'::uuid, 'A template', 'ad5ad5ad-0000-0000-0000-000000000001'::uuid, 56, 'paused', true)
) as v(id, user_id, name, coach, s, status, template);

insert into plan_weeks (id, plan_id, week_index, phase, target_volume_m) values
  ('c5adc5ad-0000-0000-0000-000000000010', 'b5adb5ad-0000-0000-0000-000000000001', 0, 'base', 12000),
  ('c5adc5ad-0000-0000-0000-000000000020', 'b5adb5ad-0000-0000-0000-000000000002', 0, 'base', 6000),
  ('c5adc5ad-0000-0000-0000-000000000030', 'b5adb5ad-0000-0000-0000-000000000003', 0, 'base', 6000);

insert into plan_workouts (id, week_id, scheduled_date, kind, target_distance_m)
select v.id, v.week_id, d0 + v.off, v.kind::workout_kind, v.m
from crd_day, (values
  ('d5add5ad-0000-0000-0000-000000000011'::uuid, 'c5adc5ad-0000-0000-0000-000000000010'::uuid, 1, 'easy', 6000::numeric),
  ('d5add5ad-0000-0000-0000-000000000012'::uuid, 'c5adc5ad-0000-0000-0000-000000000010'::uuid, 2, 'easy', 6000),
  ('d5add5ad-0000-0000-0000-000000000021'::uuid, 'c5adc5ad-0000-0000-0000-000000000020'::uuid, 29, 'easy', 6000),
  ('d5add5ad-0000-0000-0000-000000000031'::uuid, 'c5adc5ad-0000-0000-0000-000000000030'::uuid, 1, 'easy', 6000)
) as v(id, week_id, off, kind, m);

create function pg_temp.ease(p_id text, p_off int, p_m numeric) returns jsonb language sql as $$
  select jsonb_build_array(jsonb_build_object(
    'workout_id', 'd5add5ad-0000-0000-0000-0000000000' || p_id,
    'reason', 'reduce_after_gap',
    'before', jsonb_build_object('scheduled_date', d0 + p_off, 'kind', 'easy', 'target_distance_m', 6000),
    'after', jsonb_build_object('scheduled_date', d0 + p_off, 'kind', 'easy', 'target_distance_m', p_m)))
  from crd_day;
$$;

-- The rows are filed directly: what this suite pins is who reads them, and
-- plan_adjustments_coach_test.sql already pins how apply writes them.
insert into plan_adjustments (id, plan_id, user_id, trigger, week_index, occurrence_key, changes, reverted_at) values
  ('e5ade5ad-0000-0000-0000-000000000001', 'b5adb5ad-0000-0000-0000-000000000001', 'ad5ad5ad-0000-0000-0000-000000000002', 'missed_days', 0, 'crd-first', pg_temp.ease('11', 1, 5000), null),
  ('e5ade5ad-0000-0000-0000-000000000002', 'b5adb5ad-0000-0000-0000-000000000001', 'ad5ad5ad-0000-0000-0000-000000000002', 'missed_session', 0, 'crd-second', pg_temp.ease('12', 2, 4000), now()),
  ('e5ade5ad-0000-0000-0000-000000000003', 'b5adb5ad-0000-0000-0000-000000000002', 'ad5ad5ad-0000-0000-0000-000000000002', 'missed_days', 0, 'crd-own', pg_temp.ease('21', 29, 5000), null),
  ('e5ade5ad-0000-0000-0000-000000000004', 'b5adb5ad-0000-0000-0000-000000000003', 'ad5ad5ad-0000-0000-0000-000000000006', 'missed_days', 0, 'crd-former', pg_temp.ease('31', 1, 5000), null),
  ('e5ade5ad-0000-0000-0000-000000000005', 'b5adb5ad-0000-0000-0000-000000000004', 'ad5ad5ad-0000-0000-0000-000000000002', 'missed_days', 0, 'crd-template', pg_temp.ease('11', 1, 5000), null);

select tests.confirm_consent();

select is(
  (select count(*)::int from plan_adjustments where id::text like 'e5ade5ad-%'),
  5,
  'the five adjustments are filed'
);

-- ── The coach who assigned the plan ────────────────────────────────────────
set local role authenticated;
set local "request.jwt.claims" = '{"sub":"ad5ad5ad-0000-0000-0000-000000000001","role":"authenticated"}';

select results_eq(
  $$ select id, trigger, reverted_at is not null from plan_adjustments order by id $$,
  $$ values ('e5ade5ad-0000-0000-0000-000000000001'::uuid, 'missed_days', false),
            ('e5ade5ad-0000-0000-0000-000000000002'::uuid, 'missed_session', true) $$,
  'the coach reads the adjustments of the plan they assigned, a reverted one included, and no others'
);
select is(
  (select (changes -> 0 -> 'after' ->> 'target_distance_m')::numeric
   from plan_adjustments where id = 'e5ade5ad-0000-0000-0000-000000000001'),
  5000::numeric,
  'with what each one changed'
);
select is_empty(
  $$ select 1 from plan_adjustments where id = 'e5ade5ad-0000-0000-0000-000000000003' $$,
  'not those of a plan the runner made for themselves'
);
select is_empty(
  $$ select 1 from plan_adjustments where id = 'e5ade5ad-0000-0000-0000-000000000004' $$,
  'not those of another coach''s athlete'
);
select is_empty(
  $$ select 1 from plan_adjustments where id = 'e5ade5ad-0000-0000-0000-000000000005' $$,
  'and not those of a template, though it names them'
);

select throws_ok(
  $$ insert into plan_adjustments (plan_id, user_id, trigger, week_index, occurrence_key, changes)
     values ('b5adb5ad-0000-0000-0000-000000000001', 'ad5ad5ad-0000-0000-0000-000000000002', 'missed_days', 0, 'crd-coach-write', pg_temp.ease('11', 1, 3000)) $$,
  '42501', null,
  'the coach cannot file an adjustment'
);
select throws_ok(
  $$ update plan_adjustments set reverted_at = now() where id = 'e5ade5ad-0000-0000-0000-000000000001' $$,
  '42501', null,
  'or change one'
);
select throws_ok(
  $$ delete from plan_adjustments where id = 'e5ade5ad-0000-0000-0000-000000000001' $$,
  '42501', null,
  'or delete one'
);
select throws_ok(
  $$ select apply_plan_adjustment('b5adb5ad-0000-0000-0000-000000000001', 'missed_days', 0, 'crd-coach-apply', pg_temp.ease('11', 1, 3000)) $$,
  '42501', 'apply_plan_adjustment: not the plan owner',
  'the coach still cannot adjust the plan'
);
select throws_ok(
  $$ select revert_plan_adjustment('e5ade5ad-0000-0000-0000-000000000001') $$,
  '42501', 'revert_plan_adjustment: not the adjustment''s owner',
  'or take an adjustment back'
);

-- ── A coach of the runner who did not assign the plan ──────────────────────
set local "request.jwt.claims" = '{"sub":"ad5ad5ad-0000-0000-0000-000000000003","role":"authenticated"}';
select isnt_empty(
  $$ select 1 from training_plans where id = 'b5adb5ad-0000-0000-0000-000000000001' $$,
  'a second active coach reads the plan itself'
);
select is_empty(
  $$ select 1 from plan_adjustments where id::text like 'e5ade5ad-%' $$,
  'and none of its adjustments'
);

-- ── A coach whose link has ended ───────────────────────────────────────────
set local "request.jwt.claims" = '{"sub":"ad5ad5ad-0000-0000-0000-000000000004","role":"authenticated"}';
select is_empty(
  $$ select 1 from plan_adjustments where id::text like 'e5ade5ad-%' $$,
  'a former coach reads no adjustment of the plan they assigned'
);

-- ── A stranger, and anon ───────────────────────────────────────────────────
set local "request.jwt.claims" = '{"sub":"ad5ad5ad-0000-0000-0000-000000000005","role":"authenticated"}';
select is_empty(
  $$ select 1 from plan_adjustments where id::text like 'e5ade5ad-%' $$,
  'a stranger reads none'
);

reset role;
set local role anon;
set local "request.jwt.claims" = '{"role":"anon"}';
select throws_ok(
  $$ select 1 from plan_adjustments $$,
  '42501', null,
  'anon cannot read the table at all'
);

-- ── The runner's own read is as it was ─────────────────────────────────────
reset role;
set local role authenticated;
set local "request.jwt.claims" = '{"sub":"ad5ad5ad-0000-0000-0000-000000000002","role":"authenticated"}';
select results_eq(
  $$ select id from plan_adjustments order by id $$,
  $$ values ('e5ade5ad-0000-0000-0000-000000000001'::uuid),
            ('e5ade5ad-0000-0000-0000-000000000002'::uuid),
            ('e5ade5ad-0000-0000-0000-000000000003'::uuid),
            ('e5ade5ad-0000-0000-0000-000000000005'::uuid) $$,
  'the runner reads every adjustment of their own plans and nobody else''s'
);
set local "request.jwt.claims" = '{"sub":"ad5ad5ad-0000-0000-0000-000000000006","role":"authenticated"}';
select results_eq(
  $$ select id from plan_adjustments order by id $$,
  $$ values ('e5ade5ad-0000-0000-0000-000000000004'::uuid) $$,
  'a runner whose coach has left still reads their own'
);

-- ── The read ends with the link ────────────────────────────────────────────
reset role;
update coach_athletes set status = 'ended', ended_at = now()
where coach_id = 'ad5ad5ad-0000-0000-0000-000000000001'
  and athlete_id = 'ad5ad5ad-0000-0000-0000-000000000002';
set local role authenticated;
set local "request.jwt.claims" = '{"sub":"ad5ad5ad-0000-0000-0000-000000000001","role":"authenticated"}';
select is_empty(
  $$ select 1 from plan_adjustments where id::text like 'e5ade5ad-%' $$,
  'once the link ends the coach reads none of them'
);

-- ── Nothing but the two reads is open ──────────────────────────────────────
reset role;
select policies_are(
  'public', 'plan_adjustments',
  array['owner reads their plan adjustments', 'assigning coach reads athlete plan adjustments'],
  'plan_adjustments has the owner''s read and the assigning coach''s, and no other policy'
);
select policy_cmd_is(
  'public', 'plan_adjustments', 'assigning coach reads athlete plan adjustments', 'select',
  'the coach''s policy is a read'
);
select policy_roles_are(
  'public', 'plan_adjustments', 'assigning coach reads athlete plan adjustments', array['authenticated'],
  'for signed-in callers only'
);
select ok(
  has_table_privilege('authenticated', 'public.plan_adjustments', 'select')
  and not has_table_privilege('authenticated', 'public.plan_adjustments', 'insert')
  and not has_table_privilege('authenticated', 'public.plan_adjustments', 'update')
  and not has_table_privilege('authenticated', 'public.plan_adjustments', 'delete')
  and not has_table_privilege('anon', 'public.plan_adjustments', 'select'),
  'authenticated holds SELECT alone on the table and anon holds nothing'
);

select * from finish();
rollback;
