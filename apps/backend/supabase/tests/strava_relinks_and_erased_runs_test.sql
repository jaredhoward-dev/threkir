-- Pins 20280726100000 to 20280726100400 (decisions § 3532): what Strava says
-- about an imported run, where § 3412 and § 3425 stopped short.
--
--   1. A run that became a ride on Strava becomes one here, and everything that
--      follows a type changed in the app follows this one. The runner's own type
--      stays, and the repair for misfiled activities leaves the run alone.
--   2. An account that linked another Strava athlete still hears of deletions by
--      the first, and nobody else does.
--   3. A run erased here before the deletion on Strava is marked gone there, so
--      a phone's copy cannot come back, with the switch off as well.
begin;
select plan(49);

create function pg_temp.u(p text) returns uuid language sql immutable as
$$ select ('6e000000-0000-4000-8000-' || lpad(p, 12, '0'))::uuid $$;
create function pg_temp.become(p_user uuid) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', case when p_user is null then '' else json_build_object('sub', p_user, 'role', 'authenticated')::text end, true);
end $$;
create function pg_temp.edit(p_id bigint, p_type text, p_sport text) returns text language sql as
$$ select take_strava_edit(pg_temp.u('a1'), p_id, 'Morning Run', p_type, p_sport, '2026-06-01T07:00:00Z', 5000, 1500) $$;
create function pg_temp.imported(p_run bigint, p_activity bigint, p_user text) returns void language sql as $$
  insert into runs (id, user_id, started_at, duration_s, distance_m, source, external_id, activity_type, track_url, metadata)
  values (pg_temp.u(p_run::text), pg_temp.u(p_user), '2026-06-01T07:00:00Z', 1500, 5000, 'strava', 'strava:' || p_activity, 'run',
          pg_temp.u(p_user) || '/' || pg_temp.u(p_run::text) || '.json.gz',
          '{"title": "Morning Run", "imported_from": "strava", "strava_activity_type": "Run", "imported_at": "2026-06-01T08:00:00Z", "import_provenance": "recorded"}') $$;
create function pg_temp.gone(p_run bigint) returns boolean language sql as
$$ select gone_on_strava from run_deletions where run_id = pg_temp.u(p_run::text) $$;

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
select pg_temp.u(k), 'authenticated', 'authenticated', k || '@stravarelinks.local', '', now(), now() from unnest(array['a1', 'b2', 'c3']) k;
select tests.confirm_consent();
insert into private.feature_flags (name, enabled) values ('strava_deletes', true), ('recently_deleted', true), ('recently_deleted_runs', true)
  on conflict (name) do update set enabled = true;

insert into training_plans (id, user_id, name, goal_event, goal_distance_m, start_date, end_date, days_per_week, status, is_template)
  values (pg_temp.u('41'), pg_temp.u('a1'), 'Plan', 'distance_10k', 10000, '2026-05-25', '2026-07-30', 4, 'active', false);
insert into plan_weeks (id, plan_id, week_index) values (pg_temp.u('42'), pg_temp.u('41'), 0);
insert into plan_workouts (id, week_id, scheduled_date, kind, target_distance_m)
  values (pg_temp.u('43'), pg_temp.u('42'), '2026-06-01', 'easy', 5000);

-- ── 1. A type changed on Strava ──
select pg_temp.imported(1, 1, 'a1');
select is((select run_id from personal_records where user_id = pg_temp.u('a1') and distance = '5k'), pg_temp.u('1'), 'the imported run holds the 5K best');
select is((select completed_run_id from plan_workouts where id = pg_temp.u('43')), pg_temp.u('1'), 'and ticked the planned workout');
update jobs set status = 'done' where kind = 'segment_match' and payload ->> 'run_id' = pg_temp.u('1')::text;

select is(pg_temp.edit(1, 'cycle', 'Ride'), 'done', 'it becomes a ride on Strava');
select results_eq($$ select activity_type, metadata ->> 'strava_activity_type' from runs where id = pg_temp.u('1') $$,
  $$ values ('cycle', 'Ride') $$, 'and is one here');
select is_empty($$ select 1 from personal_records where user_id = pg_temp.u('a1') and distance = '5k' $$, 'a ride holds no running best');
select is((select completed_run_id from plan_workouts where id = pg_temp.u('43')), null, 'and ticks no planned run');
select is((select count(*)::integer from jobs where kind = 'segment_match' and status = 'queued' and payload ->> 'run_id' = pg_temp.u('1')::text),
  1, 'its segments are timed again as a ride');
