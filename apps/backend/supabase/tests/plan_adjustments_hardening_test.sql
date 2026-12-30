-- Pins migration 20280731100100 (issue #1753, decisions § 3581) and the cells
-- plan_adjustments_test left open: who cannot call the two functions at all, a
-- plan that is paused or a template, a list that is too long, two runs
-- trading days, a repeat after Pro lapsed, 'back_to_back' advice coming back
-- on a revert, and the two cascades that erase a runner's adjustments.

begin;
select plan(32);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values
  ('ad2ad2ad-0000-0000-0000-000000000001', 'authenticated', 'authenticated', 'hard-owner@padj.local', '', now(), now()),
  ('ad2ad2ad-0000-0000-0000-000000000002', 'authenticated', 'authenticated', 'hard-stranger@padj.local', '', now(), now())
on conflict (id) do nothing;
insert into user_profiles (id, display_name, subscription_tier) values
  ('ad2ad2ad-0000-0000-0000-000000000001', 'Hard Owner', 'pro'),
  ('ad2ad2ad-0000-0000-0000-000000000002', 'Hard Stranger', 'pro')
on conflict (id) do nothing;
insert into user_settings (user_id, prefs) values
  ('ad2ad2ad-0000-0000-0000-000000000001', '{"time_zone":"UTC"}')
on conflict (user_id) do update set prefs = excluded.prefs;

create temp table padj_day on commit drop as
  select ((now() at time zone 'UTC')::date + 7) as d0;
grant select on padj_day to authenticated;

insert into training_plans (id, user_id, name, goal_event, goal_distance_m, start_date, end_date, days_per_week, status, is_template, is_public_template)
select v.id, 'ad2ad2ad-0000-0000-0000-000000000001', v.name, 'distance_10k', 10000, d0, d0 + 20, 4, v.status, v.is_template, false
from padj_day, (values
  ('b1adb1ad-0000-0000-0000-000000000001'::uuid, 'Live', 'active', false),
  ('b1adb1ad-0000-0000-0000-000000000002'::uuid, 'Paused', 'paused', false),
  ('b1adb1ad-0000-0000-0000-000000000003'::uuid, 'Template', 'completed', true)
) as v(id, name, status, is_template);

insert into plan_weeks (id, plan_id, week_index, phase, target_volume_m) values
  ('c1adc1ad-0000-0000-0000-000000000010', 'b1adb1ad-0000-0000-0000-000000000001', 0, 'base', 41000),
  ('c1adc1ad-0000-0000-0000-000000000011', 'b1adb1ad-0000-0000-0000-000000000001', 1, 'build', 33000),
  ('c1adc1ad-0000-0000-0000-000000000012', 'b1adb1ad-0000-0000-0000-000000000001', 2, 'taper', 15000),
  ('c1adc1ad-0000-0000-0000-000000000020', 'b1adb1ad-0000-0000-0000-000000000002', 0, 'base', 6000),
  ('c1adc1ad-0000-0000-0000-000000000030', 'b1adb1ad-0000-0000-0000-000000000003', 0, 'base', 6000);

-- Week 0 and week 1 each hold two long days in a row, the first carrying the
-- generator's 'back_to_back' advice.
insert into plan_workouts (id, week_id, scheduled_date, kind, target_distance_m, advice)
select v.id, v.week_id, d0 + v.off, v.kind::workout_kind, v.m, v.advice
from padj_day, (values
  ('d1add1ad-0000-0000-0000-000000000001'::uuid, 'c1adc1ad-0000-0000-0000-000000000010'::uuid, 0, 'rest', null::numeric, null::text),
  ('d1add1ad-0000-0000-0000-000000000002'::uuid, 'c1adc1ad-0000-0000-0000-000000000010'::uuid, 1, 'easy', 6000, null),
  ('d1add1ad-0000-0000-0000-000000000003'::uuid, 'c1adc1ad-0000-0000-0000-000000000010'::uuid, 2, 'long', 14000, 'back_to_back'),
  ('d1add1ad-0000-0000-0000-000000000004'::uuid, 'c1adc1ad-0000-0000-0000-000000000010'::uuid, 3, 'long', 16000, null),
  ('d1add1ad-0000-0000-0000-000000000005'::uuid, 'c1adc1ad-0000-0000-0000-000000000010'::uuid, 5, 'easy', 5000, null),
  ('d1add1ad-0000-0000-0000-000000000011'::uuid, 'c1adc1ad-0000-0000-0000-000000000011'::uuid, 7, 'easy', 6000, null),
  ('d1add1ad-0000-0000-0000-000000000012'::uuid, 'c1adc1ad-0000-0000-0000-000000000011'::uuid, 8, 'long', 12000, 'back_to_back'),
  ('d1add1ad-0000-0000-0000-000000000013'::uuid, 'c1adc1ad-0000-0000-0000-000000000011'::uuid, 9, 'long', 15000, null),
  ('d1add1ad-0000-0000-0000-000000000022'::uuid, 'c1adc1ad-0000-0000-0000-000000000020'::uuid, 1, 'easy', 6000, null),
  ('d1add1ad-0000-0000-0000-000000000032'::uuid, 'c1adc1ad-0000-0000-0000-000000000030'::uuid, 1, 'easy', 6000, null)
) as v(id, week_id, off, kind, m, advice);

create function pg_temp.ch(
  p_id text, p_reason text,
  p_off0 int, p_kind0 text, p_m0 numeric,
  p_off1 int, p_kind1 text, p_m1 numeric
) returns jsonb language sql as $$
  select jsonb_build_object(
    'workout_id', 'd1add1ad-0000-0000-0000-0000000000' || p_id,
    'reason', p_reason,
    'before', jsonb_build_object('scheduled_date', d0 + p_off0, 'kind', p_kind0, 'target_distance_m', p_m0),
    'after', jsonb_build_object('scheduled_date', d0 + p_off1, 'kind', p_kind1, 'target_distance_m', p_m1))
  from padj_day;
$$;

-- The advice is cleared by constraint triggers that wait for the commit, and
-- this suite never commits: this stands in for it.
create function pg_temp.commit_checks() returns void language plpgsql as $$
begin
  set constraints public.plan_workouts_recheck_advice_insert, public.plan_workouts_recheck_advice_update,
    public.plan_workouts_recheck_advice_delete, public.plan_weeks_recheck_workout_advice immediate;
  set constraints public.plan_workouts_recheck_advice_insert, public.plan_workouts_recheck_advice_update,
    public.plan_workouts_recheck_advice_delete, public.plan_weeks_recheck_workout_advice deferred;
end;
$$;

create temp table padj_ids (label text primary key, id uuid) on commit drop;
grant select, insert on padj_ids to authenticated;

select tests.confirm_consent();

-- ── Callers with no account ────────────────────────────────────────────────
set local role anon;
set local "request.jwt.claims" = '{"role":"anon"}';
select throws_ok(
  $$ select apply_plan_adjustment('b1adb1ad-0000-0000-0000-000000000001', 'missed_session', 0, 'anon-1', '[]'::jsonb) $$,
  '42501', 'permission denied for function apply_plan_adjustment',
  'anon cannot call apply_plan_adjustment'
);
select throws_ok(
  $$ select revert_plan_adjustment('e1ade1ad-0000-0000-0000-000000000001') $$,
  '42501', 'permission denied for function revert_plan_adjustment',
  'or revert_plan_adjustment'
);

set local role authenticated;
set local "request.jwt.claims" = '{"role":"authenticated"}';
select throws_ok(
  $$ select apply_plan_adjustment('b1adb1ad-0000-0000-0000-000000000001', 'missed_session', 0, 'nosub-1',
       jsonb_build_array(pg_temp.ch('02', 'reduce_after_gap', 1, 'easy', 6000, 1, 'easy', 5000))) $$,
  '42501', 'apply_plan_adjustment: not authenticated',
  'a token with no subject cannot apply'
);
select throws_ok(
  $$ select revert_plan_adjustment('e1ade1ad-0000-0000-0000-000000000001') $$,
  '42501', 'revert_plan_adjustment: not authenticated',
  'or revert'
);

-- ── Plans that are not live, and a list that is too long ───────────────────
set local "request.jwt.claims" = '{"sub":"ad2ad2ad-0000-0000-0000-000000000001","role":"authenticated"}';

select throws_ok(
  $$ select apply_plan_adjustment('b1adb1ad-0000-0000-0000-000000000002', 'pause_return', 0, 'paused-1',
       jsonb_build_array(pg_temp.ch('22', 'reduce_after_gap', 1, 'easy', 6000, 1, 'easy', 5000))) $$,
  '22023', 'apply_plan_adjustment: the plan is not active',
  'a paused plan is not adjusted'
);
select throws_ok(
  $$ select apply_plan_adjustment('b1adb1ad-0000-0000-0000-000000000003', 'missed_session', 0, 'template-1',
       jsonb_build_array(pg_temp.ch('32', 'reduce_after_gap', 1, 'easy', 6000, 1, 'easy', 5000))) $$,
  '22023', 'apply_plan_adjustment: the plan is not active',
  'nor is a template'
);
select is(
  (select array_agg(target_distance_m order by id) from plan_workouts
   where id in ('d1add1ad-0000-0000-0000-000000000022', 'd1add1ad-0000-0000-0000-000000000032')),
  array[6000, 6000]::numeric[],
  'and both keep their workouts as they were'
);
select throws_ok(
  $$ select apply_plan_adjustment('b1adb1ad-0000-0000-0000-000000000001', 'missed_days', 0, 'long-list-1',
       (select jsonb_agg(pg_temp.ch('02', 'reduce_after_gap', 1, 'easy', 6000, 1, 'easy', 5000))
        from generate_series(1, 21))) $$,
  '22023', 'apply_plan_adjustment: changes must be a list of 1 to 20',
  'twenty-one changes are refused'
);
select throws_ok(
  $$ select apply_plan_adjustment('b1adb1ad-0000-0000-0000-000000000001', 'missed_days', 0, 'empty-list-1', '[]'::jsonb) $$,
  '22023', 'apply_plan_adjustment: changes must be a list of 1 to 20',
  'and so is an empty list'
);
select throws_ok(
  $$ select apply_plan_adjustment('b1adb1ad-0000-0000-0000-000000000001', 'missed_session', 0, 'twice-1',
       jsonb_build_array(
         pg_temp.ch('02', 'reduce_after_gap', 1, 'easy', 6000, 1, 'easy', 5000),
         pg_temp.ch('02', 'reduce_after_gap', 1, 'easy', 6000, 1, 'easy', 4000))) $$,
  '22023', 'apply_plan_adjustment: workout d1add1ad-0000-0000-0000-000000000002 is changed twice',
  'a workout named twice is refused'
);
select throws_ok(
  $$ select revert_plan_adjustment('e1ade1ad-0000-0000-0000-000000000001') $$,
  '42501', 'revert_plan_adjustment: not the adjustment''s owner',
  'an adjustment that does not exist answers as someone else''s does'
);

-- ── Two runs trade days ────────────────────────────────────────────────────
insert into padj_ids
select 'swap', apply_plan_adjustment('b1adb1ad-0000-0000-0000-000000000001', 'missed_session', 0, 'w0-swap',
  jsonb_build_array(
    pg_temp.ch('02', 'move_key_session', 1, 'easy', 6000, 5, 'easy', 6000),
    pg_temp.ch('05', 'move_key_session', 5, 'easy', 5000, 1, 'easy', 5000)));

select results_eq(
  $$ select wo.scheduled_date - d0, wo.target_distance_m from plan_workouts wo, padj_day
     where wo.id in ('d1add1ad-0000-0000-0000-000000000002', 'd1add1ad-0000-0000-0000-000000000005')
     order by wo.id $$,
  $$ values (5, 6000::numeric), (1, 5000::numeric) $$,
  'two runs trade days in one adjustment'
);
select is(
  (select jsonb_array_length(pa.changes) from plan_adjustments pa
   where pa.id = (select id from padj_ids where label = 'swap')),
  2,
  'recorded as two changes'
);

-- ── A repeat after Pro lapsed ──────────────────────────────────────────────
reset role;
set local "request.jwt.claims" = '';
update user_profiles set subscription_tier = 'free' where id = 'ad2ad2ad-0000-0000-0000-000000000001';
set local role authenticated;
set local "request.jwt.claims" = '{"sub":"ad2ad2ad-0000-0000-0000-000000000001","role":"authenticated"}';

select is(
  apply_plan_adjustment('b1adb1ad-0000-0000-0000-000000000001', 'missed_session', 0, 'w0-swap',
    jsonb_build_array(pg_temp.ch('11', 'reduce_after_gap', 7, 'easy', 6000, 7, 'easy', 1000))),
  (select id from padj_ids where label = 'swap'),
  'a repeat of a recorded occurrence returns its id after Pro lapsed'
);
select is(
  (select target_distance_m from plan_workouts where id = 'd1add1ad-0000-0000-0000-000000000011'),
  6000::numeric,
  'and writes nothing'
);
select throws_ok(
  $$ select apply_plan_adjustment('b1adb1ad-0000-0000-0000-000000000001', 'missed_session', 1, 'w1-lapsed',
       jsonb_build_array(pg_temp.ch('11', 'reduce_after_gap', 7, 'easy', 6000, 7, 'easy', 5000))) $$,
  'PADJ1', 'pro_required',
  'a new occurrence still needs Pro'
);
select ok(
  (select position('plan_adjustments pa' in p.prosrc) between 1 and position('public.is_pro()' in p.prosrc)
   from pg_proc p
   where p.oid = 'public.apply_plan_adjustment(uuid, text, integer, text, jsonb)'::regprocedure),
  'apply_plan_adjustment is gated on public.is_pro(), asked after the repeat lookup'
);

select lives_ok(
  format('select revert_plan_adjustment(%L)', (select id from padj_ids where label = 'swap')),
  'the lapsed runner takes the swap back'
);
select results_eq(
  $$ select wo.scheduled_date - d0 from plan_workouts wo, padj_day
     where wo.id in ('d1add1ad-0000-0000-0000-000000000002', 'd1add1ad-0000-0000-0000-000000000005')
     order by wo.id $$,
  $$ values (1), (5) $$,
  'and both runs are back on their own days'
);

-- ── Back-to-back advice ────────────────────────────────────────────────────
reset role;
set local "request.jwt.claims" = '';
update user_profiles set subscription_tier = 'pro' where id = 'ad2ad2ad-0000-0000-0000-000000000001';
set local role authenticated;
set local "request.jwt.claims" = '{"sub":"ad2ad2ad-0000-0000-0000-000000000001","role":"authenticated"}';

-- The second long day of week 0 becomes an easy run, so the first is no
-- longer the first of two.
insert into padj_ids
select 'second-day', apply_plan_adjustment('b1adb1ad-0000-0000-0000-000000000001', 'missed_long_run', 0, 'w0-long',
  jsonb_build_array(pg_temp.ch('04', 'reduce_after_gap', 3, 'long', 16000, 3, 'easy', 10000)));
select pg_temp.commit_checks();

select is(
  (select advice from plan_workouts where id = 'd1add1ad-0000-0000-0000-000000000003'),
  null,
  'an adjustment that breaks a pair of long days clears the first day''s advice'
);
select is(
  (select pa.changes->0->'restore'->>'advised_day_before' from plan_adjustments pa
   where pa.id = (select id from padj_ids where label = 'second-day')),
  'd1add1ad-0000-0000-0000-000000000003',
  'and the record names the workout that carried it'
);
select lives_ok(
  format('select revert_plan_adjustment(%L)', (select id from padj_ids where label = 'second-day')),
  'reverting it goes through'
);
select pg_temp.commit_checks();
select results_eq(
  $$ select kind::text, target_distance_m, advice from plan_workouts
     where id in ('d1add1ad-0000-0000-0000-000000000003', 'd1add1ad-0000-0000-0000-000000000004')
     order by id $$,
  $$ values ('long', 14000::numeric, 'back_to_back'), ('long', 16000::numeric, null::text) $$,
  'the pair is back and the first day says so again'
);

-- The first long day of week 1 becomes an easy run and loses its own advice.
-- Before the revert the runner makes the second day easy too, so the advice
-- would no longer be true and stays off.
insert into padj_ids
select 'first-day', apply_plan_adjustment('b1adb1ad-0000-0000-0000-000000000001', 'missed_long_run', 1, 'w1-long',
  jsonb_build_array(pg_temp.ch('12', 'reduce_after_gap', 8, 'long', 12000, 8, 'easy', 8000)));
select pg_temp.commit_checks();

select is(
  (select advice from plan_workouts where id = 'd1add1ad-0000-0000-0000-000000000012'),
  null,
  'a first long day that becomes easy loses its advice'
);
select is(
  (select pa.changes->0->'restore'->>'advice' from plan_adjustments pa
   where pa.id = (select id from padj_ids where label = 'first-day')),
  'back_to_back',
  'and the record keeps it'
);

reset role;
set local "request.jwt.claims" = '';
update plan_workouts set kind = 'easy', target_distance_m = 7000 where id = 'd1add1ad-0000-0000-0000-000000000013';
select pg_temp.commit_checks();
set local role authenticated;
set local "request.jwt.claims" = '{"sub":"ad2ad2ad-0000-0000-0000-000000000001","role":"authenticated"}';

select lives_ok(
  format('select revert_plan_adjustment(%L)', (select id from padj_ids where label = 'first-day')),
  'a revert after the next day stopped being a long run goes through'
);
select pg_temp.commit_checks();
select results_eq(
  $$ select kind::text, target_distance_m, advice from plan_workouts
     where id = 'd1add1ad-0000-0000-0000-000000000012' $$,
  $$ values ('long', 12000::numeric, null::text) $$,
  'the long run is back without advice that is no longer true'
);

-- ── Erasure and what the catalogue promises ────────────────────────────────
reset role;
set local "request.jwt.claims" = '';

select is(
  (select string_agg(a.attname::text || ':' || c.confrelid::regclass::text || ':' || c.confdeltype::text, ',' order by a.attname::text)
     from pg_constraint c
     join pg_attribute a on a.attrelid = c.conrelid and a.attnum = c.conkey[1]
    where c.conrelid = 'public.plan_adjustments'::regclass and c.contype = 'f'),
  'plan_id:training_plans:c,user_id:auth.users:c',
  'deleting the plan or the account deletes its adjustments'
);
select is(
  (select count(*)::int from plan_adjustments where user_id = 'ad2ad2ad-0000-0000-0000-000000000001'),
  3,
  'three adjustments are on record for the runner'
);
delete from training_plans where id = 'b1adb1ad-0000-0000-0000-000000000001';
select is(
  (select count(*)::int from plan_adjustments),
  (select count(*)::int from plan_adjustments where user_id <> 'ad2ad2ad-0000-0000-0000-000000000001'),
  'and go with the plan'
);
select ok(
  (select p.prosecdef and exists (select 1 from unnest(p.proconfig) cfg where cfg like 'search\_path=%')
   from pg_proc p where p.oid = 'public.revert_plan_adjustment(uuid)'::regprocedure)
  and not has_function_privilege('anon', 'public.revert_plan_adjustment(uuid)', 'execute')
  and has_function_privilege('authenticated', 'public.revert_plan_adjustment(uuid)', 'execute')
  and has_function_privilege('authenticated', 'public.apply_plan_adjustment(uuid, text, integer, text, jsonb)', 'execute'),
  'replacing the functions kept their definer settings and grants'
);
select ok(
  (select relrowsecurity from pg_class where oid = 'public.plan_adjustments'::regclass)
  and not has_table_privilege('anon', 'public.plan_adjustments', 'select'),
  'the table keeps row level security and anon reads none of it'
);

select * from finish();
rollback;
