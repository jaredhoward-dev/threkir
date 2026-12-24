-- Pins migration 20280428100000 (issue #1684 P5.2; decisions § 3219): a
-- connected app ticks planned workouts and pauses, resumes, renames and ends a
-- plan exactly as the runner's own app does.
--
--   1. Two runners hold the same coach's plan. One uses the app's own writes,
--      the other a connected app; after every action the plans, weeks,
--      workouts, refused run links, badges and notifications (the coach's
--      included) are the same.
--   2. The same call again writes nothing and says changed: false.
--   3. What the app asks about first needs its explicit argument, and what
--      changed on the phone meanwhile is refused in words.
--   4. private.plan_resume_shift answers plan_resume.test.ts's cases.
--   5. A workout done with an activity connected apps cannot read is refused
--      without naming its source; a name that mentions heart rate never leaves.
--   6. Another runner's plan, an athlete's plan and a template are not found.
--   7. The switch, an older consent page and a revoked connection refuse.
--   8. Only mcp_connector and service_role may call the five functions.
begin;
select plan(77);
-- What each consent page opens is mcp_consent_page_test.sql's subject.
select tests.connector_on_newest_page();
set local timezone = 'UTC';

-- A: the app. B: a connected app. C: coaches both. D: nobody to them.
insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
select ('5c000000-0000-4000-8000-0000000000' || k)::uuid, 'authenticated', 'authenticated', k || '@mcpupkeep.local', '', now(), now()
  from unnest(array['a1', 'b2', 'c3', 'd4']) k;
select tests.confirm_consent();
insert into user_settings (user_id, prefs)
select id, '{"time_zone": "UTC"}' from auth.users where email like '%@mcpupkeep.local'
  on conflict (user_id) do update set prefs = excluded.prefs;
insert into coach_athletes (coach_id, athlete_id, status, invite_token) values
  ('5c000000-0000-4000-8000-0000000000c3', '5c000000-0000-4000-8000-0000000000a1', 'active', 'mcpupkeep-a'),
  ('5c000000-0000-4000-8000-0000000000c3', '5c000000-0000-4000-8000-0000000000b2', 'active', 'mcpupkeep-b');
insert into private.feature_flags (name, enabled) values ('mcp_plan_upkeep', true)
  on conflict (name) do update set enabled = excluded.enabled;
insert into auth.sessions (id, user_id, created_at, updated_at) values
  ('5c000000-0000-4000-8000-00000000005b', '5c000000-0000-4000-8000-0000000000b2', now(), now()),
  ('5c000000-0000-4000-8000-00000000005c', '5c000000-0000-4000-8000-0000000000c3', now(), now());

create function pg_temp.id(p text) returns uuid language sql immutable as $$
  select ('5c000000-0000-4000-8000-0000000' || p)::uuid;
$$;

-- Six weeks from 21 days ago, a workout on the second and third day of each;
-- week 0's third day is a rest day. Ids end in the owner's letter.
create function pg_temp.mk_plan(p_owner uuid, p_letter text) returns void language plpgsql as $$
begin
  insert into training_plans (id, user_id, name, goal_event, goal_distance_m, start_date, end_date, days_per_week, status, assigned_by_coach_id)
  values (pg_temp.id('1000' || p_letter), p_owner, 'Autumn 10k', 'distance_10k', 10000,
          current_date - 21, current_date + 20, 3, 'active', pg_temp.id('000c3'));
  insert into plan_weeks (id, plan_id, week_index, phase, target_volume_m)
  select pg_temp.id('200' || i || p_letter), pg_temp.id('1000' || p_letter), i, 'base', 10000 from generate_series(0, 5) i;
  insert into plan_workouts (id, week_id, scheduled_date, kind, target_distance_m)
  select pg_temp.id('30' || d || i || p_letter), pg_temp.id('200' || i || p_letter), current_date - 21 + 7 * i + d,
         case when i = 0 and d = 2 then 'rest' else 'easy' end::workout_kind,
         case when i = 0 and d = 2 then null else 5000 end
    from generate_series(0, 5) i, generate_series(1, 2) d;
  insert into runs (id, user_id, started_at, duration_s, distance_m, source, activity_type)
  values (pg_temp.id('4000' || p_letter), p_owner, '2024-05-01T08:00:00Z', 1800, 5000, 'app', 'run');
  update plan_workouts set completed_run_id = pg_temp.id('4000' || p_letter), completed_at = now()
   where id = pg_temp.id('3011' || p_letter);
  update plan_workouts set skipped_at = now() where id = pg_temp.id('3012' || p_letter);
end;
$$;
select pg_temp.mk_plan(pg_temp.id('000a1'), 'a');
select pg_temp.mk_plan(pg_temp.id('000b2'), 'b');

-- Everything these actions may touch, with the owner taken out of it.
create function pg_temp.state(p_owner uuid, p_letter text) returns jsonb language sql security definer as $$
  select jsonb_build_object(
    'plan', (select to_jsonb(p) - 'id' - 'user_id' from public.training_plans p where p.id = pg_temp.id('1000' || p_letter)),
    'weeks', (select jsonb_agg(to_jsonb(w) - 'id' - 'plan_id' order by w.week_index) from public.plan_weeks w
               where w.plan_id = pg_temp.id('1000' || p_letter)),
    'workouts', (select jsonb_agg(to_jsonb(o) - 'id' - 'week_id' - 'completed_run_id' - 'updated_by'
                          || jsonb_build_object('linked', o.completed_run_id is not null, 'by_owner', o.updated_by = p_owner)
                          order by o.scheduled_date)
                   from public.plan_workouts o join public.plan_weeks w on w.id = o.week_id
                  where w.plan_id = pg_temp.id('1000' || p_letter)),
    'refused_links', (select count(*) from private.plan_workout_link_refusals r where r.run_id = pg_temp.id('4000' || p_letter)),
    'runs', (select count(*) from public.runs r where r.user_id = p_owner),
    'badges', (select jsonb_agg(distinct a.badge_key) from public.achievements a where a.user_id = p_owner),
    'told', (select jsonb_agg(n.kind order by n.kind) from public.notifications n where p_owner in (n.user_id, n.actor_id)));
$$;
create function pg_temp.a() returns jsonb language sql as $$ select pg_temp.state(pg_temp.id('000a1'), 'a'); $$;
create function pg_temp.b() returns jsonb language sql as $$ select pg_temp.state(pg_temp.id('000b2'), 'b'); $$;

create function pg_temp.act_as(p_who text) returns void language sql as $$
  select set_config('request.jwt.claims', case p_who
    when 'app' then '{"sub":"5c000000-0000-4000-8000-0000000000b2","role":"mcp_connector","session_id":"5c000000-0000-4000-8000-00000000005b","client_id":"c1"}'
    when 'coach' then '{"sub":"5c000000-0000-4000-8000-0000000000c3","role":"mcp_connector","session_id":"5c000000-0000-4000-8000-00000000005c","client_id":"c1"}'
    when 'revoked' then '{"sub":"5c000000-0000-4000-8000-0000000000b2","role":"mcp_connector","session_id":"5c000000-0000-4000-8000-0000000000ff","client_id":"c1"}'
    when 'a' then '{"sub":"5c000000-0000-4000-8000-0000000000a1","role":"authenticated"}'
  end, true);
$$;

-- One call as the connector, or one app write as runner A.
create function pg_temp.connector(p_sql text, p_who text default 'app') returns jsonb language plpgsql as $$
declare r jsonb;
begin
  perform pg_temp.act_as(p_who);
  set local role mcp_connector;
  execute 'select ' || p_sql into r;
  reset role;
  perform set_config('request.jwt.claims', '', true);
  return r;
end;
$$;
create function pg_temp.app(p_sql text) returns void language plpgsql as $$
begin
  perform pg_temp.act_as('a');
  set local role authenticated;
  execute p_sql;
  reset role;
  perform set_config('request.jwt.claims', '', true);
end;
$$;
create function pg_temp.refused_code(p_sql text) returns text language plpgsql as $$
begin
  perform pg_temp.connector(p_sql);
  return null;
exception when others then
  return sqlstate;
end;
$$;
create function pg_temp.w(p text) returns text language sql as $$ select quote_literal(pg_temp.id(p)); $$;

select is(pg_temp.b(), pg_temp.a(), 'the two plans start the same');
select ok(pg_temp.a() -> 'workouts' @> '[{"linked": true}]', 'with a workout done by a run');

-- ── 1, 2, 3. Workouts ──
select is(pg_temp.connector('mcp_mark_planned_workout(' || pg_temp.w('3010b') || ', true)') - 'workout_id' - 'plan_id',
  jsonb_build_object('date', current_date - 20, 'kind', 'easy', 'done', true, 'changed', true, 'run_unlinked', false, 'skip_cleared', false),
  'a workout is ticked done');
select pg_temp.app($$update plan_workouts set completed_run_id = null, manually_completed = true, completed_at = now(), skipped_at = null where id = $$ || pg_temp.w('3010a'));
select is(pg_temp.b(), pg_temp.a(), 'as the app ticks it');
create temporary table version on commit drop as select ctid as v from plan_workouts where id = pg_temp.id('3010b');
select is(pg_temp.connector('mcp_mark_planned_workout(' || pg_temp.w('3010b') || ', true)') -> 'changed', 'false', 'ticking it again changes nothing');
select is((select ctid from plan_workouts where id = pg_temp.id('3010b')), (select v from version), 'and writes nothing');

select is(pg_temp.connector('mcp_mark_planned_workout(' || pg_temp.w('3010b') || ', false)') -> 'changed', 'true', 'it is ticked off again');
select pg_temp.app($$update plan_workouts set completed_run_id = null, manually_completed = false, completed_at = null where id = $$ || pg_temp.w('3010a'));
select is(pg_temp.b(), pg_temp.a(), 'as the app does it');
select is(pg_temp.connector('mcp_mark_planned_workout(' || pg_temp.w('3010b') || ', false)') -> 'changed', 'false', 'and again changes nothing');

select throws_ok($$ select pg_temp.connector('mcp_mark_planned_workout(' || pg_temp.w('3012b') || ', true)') $$, 'MCPV1',
  format('The workout on %s is marked skipped, and marking it done clears that. Ask the runner, and send confirmed only after a clear yes.', current_date - 6),
  'a skip set on the phone is not overwritten without a yes');
select is(pg_temp.connector('mcp_mark_planned_workout(' || pg_temp.w('3012b') || ', false)') -> 'changed', 'false', 'a skipped workout is already not done');
select is(pg_temp.b(), pg_temp.a(), 'and stays skipped');
select is(pg_temp.connector('mcp_mark_planned_workout(' || pg_temp.w('3012b') || ', true, true)') -> 'skip_cleared', 'true', 'with a yes it is done');
select pg_temp.app($$update plan_workouts set completed_run_id = null, manually_completed = true, completed_at = now(), skipped_at = null where id = $$ || pg_temp.w('3012a'));
select is(pg_temp.b(), pg_temp.a(), 'and no longer skipped, as in the app');

select is(pg_temp.connector('mcp_mark_planned_workout(' || pg_temp.w('3011b') || ', true)') -> 'changed', 'false', 'a workout done by a run is already done');
select is(pg_temp.b(), pg_temp.a(), 'and keeps its run');
select throws_like($$ select pg_temp.connector('mcp_mark_planned_workout(' || pg_temp.w('3011b') || ', false)') $$,
  '%was done with a recorded run. Marking it not done unlinks that run%', 'unlinking a run is asked first, as in the app');
select is(pg_temp.connector('mcp_mark_planned_workout(' || pg_temp.w('3011b') || ', false, true)') -> 'run_unlinked', 'true', 'with a yes the run is unlinked');
select pg_temp.app($$update plan_workouts set completed_run_id = null, manually_completed = false, completed_at = null where id = $$ || pg_temp.w('3011a'));
select is(pg_temp.b(), pg_temp.a(), 'as in the app');
select is(pg_temp.b() -> 'refused_links', '1', 'so the run is not linked by itself again');
select is(pg_temp.b() -> 'runs', '1', 'and the run stays');

select throws_ok($$ select pg_temp.connector('mcp_mark_planned_workout(' || pg_temp.w('3020b') || ', true)') $$, 'MCPV1',
  'That day is a rest day, so there is nothing to mark done.', 'a rest day has nothing to tick, as in the app');
select throws_ok($$ select pg_temp.connector('mcp_mark_planned_workout(' || pg_temp.w('3010b') || ', null)') $$, 'MCPV1',
  'Say whether the workout was done or not done.', 'done or not has to be said');

-- ── 5. An activity connected apps cannot read ──
create temporary table refusals (source text, message text) on commit drop;
do $$
declare s text;
begin
  foreach s in array array['healthkit', 'healthconnect', 'strava', 'garmin'] loop
    delete from public.runs where id = pg_temp.id('5000b');
    insert into public.runs (id, user_id, started_at, duration_s, distance_m, source, activity_type)
    values (pg_temp.id('5000b'), pg_temp.id('000b2'), '2024-06-01T08:00:00Z', 1800, 5000, s, 'run');
    update public.plan_workouts set completed_run_id = pg_temp.id('5000b'), completed_at = now() where id = pg_temp.id('3021b');
    begin
      perform pg_temp.connector('mcp_mark_planned_workout(' || pg_temp.w('3021b') || ', false, true)');
      insert into refusals values (s, 'not refused');
    exception when sqlstate 'MCPV1' then
      insert into refusals values (s, sqlerrm);
    end;
  end loop;
end;
$$;
select is((select count(*)::int from refusals where message like '%an activity connected apps cannot read%'), 4,
  'a workout done with a hidden activity is refused, yes or no');
select is((select count(distinct message)::int from refusals), 1, 'in the same words whichever app it came from');
select ok((select bool_and(message !~* 'strava|garmin|apple|health|5000b') from refusals), 'which name no source and no run');
select isnt((select completed_run_id from plan_workouts where id = pg_temp.id('3021b')), null, 'and the run stays linked');
update plan_workouts set completed_run_id = null, completed_at = null where id in (pg_temp.id('3021a'), pg_temp.id('3021b'));
delete from runs where id = pg_temp.id('5000b');
select is(pg_temp.b(), pg_temp.a(), 'the two plans are level again');

-- ── Rename ──
select is(pg_temp.connector('mcp_rename_training_plan(' || pg_temp.w('1000b') || $$, 'Autumn 10k', '  Winter 10k ')$$) - 'plan_id',
  jsonb_build_object('changed', true, 'status', 'active', 'name', 'Winter 10k', 'name_withheld', false, 'previous_name', 'Autumn 10k',
                     'start_date', current_date - 21, 'end_date', current_date + 20, 'written_by', 'coach'), 'a plan is renamed, and says whose words it holds');