select is(pg_temp.edit(1, 'run', 'Run'), 'done', 'made a run again on Strava');
select is((select activity_type from runs where id = pg_temp.u('1')), 'run', 'it is one here again');
select is((select run_id from personal_records where user_id = pg_temp.u('a1') and distance = '5k'), pg_temp.u('1'), 'with its best back');
select is((select completed_run_id from plan_workouts where id = pg_temp.u('43')), pg_temp.u('1'), 'and its planned workout');

select pg_temp.edit(1, 'cycle', 'Ride');
select pg_temp.become(pg_temp.u('a1'));
update runs set activity_type = 'walk' where id = pg_temp.u('1');
select pg_temp.become(null);
select is(pg_temp.edit(1, 'run', 'Run'), 'done', 'a type the runner has chosen since is not an error');
select is((select activity_type from runs where id = pg_temp.u('1')), 'walk', 'and stays');
select is(pg_temp.edit(1, null, 'Swim'), 'done', 'nor is a swim, which has no type here');
select is((select activity_type from runs where id = pg_temp.u('1')), 'walk', 'and changes none');

insert into runs (id, user_id, started_at, duration_s, distance_m, source, external_id, activity_type, metadata) values
  (pg_temp.u('2'), pg_temp.u('a1'), '2019-07-01T07:00:00Z', 3600, 30000, 'strava', 'strava:2', 'run',
   '{"imported_from": "strava", "strava_activity_type": "Ride"}');
select private.hold_misfiled_strava_activities(true);
select isnt_empty($$ select 1 from runs where id = pg_temp.u('1') and metadata ->> 'strava_activity_type' = 'Ride' $$,
  'the repair leaves a run whose type the runner chose over Strava''s ride');
select is_empty($$ select 1 from runs where id = pg_temp.u('2') $$, 'and still takes a ride the old archive import saved as a run');

-- ── 2. Another athlete linked ──
insert into integrations (user_id, provider, external_id, scope) values
  (pg_temp.u('a1'), 'strava', '9001', 'read,activity:read_all'),
  (pg_temp.u('c3'), 'strava', '9003', 'read,activity:read');
select is_empty($$ select 1 from private.former_strava_links $$, 'a first link replaces nobody');
update integrations set scope = 'read,activity:read' where user_id = pg_temp.u('c3');
select is_empty($$ select 1 from private.former_strava_links $$, 'nor does the same athlete linked again');
update integrations set external_id = '9002', scope = 'read,activity:read' where user_id = pg_temp.u('a1');
select results_eq($$ select user_id, live, read_all from strava_links_of_athlete(9001) $$,
  $$ values (pg_temp.u('a1'), false, true) $$, 'the first athlete is remembered, with what that link could read');
select results_eq($$ select user_id, live, read_all from strava_links_of_athlete(9002) $$,
  $$ values (pg_temp.u('a1'), true, false) $$, 'the second is the live link');
select is_empty($$ select 1 from strava_links_of_athlete(9004) $$, 'an athlete nobody linked has no accounts');

select report_strava_deletion(9001, 1, 1800000000);
select results_eq($$ select user_id from private.reported_strava_deletions where activity_id = 1 $$,
  $$ values (pg_temp.u('a1')) $$, 'a deletion by the first athlete is recorded for that account alone');
select pg_temp.imported(3, 3, 'c3');
select is(remove_run_deleted_on_strava(pg_temp.u('a1'), 3, now(), true), 'not_followed', 'an event cannot name another account''s run');
select isnt_empty($$ select 1 from runs where id = pg_temp.u('3') $$, 'which stays');
select is(remove_run_deleted_on_strava(pg_temp.u('a1'), 1, now(), false), 'ask_strava', 'the run the first link imported is asked about');
select is(remove_run_deleted_on_strava(pg_temp.u('a1'), 1, now(), true), 'removed', 'and removed');

update integrations set external_id = '9001', scope = 'read,activity:read' where user_id = pg_temp.u('a1');
select results_eq($$ select live, read_all from strava_links_of_athlete(9001) $$, $$ values (true, false) $$, 'linked again, the first is live and listed once');
select results_eq($$ select user_id, live, read_all from strava_links_of_athlete(9002) $$,
  $$ values (pg_temp.u('a1'), false, false) $$, 'and the second is the former one');
