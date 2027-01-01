-- Pins migration 20280806200000 (issue #1753, decisions § 3661): a coach who
-- had seen that a plan adjusted itself is told, once, when the runner puts the
-- week back; a coach who had not seen it has the notice withdrawn and hears
-- nothing; and the adjustment keeps how many workouts went back.
--
-- One coach, and one runner with one plan per case. now() stands still inside
-- the transaction, so each apply is dated by hand, in hours before now.

begin;
select plan(41);

create function pg_temp.runner(p_n int) returns uuid language sql immutable as $$
  select ('ad6ad6ad-0000-0000-0000-0000000001' || lpad(p_n::text, 2, '0'))::uuid;
$$;
create function pg_temp.the_plan(p_n int) returns uuid language sql immutable as $$
  select ('b6adb6ad-0000-0000-0000-0000000000' || lpad(p_n::text, 2, '0'))::uuid;
$$;
create function pg_temp.workout(p_n int, p_w int) returns uuid language sql immutable as $$
  select ('d6add6ad-0000-0000-0000-00000000' || lpad(p_n::text, 2, '0') || lpad(p_w::text, 2, '0'))::uuid;
$$;

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
select id, 'authenticated', 'authenticated', 'prn-' || id || '@padj.local', '', now(), now()
from (
  select pg_temp.runner(n) as id from generate_series(1, 13) n
  union all select 'ad6ad6ad-0000-0000-0000-000000000001'::uuid
  union all select 'ad6ad6ad-0000-0000-0000-000000000002'::uuid
) u
on conflict (id) do nothing;
insert into user_profiles (id, display_name, subscription_tier)
select id, 'Prn', 'pro' from auth.users where id::text like 'ad6ad6ad-%'
on conflict (id) do nothing;
insert into user_settings (user_id, prefs)
select id, '{"time_zone":"UTC"}'::jsonb from auth.users where id::text like 'ad6ad6ad-%'
on conflict (user_id) do update set prefs = excluded.prefs;

insert into coach_athletes (coach_id, athlete_id, status, invite_token, accepted_at)
select 'ad6ad6ad-0000-0000-0000-000000000001', pg_temp.runner(n), 'active', 'prn-tok-' || n, now() - interval '100 hours'
from generate_series(1, 13) n;

create temp table prn_day on commit drop as
  select ((now() at time zone 'UTC')::date + 7) as d0;

-- Runner 9 made their plan themselves; the coach assigned every other one.
insert into training_plans (id, user_id, name, goal_event, goal_distance_m, start_date, end_date, days_per_week, status, is_template, is_public_template, assigned_by_coach_id)
select pg_temp.the_plan(n), pg_temp.runner(n), 'Plan ' || n, 'distance_10k', 10000, d0, d0 + 20, 4, 'active', false, false,
  case when n <> 9 then 'ad6ad6ad-0000-0000-0000-000000000001'::uuid end
from prn_day, generate_series(1, 13) n;
insert into plan_weeks (id, plan_id, week_index, phase, target_volume_m)
select ('c6adc6ad-0000-0000-0000-0000000000' || lpad(n::text, 2, '0'))::uuid, pg_temp.the_plan(n), 0, 'base', 24000
from generate_series(1, 13) n;
insert into plan_workouts (id, week_id, scheduled_date, kind, target_distance_m)
select pg_temp.workout(n, w), ('c6adc6ad-0000-0000-0000-0000000000' || lpad(n::text, 2, '0'))::uuid, d0 + w, 'easy', 6000
from prn_day, generate_series(1, 13) n, generate_series(1, 4) w;

create temp table prn_ids (label text primary key, id uuid, runner int) on commit drop;

-- Runner p_n's plan eases the named 6 km runs to 5 km, p_hours ago.
create function pg_temp.adjust(p_n int, p_label text, p_workouts int[], p_hours int) returns void language plpgsql as $$
declare
  v_id uuid;
begin
  perform set_config('request.jwt.claims', json_build_object('sub', pg_temp.runner(p_n), 'role', 'authenticated')::text, true);
  select public.apply_plan_adjustment(pg_temp.the_plan(p_n), 'missed_days', 0, p_label, (
    select jsonb_agg(jsonb_build_object(
      'workout_id', pg_temp.workout(p_n, w),
      'reason', 'reduce_after_gap',
      'before', jsonb_build_object('scheduled_date', d0 + w, 'kind', 'easy', 'target_distance_m', 6000),
      'after', jsonb_build_object('scheduled_date', d0 + w, 'kind', 'easy', 'target_distance_m', 5000)))
    from prn_day, unnest(p_workouts) w)) into v_id;
  insert into prn_ids values (p_label, v_id, p_n);
  update public.plan_adjustments set created_at = now() - make_interval(hours => p_hours) where id = v_id;
  update public.notifications set created_at = now() - make_interval(hours => p_hours)
  where kind = 'plan_adjusted' and plan_id = pg_temp.the_plan(p_n) and read_at is null;
end;
$$;

create function pg_temp.put_back(p_label text) returns integer language plpgsql as $$
declare
  v prn_ids%rowtype;
begin
  select * into v from prn_ids where label = p_label;
  perform set_config('request.jwt.claims', json_build_object('sub', pg_temp.runner(v.runner), 'role', 'authenticated')::text, true);
  return public.revert_plan_adjustment(v.id);
end;
$$;

create function pg_temp.coach_reads(p_n int) returns void language sql as $$
  update public.notifications set read_at = now() where plan_id = pg_temp.the_plan(p_n) and read_at is null;
$$;

-- Every notice about runner p_n's plan adjusting or going back, as
-- 'adjusted read, reverted unread'; whoever it was sent to.
create function pg_temp.notices(p_n int) returns text language sql as $$
  select coalesce(string_agg(
    case kind when 'plan_adjusted' then 'adjusted' else 'reverted' end
      || case when read_at is null then ' unread' else ' read' end,
    ', ' order by kind, created_at, read_at nulls last), 'none')
  from public.notifications
  where kind in ('plan_adjusted', 'plan_adjustment_reverted') and plan_id = pg_temp.the_plan(p_n);
$$;

select tests.confirm_consent();

-- ── 1. Read, then put back whole ───────────────────────────────────────────
select pg_temp.adjust(1, 'whole', '{1,2}', 10);
select is(
  (select restored_count from plan_adjustments where id = (select id from prn_ids where label = 'whole')),
  null::integer,
  'an adjustment in place has no restored count'
);
select pg_temp.coach_reads(1);
select is(pg_temp.put_back('whole'), 2, 'both runs go back');
select is(pg_temp.notices(1), 'adjusted read, reverted unread', 'a coach who had read of the change is told the week is back');
select results_eq(
  $$ select user_id, actor_id, plan_id from notifications
     where kind = 'plan_adjustment_reverted' and plan_id = pg_temp.the_plan(1) $$,
  $$ values ('ad6ad6ad-0000-0000-0000-000000000001'::uuid, pg_temp.runner(1), pg_temp.the_plan(1)) $$,
  'the notice goes to the assigning coach, from the runner, about the plan'
);
select is(
  (select restored_count from plan_adjustments where id = (select id from prn_ids where label = 'whole')),
  2,
  'the adjustment keeps how many went back'
);
select pg_temp.coach_reads(1);
select is(pg_temp.put_back('whole'), 0, 'a second tap puts back nothing');
select is(pg_temp.notices(1), 'adjusted read, reverted read', 'and tells the coach nothing');
select is(
  (select restored_count from plan_adjustments where id = (select id from prn_ids where label = 'whole')),
  2,
  'nor does it change the count'
);

-- ── 2. Read, then put back in part ─────────────────────────────────────────
select pg_temp.adjust(2, 'part', '{1,2}', 10);
select pg_temp.coach_reads(2);
update plan_workouts set manually_completed = true, completed_at = now() where id = pg_temp.workout(2, 2);
select is(pg_temp.put_back('part'), 1, 'one of two runs goes back');
select is(pg_temp.notices(2), 'adjusted read, reverted unread', 'the coach is told of a week put back in part');
select is(
  (select restored_count from plan_adjustments where id = (select id from prn_ids where label = 'part')),
  1,
  'and the count says it was one'
);

-- ── 3. Read, and nothing could go back ─────────────────────────────────────
select pg_temp.adjust(3, 'nothing', '{1}', 10);
select pg_temp.coach_reads(3);
update plan_workouts set manually_completed = true, completed_at = now() where id = pg_temp.workout(3, 1);
select is(pg_temp.put_back('nothing'), 0, 'a run already done stays');
select is(pg_temp.notices(3), 'adjusted read', 'the plan is as the coach read it, so they are not told');
select is(
  (select restored_count from plan_adjustments where id = (select id from prn_ids where label = 'nothing')),
  0,
  'the count says none went back'
);

-- ── 4. Two in place, the first read and the second not ─────────────────────
select pg_temp.adjust(4, 'two-first', '{1}', 10);
select pg_temp.coach_reads(4);
select pg_temp.adjust(4, 'two-second', '{2}', 5);
select is(pg_temp.put_back('two-first'), 1, 'the runner puts the first back');
select is(
  pg_temp.notices(4), 'adjusted read, adjusted unread, reverted unread',
  'the coach is told of the one they had read, and keeps the notice of the one in place'
);
select is(pg_temp.put_back('two-second'), 1, 'then the second');
select is(
  pg_temp.notices(4), 'adjusted read, reverted unread',
  'the notice they had not read is withdrawn, and nothing is added for it'
);

-- ── 5. Change, put back, change again, put back again ──────────────────────
select pg_temp.adjust(5, 'quick-1', '{1}', 10);
select pg_temp.coach_reads(5);
select is(pg_temp.put_back('quick-1'), 1, 'a first change goes back');
update notifications set created_at = now() - interval '9 hours'
where kind = 'plan_adjustment_reverted' and plan_id = pg_temp.the_plan(5);
select pg_temp.adjust(5, 'quick-2', '{1}', 8);
update notifications set read_at = now() where kind = 'plan_adjusted' and plan_id = pg_temp.the_plan(5) and read_at is null;
select is(pg_temp.put_back('quick-2'), 1, 'a second one goes back too');
select is(
  pg_temp.notices(5), 'adjusted read, adjusted read, reverted unread',
  'the coach has one notice of a week put back, not two'
);
select is(
  (select created_at from notifications where kind = 'plan_adjustment_reverted' and plan_id = pg_temp.the_plan(5)),
  now(),
  'refreshed to the later one'
);

-- ── 6. The link ended after the coach read it ──────────────────────────────
select pg_temp.adjust(6, 'ended', '{1}', 10);
select pg_temp.coach_reads(6);
update coach_athletes set status = 'ended', ended_at = now() where athlete_id = pg_temp.runner(6);
select is(pg_temp.put_back('ended'), 1, 'the week goes back without the coach');
select is(pg_temp.notices(6), 'adjusted read', 'a former coach is not told');

-- ── 7. The coach cleared the notice from their list ────────────────────────
select pg_temp.adjust(7, 'cleared', '{1}', 10);
delete from notifications where kind = 'plan_adjusted' and plan_id = pg_temp.the_plan(7);
do $$ begin perform pg_temp.put_back('cleared'); end $$;
select is(pg_temp.notices(7), 'reverted unread', 'a coach who cleared the notice had seen it, and is told');

-- ── 8. A coach linked only after the plan adjusted ─────────────────────────
update coach_athletes set status = 'pending' where athlete_id = pg_temp.runner(8);
select pg_temp.adjust(8, 'later-link', '{1}', 10);
update coach_athletes set status = 'active', accepted_at = now() - interval '1 hour' where athlete_id = pg_temp.runner(8);
do $$ begin perform pg_temp.put_back('later-link'); end $$;
select is(pg_temp.notices(8), 'none', 'a coach who was never told of the change is not told it went back');

-- ── 9. A plan the runner made, though they have a coach ────────────────────
select pg_temp.adjust(9, 'own', '{1}', 10);
do $$ begin perform pg_temp.put_back('own'); end $$;
select is(pg_temp.notices(9), 'none', 'nobody is told of the runner''s own plan');

-- ── 10. The plan passes to a coach who was already linked ──────────────────
insert into coach_athletes (coach_id, athlete_id, status, invite_token, accepted_at)
select 'ad6ad6ad-0000-0000-0000-000000000002', pg_temp.runner(n), 'active', 'prn-tok-second-' || n, now() - interval '100 hours'
from unnest('{10,13}'::int[]) n;
select pg_temp.adjust(10, 'handover', '{1}', 10);
select pg_temp.coach_reads(10);
update training_plans set assigned_by_coach_id = 'ad6ad6ad-0000-0000-0000-000000000002' where id = pg_temp.the_plan(10);
do $$ begin perform pg_temp.put_back('handover'); end $$;
select is(pg_temp.notices(10), 'adjusted read', 'neither the coach who left the plan nor the one who took it over is told');

-- ── 11. Unread, one back in part and the other whole ───────────────────────
select pg_temp.adjust(11, 'mixed-part', '{1,2}', 10);
select pg_temp.adjust(11, 'mixed-whole', '{3}', 5);
update plan_workouts set manually_completed = true, completed_at = now() where id = pg_temp.workout(11, 2);
do $$ begin perform pg_temp.put_back('mixed-part'); end $$;
do $$ begin perform pg_temp.put_back('mixed-whole'); end $$;
select is(
  pg_temp.notices(11), 'adjusted unread',
  'an unread notice stays while part of a change it tells of is still in the plan, and nothing is added'
);

-- ── 12. A read one in place, an unread one put back ────────────────────────
select pg_temp.adjust(12, 'stands', '{1}', 10);
select pg_temp.coach_reads(12);
select pg_temp.adjust(12, 'unseen', '{2}', 5);
do $$ begin perform pg_temp.put_back('unseen'); end $$;
select is(
  pg_temp.notices(12), 'adjusted read',
  'an unread notice of a change that is gone is withdrawn though an earlier, read one is in place'
);

-- ── 13. The new coach reads of a later change, then an earlier one goes back ─
select pg_temp.adjust(13, 'before-handover', '{1}', 10);
select pg_temp.coach_reads(13);
update training_plans set assigned_by_coach_id = 'ad6ad6ad-0000-0000-0000-000000000002' where id = pg_temp.the_plan(13);
select pg_temp.adjust(13, 'after-handover', '{2}', 5);
select results_eq(
  $$ select t.label, n.coach_id
     from private.plan_adjustment_coach_notices n join prn_ids t on t.id = n.adjustment_id
     where t.runner = 13 order by t.label $$,
  $$ values ('after-handover', 'ad6ad6ad-0000-0000-0000-000000000002'::uuid),
            ('before-handover', 'ad6ad6ad-0000-0000-0000-000000000001'::uuid) $$,
  'each adjustment keeps the coach who was told of it'
);
select pg_temp.coach_reads(13);
do $$ begin perform pg_temp.put_back('before-handover'); end $$;
select is(
  pg_temp.notices(13), 'adjusted read, adjusted read',
  'reading of a later change does not make the new coach one who was told of the earlier'
);
do $$ begin perform pg_temp.put_back('after-handover'); end $$;
select results_eq(
  $$ select user_id from notifications where kind = 'plan_adjustment_reverted' and plan_id = pg_temp.the_plan(13) $$,
  $$ values ('ad6ad6ad-0000-0000-0000-000000000002'::uuid) $$,
  'they are told when the one they read of goes back'
);

-- ── Who reads what ─────────────────────────────────────────────────────────
set local role authenticated;
set local "request.jwt.claims" = '{"sub":"ad6ad6ad-0000-0000-0000-000000000001","role":"authenticated"}';
select is(
  (select count(*)::int from notifications where kind = 'plan_adjustment_reverted'),
  5,
  'the coach reads the five notices sent to them'
);
select results_eq(
  $$ select restored_count from plan_adjustments where plan_id = 'b6adb6ad-0000-0000-0000-000000000002' $$,
  $$ values (1) $$,
  'and how much of the week went back'
);
set local "request.jwt.claims" = '{"sub":"ad6ad6ad-0000-0000-0000-000000000101","role":"authenticated"}';
select is_empty(
  $$ select 1 from notifications where kind = 'plan_adjustment_reverted' $$,
  'the runner cannot read the coach''s notice'
);
set local "request.jwt.claims" = '{"sub":"ad6ad6ad-0000-0000-0000-000000000002","role":"authenticated"}';
select results_eq(
  $$ select plan_id from notifications where kind = 'plan_adjustment_reverted' $$,
  $$ values ('b6adb6ad-0000-0000-0000-000000000013'::uuid) $$,
  'and another coach reads only the one sent to them'
);

reset role;
select ok(
  not has_function_privilege('authenticated', 'private.settle_plan_adjustment_notice(uuid)', 'execute')
  and not has_function_privilege('anon', 'private.settle_plan_adjustment_notice(uuid)', 'execute')
  and not has_function_privilege('anon', 'public.revert_plan_adjustment(uuid)', 'execute')
  and has_function_privilege('authenticated', 'public.revert_plan_adjustment(uuid)', 'execute'),
  'only the revert itself can be called, and only signed in'
);
select ok(
  not has_table_privilege('authenticated', 'private.plan_adjustment_coach_notices', 'select')
  and not has_table_privilege('anon', 'private.plan_adjustment_coach_notices', 'select')
  and not has_table_privilege('service_role', 'private.plan_adjustment_coach_notices', 'select'),
  'nobody reads who was told of an adjustment'
);
select hasnt_function(
  'private', 'withdraw_plan_adjustment_notice', array['uuid', 'integer'],
  'the function it replaces is gone'
);
select is(
  (select convalidated from pg_constraint where conname = 'notifications_kind_check'),
  true,
  'the widened kind list is validated'
);

select * from finish();
rollback;