select pg_temp.app($$update training_plans set name = 'Winter 10k' where id = $$ || pg_temp.w('1000a'));
select is(pg_temp.b(), pg_temp.a(), 'as the app renames it');
select is(pg_temp.connector('mcp_rename_training_plan(' || pg_temp.w('1000b') || $$, 'Autumn 10k', 'Winter 10k')$$) -> 'changed', 'false', 'the same name again changes nothing');
select throws_like($$ select pg_temp.connector('mcp_rename_training_plan(' || pg_temp.w('1000b') || ', ''Autumn 10k'', ''Spring 10k'')') $$,
  'The plan''s name is not the current_name you sent%', 'a name changed on the phone is not overwritten');
select throws_like($$ select pg_temp.connector('mcp_rename_training_plan(' || pg_temp.w('1000b') || ', null, ''Spring 10k'')') $$,
  'The plan''s name is not the current_name you sent%', 'nor is it with no current name');
select throws_ok($$ select pg_temp.connector('mcp_rename_training_plan(' || pg_temp.w('1000b') || ', ''Winter 10k'', '' '')') $$, 'MCPV1',
  'The new name is empty.', 'an empty name is refused');
select throws_ok($$ select pg_temp.connector('mcp_rename_training_plan(' || pg_temp.w('1000b') || ', ''Winter 10k'', repeat(''x'', 121))') $$, 'MCPV1',
  'plan: new_name is longer than 120 characters', 'and one too long');