update integrations set external_id = 'not-a-number' where user_id = pg_temp.u('c3');
select is((select external_id from integrations where user_id = pg_temp.u('c3')), 'not-a-number', 'an id that is no number does not stop the connect');
select results_eq($$ select athlete_id, read_all from export_former_strava_links(pg_temp.u('a1')) $$,
  $$ values (9002::bigint, false) $$, 'the export has them');
insert into private.former_strava_links (user_id, athlete_id, read_all, ended_at) values
  (pg_temp.u('b2'), 9005, true, now() - interval '2 days'), (pg_temp.u('c3'), 9006, true, now() - interval '2 days');
select private.forget_gone_strava_activities();
select results_eq($$ select athlete_id from private.former_strava_links where athlete_id in (9005, 9006) $$,
  $$ values (9006::bigint) $$, 'a former link goes once the account holds nothing it could reach');

-- ── 3. Erased here first ──
select pg_temp.imported(n, n, 'a1') from generate_series(11, 14) n;
select pg_temp.become(pg_temp.u('a1'));
insert into runs (id, user_id, started_at, duration_s, distance_m, source, external_id) values
  (pg_temp.u('15'), pg_temp.u('a1'), '2026-06-05T07:00:00Z', 1500, 5000, 'strava', 'strava:15');
select pg_temp.become(null);
delete from runs where id in (select pg_temp.u(n::text) from generate_series(11, 15) n);
select private.forget_gone_strava_activities();
select is_empty($$ select 1 from private.followed_strava_activities where user_id = pg_temp.u('a1') and activity_id between 11 and 15 $$,
  'nothing follows a run that is gone');
select is(remove_run_deleted_on_strava(pg_temp.u('a1'), 15, now(), true), 'not_followed', 'one from the runner''s own archive is not asked about');
select is(remove_run_deleted_on_strava(pg_temp.u('b2'), 11, now(), true), 'not_followed', 'nor one another account erased');
select is(remove_run_deleted_on_strava(pg_temp.u('a1'), 11, now(), false), 'ask_strava', 'one the link imported is');
select is(pg_temp.gone(11), false, 'and the asking marks nothing');
select is(remove_run_deleted_on_strava(pg_temp.u('a1'), 11, now(), true), 'not_here', 'confirmed, there is no run to remove');
select is(pg_temp.gone(11), true, 'and the record says it is gone on Strava');
select is(pg_temp.gone(12), false, 'another erased run is not touched');
select is(remove_run_deleted_on_strava(pg_temp.u('a1'), 11, now(), true), 'not_followed', 'the same event again changes nothing');
select pg_temp.become(pg_temp.u('a1'));
insert into runs (id, user_id, started_at, duration_s, distance_m, source, external_id) values
  (pg_temp.u('11'), pg_temp.u('a1'), '2026-06-01T07:00:00Z', 1500, 5000, 'strava', 'strava:11'),
  (pg_temp.u('12'), pg_temp.u('a1'), '2026-06-01T07:00:00Z', 1500, 5000, 'strava', 'strava:12');
select pg_temp.become(null);
select results_eq($$ select id from runs where id in (pg_temp.u('11'), pg_temp.u('12')) $$, $$ values (pg_temp.u('12')) $$,
  'a phone''s copy of it cannot come back, and the other can');
select is(remove_run_deleted_on_strava(pg_temp.u('a1'), 12, now(), true), 'not_followed', 'a run kept from the phone is the runner''s own now');

update private.feature_flags set enabled = false where name = 'strava_deletes';
select is(remove_run_deleted_on_strava(pg_temp.u('a1'), 13, now(), true), 'waiting', 'with the switch off it is remembered');
select private.sweep_strava_deletions();
select is(pg_temp.gone(13), false, 'and not marked');
update private.feature_flags set enabled = true where name = 'strava_deletes';
select private.sweep_strava_deletions();
select is(pg_temp.gone(13), true, 'until it is on');
select is(pg_temp.gone(14), false, 'while one still on Strava is not');

select pg_temp.become(pg_temp.u('a1'));
set local role authenticated;
select throws_ok($$ select * from strava_links_of_athlete(9001) $$, '42501', null, 'a runner cannot look an athlete up');
select throws_ok($$ select * from export_former_strava_links(pg_temp.u('a1')) $$, '42501', null, 'nor read the former links');
reset role;

select * from finish();
rollback;
