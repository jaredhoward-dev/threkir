-- An imported run counts on every surface the database computes (issue #1638,
-- decisions § 3195; the table is docs/features/integrations.md § Where an
-- imported run counts). One run per import path, written as its importer
-- writes it, then each cache or function is read: bests, badges, streaks,
-- shoes, routes, plans, challenges, the segment queue and the boards. A second
-- pass of the same import leaves every figure where it was.

begin;
select plan(21);

set local timezone = 'UTC';

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values ('1f000000-0000-0000-0000-0000000000a1', 'authenticated', 'authenticated',
        'counts@imports.local', '', now(), now());
insert into user_profiles (id, display_name)
values ('1f000000-0000-0000-0000-0000000000a1', 'Counted');
select tests.confirm_consent();

insert into gear (id, owner_id, kind, name, is_default)
values ('1f000000-0000-0000-0000-0000000000b1', '1f000000-0000-0000-0000-0000000000a1',
        'shoe', 'Old pair', true);

insert into routes (id, user_id, name, waypoints, distance_m, is_public)
values ('1f000000-0000-0000-0000-0000000000c1', '1f000000-0000-0000-0000-0000000000a1',
        'Loop', '[]'::jsonb, 5000, true);

insert into training_plans (id, user_id, name, goal_event, goal_distance_m, start_date, end_date,
                            days_per_week, status, is_template)
values ('1f000000-0000-0000-0000-0000000000d1', '1f000000-0000-0000-0000-0000000000a1',
        'Plan', 'distance_10k', 10000, '2026-03-01', '2026-03-31', 4, 'active', false);
insert into plan_weeks (id, plan_id, week_index)
values ('1f000000-0000-0000-0000-0000000000d2', '1f000000-0000-0000-0000-0000000000d1', 0);
insert into plan_workouts (id, week_id, scheduled_date, kind, target_distance_m)
values ('1f000000-0000-0000-0000-0000000000d3', '1f000000-0000-0000-0000-0000000000d2',
        '2026-03-03', 'easy', 5000);

insert into challenges (id, creator_id, title, metric, scope, goal_value, starts_at, ends_at, is_public)
values ('1f000000-0000-0000-0000-0000000000e1', '1f000000-0000-0000-0000-0000000000a1', 'March',
        'distance', 'individual', 30000, '2026-03-01 00:00+00', '2026-04-01 00:00+00', true);
insert into challenge_participants (challenge_id, user_id)
values ('1f000000-0000-0000-0000-0000000000e1', '1f000000-0000-0000-0000-0000000000a1')
on conflict do nothing;

-- Six 5 km runs on six consecutive days, one per import path, in one
-- statement as a chunked import sends them. The file import is the fastest.
create function pg_temp.import_all() returns void
language sql as $$
  insert into runs (id, user_id, started_at, duration_s, distance_m, source, external_id, track_url, metadata) values
    ('1f000000-0000-0000-0000-00000000f001', '1f000000-0000-0000-0000-0000000000a1',
     '2026-03-01 08:00+00', 1500, 5000, 'strava', 'strava:9001', null,
     '{"imported_from":"strava","strava_id":"9001","strava_track":"owed","import_provenance":"recorded"}'),
    ('1f000000-0000-0000-0000-00000000f002', '1f000000-0000-0000-0000-0000000000a1',
     '2026-03-02 08:00+00', 1450, 5000, 'strava', 'strava:9002', null,
     '{"imported_from":"strava","strava_id":"9002"}'),
    ('1f000000-0000-0000-0000-00000000f003', '1f000000-0000-0000-0000-0000000000a1',
     '2026-03-03 08:00+00', 1400, 5000, 'garmin', 'garmin:1-2',
     '1f000000-0000-0000-0000-0000000000a1/1f000000-0000-0000-0000-00000000f003.json.gz',
     '{"imported_from":"garmin","garmin_id":"1-2"}'),
    ('1f000000-0000-0000-0000-00000000f004', '1f000000-0000-0000-0000-0000000000a1',
     '2026-03-04 08:00+00', 1350, 5000, 'healthconnect', 'healthconnect:hc-1', null,
     '{"imported_from":"health_connect","import_provenance":"recorded"}'),
    ('1f000000-0000-0000-0000-00000000f005', '1f000000-0000-0000-0000-0000000000a1',
     '2026-03-05 08:00+00', 1320, 5000, 'healthkit', 'healthkit:hk-1', null,
     '{"import_provenance":"manual"}'),
    ('1f000000-0000-0000-0000-00000000f006', '1f000000-0000-0000-0000-0000000000a1',
     '2026-03-06 08:00+00', 1300, 5000, 'app', 'csv:row-1', null,
     '{"imported_from":"csv"}')
  on conflict (user_id, external_id) do nothing;
$$;

create function pg_temp.streak() returns integer
language plpgsql as $$
declare
  v integer;