select throws_like($$ select pg_temp.connector('mcp_rename_training_plan(' || pg_temp.w('1000b') || ', ''Winter 10k'', ''HR under 150'')') $$,
  '%cannot give a plan a name that mentions heart rate%', 'and one that mentions heart rate');
update training_plans set name = 'Keep HR under 150' where id = pg_temp.id('1000b');
select throws_ok($$ select pg_temp.connector('mcp_rename_training_plan(' || pg_temp.w('1000b') || ', null, ''Spring 10k'')') $$, 'MCPV1',
  'This plan''s name mentions heart rate, so connected apps cannot see it or change it; the runner can rename the plan in Threkir.',
  'a withheld name is not replaced, nor repeated');
create temporary table withheld on commit drop as
  select pg_temp.connector('mcp_pause_training_plan(' || pg_temp.w('1000b') || ')') as r;
select is((select jsonb_build_array(r -> 'name', r -> 'name_withheld') from withheld), '[null, true]', 'pausing it withholds the name');
update training_plans set name = 'Winter 10k', status = 'active' where id = pg_temp.id('1000b');

-- ── Pause and resume ──
select is(pg_temp.connector('mcp_pause_training_plan(' || pg_temp.w('1000b') || ')') -> 'status', '"paused"', 'a plan is paused');
select pg_temp.app($$update training_plans set status = 'paused' where id = $$ || pg_temp.w('1000a'));
select is(pg_temp.b(), pg_temp.a(), 'as the app pauses it');
update training_plans set paused_at = now() - interval '10 days' where id in (pg_temp.id('1000a'), pg_temp.id('1000b'));
select is(pg_temp.connector('mcp_pause_training_plan(' || pg_temp.w('1000b') || ')') -> 'changed', 'false', 'pausing it again changes nothing');
select is(pg_temp.b(), pg_temp.a(), 'and keeps the day it was paused');

