-- Pins migration 20280410180000 (decisions § 3210): plan_workouts.advice holds
-- the generator's key for the first of two long days, its CHECK refuses an
-- unknown key, every function that copies or creates workouts carries it, and
-- the database clears it at commit once the next day is not a long run. The
-- pair straddles two weeks, so nothing may clear it before the transaction is
-- whole; pg_temp.commit_checks() stands in for the commit.

begin;
select plan(28);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
select ('ad3210ad-0000-4000-8000-0000000000a' || n)::uuid, 'authenticated', 'authenticated',
       'b2b' || n || '@b2b.local', '', now(), now()
  from generate_series(1, 6) n
on conflict (id) do nothing;
insert into user_profiles (id, display_name)
select ('ad3210ad-0000-4000-8000-0000000000a' || n)::uuid, 'B2B ' || n from generate_series(1, 6) n
on conflict (id) do nothing;
insert into coach_athletes (coach_id, athlete_id, status, invite_token) values
  ('ad3210ad-0000-4000-8000-0000000000a1', 'ad3210ad-0000-4000-8000-0000000000a2', 'active', 'tok-b2b-a2'),
  ('ad3210ad-0000-4000-8000-0000000000a1', 'ad3210ad-0000-4000-8000-0000000000a6', 'active', 'tok-b2b-a6');

create temp table b2b_out (label text primary key, plan_id uuid);
grant select, insert on b2b_out to authenticated;

create function pg_temp.commit_checks() returns void language plpgsql as $$
begin
  set constraints public.plan_workouts_recheck_advice_insert, public.plan_workouts_recheck_advice_update,
    public.plan_workouts_recheck_advice_delete, public.plan_weeks_recheck_workout_advice immediate;
  set constraints public.plan_workouts_recheck_advice_insert, public.plan_workouts_recheck_advice_update,
    public.plan_workouts_recheck_advice_delete, public.plan_weeks_recheck_workout_advice deferred;
end;
$$;

-- Four weeks. A long run on day 0 and day 6 of each, so days 6, 13 and 20 are
-- each the first of two; the last week tapers and ends on an easy day.
create function pg_temp.make_plan(p_label text, p_owner int, p_start date, p_status text) returns void
language plpgsql as $$
declare
  v_plan uuid;
  v_week uuid;
begin
  insert into training_plans (user_id, name, goal_event, goal_distance_m, start_date, end_date, days_per_week, status)
  values (('ad3210ad-0000-4000-8000-0000000000a' || p_owner)::uuid, 'B2B ' || p_label, 'custom', 100000,
          p_start, p_start + 27, 5, p_status)
  returning id into v_plan;
  for w in 0 .. 3 loop
    insert into plan_weeks (plan_id, week_index, phase, target_volume_m)
    values (v_plan, w, (case when w < 3 then 'build' else 'taper' end)::plan_phase, 50000)
    returning id into v_week;
    insert into plan_workouts (week_id, scheduled_date, kind, target_distance_m, advice) values
      (v_week, p_start + 7 * w, 'long', 25000, null),
      (v_week, p_start + 7 * w + 3, 'easy', 8000, null),
      (v_week, p_start + 7 * w + 6, (case when w < 3 then 'long' else 'easy' end)::workout_kind, 17000,
       case when w < 3 then 'back_to_back' end);
  end loop;
  insert into b2b_out values (p_label, v_plan);
end;
$$;

-- The plan days that carry the key, counted from the plan's start.
create function pg_temp.marked(p_label text) returns text language sql as $$
  select coalesce(string_agg((wo.scheduled_date - p.start_date)::text, ',' order by wo.scheduled_date), 'none')
    from b2b_out o
    join training_plans p on p.id = o.plan_id
    join plan_weeks w on w.plan_id = p.id
    join plan_workouts wo on wo.week_id = w.id
   where o.label = p_label and wo.advice = 'back_to_back';
$$;

create function pg_temp.workout(p_label text, p_day int) returns uuid language sql as $$
  select wo.id
    from b2b_out o
    join training_plans p on p.id = o.plan_id
    join plan_weeks w on w.plan_id = p.id
    join plan_workouts wo on wo.week_id = w.id
   where o.label = p_label and wo.scheduled_date = p.start_date + p_day;
$$;

select pg_temp.make_plan('source', 1, '2020-01-05', 'completed');
select pg_temp.commit_checks();

-- ── The column ──
select col_is_null('public', 'plan_workouts', 'advice', 'plan_workouts.advice is nullable');
select throws_ok(
  $$ update plan_workouts set advice = 'time_on_feet' where id = pg_temp.workout('source', 6) $$,
  '23514', null, 'plan_workouts_advice_check refuses a key outside the vocabulary');
select is(pg_temp.marked('source'), '6,13,20',
  'a first day written a week before its second keeps the key');