begin
  perform set_config('request.jwt.claims',
    '{"sub":"1f000000-0000-0000-0000-0000000000a1","role":"authenticated"}', true);
  select best_streak into v from run_streaks_for_user('UTC');
  perform set_config('request.jwt.claims', '', true);
  return v;
end;
$$;

select pg_temp.import_all();

-- Bests.
select is((select count(*)::int from private.personal_record_candidates('1f000000-0000-0000-0000-0000000000a1')
            where distance = '5k'), 6,
  'every import path is a candidate for the 5 km best');
select is((select best_time_s from personal_records
            where user_id = '1f000000-0000-0000-0000-0000000000a1' and distance = '5k'), 1300,
  'and the fastest of them, a run from a file, holds it');

-- Badges.
select is((select count(*)::int from achievements
            where user_id = '1f000000-0000-0000-0000-0000000000a1'
              and badge_key = 'distance_single' and tier = 'bronze'), 1,
  'an import earns the single-run distance badge with no call from a client');

-- Streaks.
select is(pg_temp.streak(), 6, 'six imported days are a six-day best streak');

-- Shoes: no default shoe on purpose (decisions § 3018); a shoe the runner or
-- the source names carries the distance.
select is((select count(*)::int from run_gear rg join runs r on r.id = rg.run_id
            where r.user_id = '1f000000-0000-0000-0000-0000000000a1'), 0,
  'no import takes today''s default shoe');
insert into run_gear (run_id, gear_id) values
  ('1f000000-0000-0000-0000-00000000f001', '1f000000-0000-0000-0000-0000000000b1'),
  ('1f000000-0000-0000-0000-00000000f004', '1f000000-0000-0000-0000-0000000000b1');
select is((select total_distance_m from gear_with_distance
            where id = '1f000000-0000-0000-0000-0000000000b1'), 10000::bigint,
  'a shoe put on two imports carries both distances');

-- Routes.
update runs set route_id = '1f000000-0000-0000-0000-0000000000c1', is_public = true
 where id = '1f000000-0000-0000-0000-00000000f003';
select is((select run_count from routes where id = '1f000000-0000-0000-0000-0000000000c1'), 1,
  'an import linked to a route is counted on it');

-- Plans.
select is((select completed_run_id from plan_workouts where id = '1f000000-0000-0000-0000-0000000000d3'),
  '1f000000-0000-0000-0000-00000000f003'::uuid,
  'an import on a planned day completes that workout');

-- Challenges.
select is((select final_value from challenge_badges
            where challenge_id = '1f000000-0000-0000-0000-0000000000e1'
              and user_id = '1f000000-0000-0000-0000-0000000000a1'),
  30000::numeric, 'all six count towards a joined challenge and earn its badge');

-- Segments: a track is what is matched, whoever recorded it.
select is((select count(*)::int from jobs
            where kind in ('map_match', 'segment_match')
              and payload ->> 'run_id' = '1f000000-0000-0000-0000-00000000f003'), 2,
  'an import with a track is queued for road and segment matching');
select is((select count(*)::int from jobs
            where kind in ('map_match', 'segment_match')
              and payload ->> 'run_id' = '1f000000-0000-0000-0000-00000000f002'), 0,
  'one without a track has nothing to match');
select is(private.run_counts_on_boards('1f000000-0000-0000-0000-00000000f001'), true,
  'an import its source calls recorded can hold a board place');
select is(private.run_counts_on_boards('1f000000-0000-0000-0000-00000000f002'), true,
  'as can one whose source said nothing');
select is(private.run_counts_on_boards('1f000000-0000-0000-0000-00000000f005'), false,
  'one typed in by hand cannot (decisions § 2623)');

-- The same import again.
select pg_temp.import_all();

select is((select count(*)::int from runs where user_id = '1f000000-0000-0000-0000-0000000000a1'), 6,
  'a second pass of the same import adds no run');
select is((select count(*)::int from private.personal_record_candidates('1f000000-0000-0000-0000-0000000000a1')
            where distance = '5k'), 6,
  'no second candidate for a best');
select is((select coalesce(sum(distance_m), 0)::int from runs
            where user_id = '1f000000-0000-0000-0000-0000000000a1'), 30000,
  'no distance counted twice');
select is(pg_temp.streak(), 6, 'the streak is unchanged');
select is((select total_distance_m from gear_with_distance
            where id = '1f000000-0000-0000-0000-0000000000b1'), 10000::bigint,
  'the shoe carries the same distance');
select is((select run_count from routes where id = '1f000000-0000-0000-0000-0000000000c1'), 1,
  'the route counts the run once');
select is((select count(*)::int from jobs
            where kind in ('map_match', 'segment_match')
              and payload ->> 'run_id' = '1f000000-0000-0000-0000-00000000f003'), 2,
  'and nothing is queued again');

select * from finish();
rollback;