-- Paused ten days ago in week 1; today is the first day of week 3.
select throws_ok($$ select pg_temp.connector('mcp_resume_training_plan(' || pg_temp.w('1000b') || ')') $$, 'MCPV1',
  format('Resuming this plan now moves the weeks not yet started back 2 week(s), so it would end on %s instead of %s. Tell the runner, and call again with that new_end_date after a clear yes.', current_date + 34, current_date + 20),
  'a resume that moves weeks is asked first, with the new end date, as in the app');
select throws_like($$ select pg_temp.connector('mcp_resume_training_plan(' || pg_temp.w('1000b') || ', current_date + 27)') $$,
  'Resuming this plan now moves the weeks not yet started back 2 week(s)%', 'and refused when the date agreed is no longer the one');
insert into training_plans (id, user_id, name, goal_event, goal_distance_m, start_date, end_date, status)
values (pg_temp.id('1001b'), pg_temp.id('000b2'), 'HR plan', 'distance_5k', 5000, current_date + 25, current_date + 60, 'active');
select throws_ok($$ select pg_temp.connector('mcp_resume_training_plan(' || pg_temp.w('1000b') || ', current_date + 34)') $$, 'MCPV1',
  'Another active plan covers some of the same dates, so this one cannot be resumed. The other plan has to be paused or ended first.',
  'a plan started meanwhile on the moved dates is not overlapped');