-- ── Every path that creates or copies workouts ──
set local role authenticated;
set local "request.jwt.claims" = '{"sub":"ad3210ad-0000-4000-8000-0000000000a1","role":"authenticated"}';
insert into b2b_out select 'created', create_training_plan(
  '{"name":"Created","goal_event":"custom","goal_distance_m":100000,"start_date":"2033-03-06","end_date":"2033-03-19","days_per_week":3}'::jsonb,
  '[{"week_index":0,"phase":"build","target_volume_m":10000,"workouts":[{"scheduled_date":"2033-03-12","kind":"long","target_distance_m":10000,"advice":"back_to_back"}]},
    {"week_index":1,"phase":"taper","target_volume_m":10000,"workouts":[{"scheduled_date":"2033-03-13","kind":"long","target_distance_m":10000}]}]'::jsonb,
  'refuse', true);
insert into b2b_out select 'untrue', create_training_plan(
  '{"name":"Untrue","goal_event":"custom","goal_distance_m":100000,"start_date":"2034-03-05","end_date":"2034-03-18","days_per_week":3}'::jsonb,
  '[{"week_index":0,"phase":"build","target_volume_m":10000,"workouts":[{"scheduled_date":"2034-03-11","kind":"long","target_distance_m":10000,"advice":"back_to_back"}]},
    {"week_index":1,"phase":"taper","target_volume_m":10000,"workouts":[{"scheduled_date":"2034-03-12","kind":"easy","target_distance_m":10000}]}]'::jsonb,
  'refuse', true);
insert into b2b_out select 'restarted', restart_training_plan(plan_id, current_date + 7) from b2b_out where label = 'source';
insert into b2b_out select 'library', publish_plan_to_library(plan_id) from b2b_out where label = 'source';
insert into b2b_out select 'cloned', clone_plan_template(plan_id, '2035-01-07', 'refuse') from b2b_out where label = 'library';
insert into b2b_out select 'assigned', assign_plan_to_athlete(plan_id, 'ad3210ad-0000-4000-8000-0000000000a2', '2035-01-07')
  from b2b_out where label = 'source';
reset role;
set local role authenticated;
set local "request.jwt.claims" = '{"sub":"ad3210ad-0000-4000-8000-0000000000a3","role":"authenticated"}';
insert into b2b_out select 'public_clone', clone_public_plan(plan_id, '2035-01-07', 'refuse') from b2b_out where label = 'library';
reset role;
select pg_temp.commit_checks();

select is(pg_temp.marked('created'), '6', 'create_training_plan stores the key from the payload');
select is(pg_temp.marked('untrue'), 'none', 'a payload that calls an easy next day long does not keep the key');
select is(pg_temp.marked('restarted'), '6,13,20', 'restart_training_plan carries the key');
select is(pg_temp.marked('library'), '6,13,20', 'publish_plan_to_library carries the key');
select is(pg_temp.marked('cloned'), '6,13,20', 'clone_plan_template carries the key');
select is(pg_temp.marked('assigned'), '6,13,20', 'assign_plan_to_athlete carries the key');
select is(pg_temp.marked('public_clone'), '6,13,20', 'clone_public_plan carries the key');

select pg_temp.make_plan('duplicated', 1, '2021-01-03', 'completed');
select pg_temp.make_plan('repeated', 4, current_date - 7, 'active');
select pg_temp.make_plan('after_break', 5, current_date - 14, 'active');
select pg_temp.make_plan('raced', 3, current_date - 7, 'active');
select pg_temp.commit_checks();

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"ad3210ad-0000-4000-8000-0000000000a1","role":"authenticated"}';
select duplicate_plan_week(plan_id, 1) from b2b_out where label = 'duplicated';
set local "request.jwt.claims" = '{"sub":"ad3210ad-0000-4000-8000-0000000000a4","role":"authenticated"}';
select repeat_plan_week(o.plan_id, current_date, w.id) from b2b_out o
  join plan_weeks w on w.plan_id = o.plan_id and w.week_index = 1 where o.label = 'repeated';
set local "request.jwt.claims" = '{"sub":"ad3210ad-0000-4000-8000-0000000000a5","role":"authenticated"}';
select reschedule_plan_after_break(o.plan_id, current_date, current_date - 10, array[w.id]) from b2b_out o
  join plan_weeks w on w.plan_id = o.plan_id and w.week_index = 1 where o.label = 'after_break';
set local "request.jwt.claims" = '{"sub":"ad3210ad-0000-4000-8000-0000000000a3","role":"authenticated"}';
select change_plan_race_date(o.plan_id, current_date + 27, current_date, '{}', 3, 1, w.id) from b2b_out o
  join plan_weeks w on w.plan_id = o.plan_id and w.week_index = 2 where o.label = 'raced';
reset role;
select pg_temp.commit_checks();

select is(pg_temp.marked('duplicated'), '6,13,20,27', 'duplicate_plan_week carries the key onto the copy');
select is(pg_temp.marked('repeated'), '6,13,20,27', 'repeat_plan_week carries the key onto the copy');
select is(pg_temp.marked('after_break'), '6,13,20,27', 'reschedule_plan_after_break carries the key onto the copy');
select is(pg_temp.marked('raced'), '6,13,20,27', 'change_plan_race_date carries the key onto its filler week');