delete from training_plans where id = pg_temp.id('1001b');
select is(pg_temp.connector('mcp_resume_training_plan(' || pg_temp.w('1000b') || ', current_date + 34)') -> 'weeks_moved', '2', 'with the date it is resumed');
select pg_temp.app('select resume_training_plan(' || pg_temp.w('1000a') || ', 2, 2)');
select is(pg_temp.b(), pg_temp.a(), 'as the app resumes it, weeks and workouts moved alike');
select is(pg_temp.connector('mcp_resume_training_plan(' || pg_temp.w('1000b') || ', current_date + 34)') -> 'changed', 'false', 'resuming it again changes nothing');
select is(pg_temp.b(), pg_temp.a(), 'and moves nothing twice');
select pg_temp.connector('mcp_pause_training_plan(' || pg_temp.w('1000b') || ')');
select throws_like($$ select pg_temp.connector('mcp_resume_training_plan(' || pg_temp.w('1000b') || ', current_date + 41)') $$,
  'Resuming this plan now moves nothing%', 'a move that is not needed is not made');
select is(pg_temp.connector('mcp_resume_training_plan(' || pg_temp.w('1000b') || ')') -> 'weeks_moved', '0', 'paused and resumed the same week needs no date');
select is(pg_temp.b(), pg_temp.a(), 'and leaves the plan as it was');