select is(
  private.official_plan_design_from_payload('[{"week_index":0,"phase":"build","workouts":[{"day":6,"kind":"long","advice":"back_to_back"}]}]'::jsonb)
    #>> '{0,workouts,0,advice}',
  'back_to_back', 'the official design comparison reads the key from a payload');
select is(
  (select private.official_plan_design_stored(plan_id) #>> '{0,workouts,2,advice}' from b2b_out where label = 'library'),
  'back_to_back', 'and from a stored plan, so a load that gains it rewrites the plan');

select lives_ok(
  $$ select private.check_connector_plan(
    '{"name":"C","goal_event":"custom","start_date":"2033-03-06","end_date":"2033-03-19"}'::jsonb,
    '[{"week_index":0,"workouts":[{"scheduled_date":"2033-03-12","kind":"long","advice":"back_to_back"}]}]'::jsonb) $$,
  'a plan a connected app drafts may carry the key');
select throws_ok(
  $$ select private.check_connector_plan(
    '{"name":"C","goal_event":"custom","start_date":"2033-03-06","end_date":"2033-03-19"}'::jsonb,
    '[{"week_index":0,"workouts":[{"scheduled_date":"2033-03-12","kind":"long","advice":"Run hard"}]}]'::jsonb) $$,
  'MCPV1', 'A workout''s advice can only be back_to_back.', 'and nothing else in its place');

-- ── It goes when it stops being true ──
select pg_temp.make_plan('edited', 6, '2036-01-06', 'active');
select pg_temp.commit_checks();

update plan_workouts set scheduled_date = scheduled_date + 7
 where week_id in (select w.id from plan_weeks w join b2b_out o on o.plan_id = w.plan_id where o.label = 'edited');
update training_plans set start_date = start_date + 7, end_date = end_date + 7
 where id = (select plan_id from b2b_out where label = 'edited');
select pg_temp.commit_checks();
select is(pg_temp.marked('edited'), '6,13,20', 'moving the whole plan keeps the key');

-- The coach moves the second day: the first day's line goes, without the coach
-- becoming that workout's editor or the runner hearing about it twice.
set local "request.jwt.claims" = '{"sub":"ad3210ad-0000-4000-8000-0000000000a1","role":"authenticated"}';
update plan_workouts set updated_by = null where id = pg_temp.workout('edited', 6);
create temp table b2b_editor as select updated_by from plan_workouts where id = pg_temp.workout('edited', 6);
delete from notifications where user_id = 'ad3210ad-0000-4000-8000-0000000000a6';
set local "request.jwt.claims" = '{"sub":"ad3210ad-0000-4000-8000-0000000000a6","role":"authenticated"}';
update plan_workouts set notes = 'Mine' where id = pg_temp.workout('edited', 6);
set local "request.jwt.claims" = '{"sub":"ad3210ad-0000-4000-8000-0000000000a1","role":"authenticated"}';
update plan_workouts set scheduled_date = scheduled_date + 1 where id = pg_temp.workout('edited', 7);
select is(pg_temp.marked('edited'), '6,13,20', 'nothing is cleared before the transaction ends');
select pg_temp.commit_checks();
select is(pg_temp.marked('edited'), '13,20', 'moving the second day clears the first day''s key');
select is((select updated_by from plan_workouts where id = pg_temp.workout('edited', 6)),
  'ad3210ad-0000-4000-8000-0000000000a6'::uuid, 'the clear does not name the coach as that workout''s editor');
select is((select count(*)::int from notifications where user_id = 'ad3210ad-0000-4000-8000-0000000000a6' and kind = 'plan_update'),
  1, 'and the runner is told of one change, not two');

-- A connected app's save goes through the same table, and its undo does not
-- bring the key back.
create temp table b2b_image as
  select private.plan_workout_image(wo) as image from plan_workouts wo where wo.id = pg_temp.workout('edited', 14);
select private.write_plan_change(jsonb_build_array(jsonb_build_object(
  'id', image ->> 'id', 'before', image, 'after', image || '{"kind":"easy"}'))) from b2b_image;
select pg_temp.commit_checks();
select is(pg_temp.marked('edited'), '20', 'a connected app making the second day easy clears the key');
select private.put_plan_workout(image) from b2b_image;
select pg_temp.commit_checks();
select is(pg_temp.marked('edited'), '20', 'putting that day back does not bring the key back');

delete from plan_weeks where week_index = 3 and plan_id = (select plan_id from b2b_out where label = 'edited');
select pg_temp.commit_checks();
select is(pg_temp.marked('edited'), 'none', 'deleting the week that holds the second day clears the key');

delete from plan_workouts where id = pg_temp.workout('source', 7);
update plan_workouts set kind = 'easy' where id = pg_temp.workout('source', 13);
select pg_temp.commit_checks();
select is(pg_temp.marked('source'), '20', 'so does deleting the second day, or making the first day another workout');

update plan_workouts set advice = 'back_to_back' where id = pg_temp.workout('source', 3);
select pg_temp.commit_checks();
select is(pg_temp.marked('source'), '20', 'a key written on a day that is not the first of two does not stay');

select * from finish();
rollback;