-- ── 4. The app's shift ──
select results_eq(
  $$ select v.n, s.from_week_index, s.weeks
       from (values (1, '2026-06-17'::date, '2026-07-08'::date), (2, '2026-06-15', '2026-06-20'), (3, '2026-06-20', '2026-06-22'),
                    (4, '2026-05-20', '2026-06-22'), (5, null, '2026-06-22'), (6, '2026-08-18', '2026-09-15'),
                    (7, '2026-06-02', '2028-06-02')) v(n, paused, today)
       left join lateral private.plan_resume_shift('2026-06-01', v.paused, v.today, 11) s on true
      order by v.n $$,
  $$ values (1, 3, 3), (2, null, null), (3, 3, 1), (4, null, null), (5, null, null), (6, null, null), (7, 1, 52) $$,
  'plan_resume.test.ts''s cases give the same weeks');
select results_eq(
  $$ select v.n, s.from_week_index, s.weeks
       from (values (1, '2026-08-26'::date, '2026-09-09'::date, 14), (2, '2026-09-02', '2026-09-09', 14),
                    (3, '2026-09-09', '2026-09-23', 14), (4, '2026-06-02', '2026-06-22', null)) v(n, paused, today, last)
       left join lateral private.plan_resume_shift('2026-06-01', v.paused, v.today, v.last) s on true
      order by v.n $$,
  $$ values (1, 13, 2), (2, 14, 1), (3, null, null), (4, null, null) $$,
  'and so do its cases for a plan whose weeks an earlier resume moved, or that has none');

-- ── End ──
select throws_like($$ select pg_temp.connector('mcp_end_training_plan(' || pg_temp.w('1000b') || ', ''abandoned'')') $$,
  'The runner has not allowed this app to make this kind of change.%', 'an app the runner has not let edit cannot end a plan');
create or replace function private.mcp_app_level() returns text language sql stable security definer set search_path = '' as $$ select 'edit'::text $$;
select throws_ok($$ select pg_temp.connector('mcp_end_training_plan(' || pg_temp.w('1000b') || ', null)') $$, 'MCPV1',
  'end_as must be completed or abandoned.', 'how it ends has to be said');
select throws_like($$ select pg_temp.connector('mcp_end_training_plan(' || pg_temp.w('1000b') || ', ''completed'')') $$,
  'This plan runs until %', 'a plan still running cannot be filed as completed, as in the app');
update training_plans set start_date = start_date - 60, end_date = end_date - 60 where id in (pg_temp.id('1000a'), pg_temp.id('1000b'));
select pg_temp.connector('mcp_pause_training_plan(' || pg_temp.w('1000b') || ')');
select throws_like($$ select pg_temp.connector('mcp_end_training_plan(' || pg_temp.w('1000b') || ', ''completed'')') $$,
  'This plan is paused, so it cannot be filed as completed%', 'nor one paused meanwhile on the phone');
select is((select status from training_plans where id = pg_temp.id('1000b')), 'paused', 'which stays paused');
update training_plans set status = 'active' where id = pg_temp.id('1000b');
select is(pg_temp.connector('mcp_end_training_plan(' || pg_temp.w('1000b') || $$, 'completed')$$) -> 'status', '"completed"', 'a plan past its last day is completed');
select pg_temp.app($$update training_plans set status = 'completed' where status = 'active' and id = $$ || pg_temp.w('1000a'));
select is(pg_temp.b(), pg_temp.a(), 'as Finish plan does it');
select ok(jsonb_array_length(pg_temp.b() -> 'badges') > 0, 'badge included');
select is(pg_temp.connector('mcp_end_training_plan(' || pg_temp.w('1000b') || $$, 'completed')$$) -> 'changed', 'false', 'ending it again changes nothing');
select throws_like($$ select pg_temp.connector('mcp_end_training_plan(' || pg_temp.w('1000b') || ', ''abandoned'')') $$,
  'This plan has already ended (it is completed)%', 'a finished plan is not relabelled');
select throws_like($$ select pg_temp.connector('mcp_pause_training_plan(' || pg_temp.w('1000b') || ')') $$,
  'This plan has already ended%', 'nor paused');
select throws_like($$ select pg_temp.connector('mcp_mark_planned_workout(' || pg_temp.w('3010b') || ', true)') $$,
  'This plan has already ended%', 'nor ticked');

update training_plans set status = 'active' where id in (pg_temp.id('1000a'), pg_temp.id('1000b'));
select is(pg_temp.connector('mcp_end_training_plan(' || pg_temp.w('1000b') || $$, 'abandoned')$$) -> 'status', '"abandoned"', 'a plan is abandoned');
select pg_temp.app($$update training_plans set status = 'abandoned' where id = $$ || pg_temp.w('1000a'));
select is(pg_temp.b(), pg_temp.a(), 'as Abandon plan does it');
select is((select count(*)::int from notifications where user_id = pg_temp.id('000c3')), 0, 'and through all of it the coach was told nothing, as in the app');

-- ── 6. Whose plan ──
update training_plans set status = 'active' where id in (pg_temp.id('1000a'), pg_temp.id('1000b'));
select throws_ok($$ select pg_temp.connector('mcp_mark_planned_workout(' || pg_temp.w('3010a') || ', true)') $$, 'MCPN1',
  'The runner has no planned workout of their own with that id.', 'another runner''s workout is not found');
select is((select array_agg(pg_temp.refused_code(q) order by q) from unnest(array[
    'mcp_pause_training_plan(' || pg_temp.w('1000a') || ')',
    'mcp_resume_training_plan(' || pg_temp.w('1000a') || ')',
    'mcp_rename_training_plan(' || pg_temp.w('1000a') || $$, 'Winter 10k', 'x')$$,
    'mcp_end_training_plan(' || pg_temp.w('1000a') || $$, 'abandoned')$$]) q),
  array['MCPN1', 'MCPN1', 'MCPN1', 'MCPN1'], 'nor is their plan');
select throws_ok($$ select pg_temp.connector('mcp_mark_planned_workout(' || pg_temp.w('3010b') || ', true)', 'coach') $$, 'MCPN1',
  'The runner has no planned workout of their own with that id.', 'a coach''s connected app does not reach an athlete''s workout');
update training_plans set status = 'paused', is_template = true where id = pg_temp.id('1000b');
select throws_ok($$ select pg_temp.connector('mcp_pause_training_plan(' || pg_temp.w('1000b') || ')') $$, 'MCPN1',
  'The runner has no plan of their own with that id.', 'nor a template');
update training_plans set is_template = false, status = 'active' where id = pg_temp.id('1000b');

-- ── 7. Switch, page, connection ──
select throws_ok($$ select pg_temp.connector('mcp_pause_training_plan(' || pg_temp.w('1000b') || ')', 'revoked') $$, 'MCPF1',
  'Access to Threkir was revoked or has expired; reconnect the connector.', 'a revoked connection is refused');
update private.feature_flags set enabled = false where name = 'mcp_plan_upkeep';
select is((select array_agg(distinct pg_temp.refused_code(q)) from unnest(array[
    'mcp_mark_planned_workout(' || pg_temp.w('3010b') || ', true)',
    'mcp_pause_training_plan(' || pg_temp.w('1000b') || ')',
    'mcp_resume_training_plan(' || pg_temp.w('1000b') || ')',
    'mcp_rename_training_plan(' || pg_temp.w('1000b') || $$, 'Winter 10k', 'x')$$,
    'mcp_end_training_plan(' || pg_temp.w('1000b') || $$, 'abandoned')$$]) q),
  array['MCPF1'], 'switched off, all five are refused');
update private.feature_flags set enabled = true where name = 'mcp_plan_upkeep';
create or replace function private.mcp_consent_page() returns integer language sql stable security definer set search_path = '' as 'select 2';
select throws_like($$ select pg_temp.connector('mcp_pause_training_plan(' || pg_temp.w('1000b') || ')') $$,
  'The Threkir page the runner approved this app on did not list this.%', 'and so is an app approved on page 2');

-- ── 8. Who may call ──
select is(
  (select array_agg(distinct array[has_function_privilege('mcp_connector', p.oid, 'execute'), has_function_privilege('service_role', p.oid, 'execute'),
                                   has_function_privilege('anon', p.oid, 'execute'), has_function_privilege('authenticated', p.oid, 'execute')])
     from pg_proc p where p.pronamespace = 'public'::regnamespace
      and p.proname in ('mcp_mark_planned_workout', 'mcp_pause_training_plan', 'mcp_resume_training_plan', 'mcp_rename_training_plan', 'mcp_end_training_plan')),
  array[array[true, true, false, false]], 'only the connector''s role and service_role call them');

select * from finish();
rollback;
