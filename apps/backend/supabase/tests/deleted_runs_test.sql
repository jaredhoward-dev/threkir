-- Pins 20280501100000 (issue #1684 P3.6, decisions § 3224): a run in Recently
-- deleted.
--
--   1. Either switch off refuses it and changes nothing.
--   2. Every foreign key, every column that names a run, and every trigger on
--      runs is accounted for, read from the catalogue.
--   3. A delete takes the run and its rows off every table; a restore puts
--      them back identical, with records, plan ticks, challenge progress,
--      route counts and shoes as they were, and tells nobody.
--   4. A plan tick given by hand comes back; one the runner changed since stays.
--   5. Rows whose other end has gone are dropped or unlinked, as live ones are.
--   6. A run being recorded, or with donations, is refused.
--   7. It is not saved again beside itself, by id or by external id.
--   8. Its files are closed to the owner, open again after a restore, and
--      listed for the worker once it is gone for good.
--   9. Consent withdrawal empties its heart rate.
--  10. Another account's deletion takes its rows out of the trash.
begin;
select plan(95);

create function pg_temp.u(p text) returns uuid language sql immutable as
$$ select ('5e000000-0000-4000-8000-' || lpad(p, 12, '0'))::uuid $$;

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
select pg_temp.u(k), 'authenticated', 'authenticated', k || '@runtrash.local', '', now(), now()
  from unnest(array['a1', 'b2', 'c3', 'd4']) k;
select tests.confirm_consent();
update user_profiles set health_data_consent_at = now() where id::text like '5e000000-%';
insert into user_follows (follower_id, followee_id) values (pg_temp.u('b2'), pg_temp.u('a1'));
insert into user_settings (user_id, prefs) values (pg_temp.u('a1'), '{"time_zone": "America/New_York"}')
  on conflict (user_id) do update set prefs = excluded.prefs;
insert into instructor_payout_accounts (user_id, stripe_connect_account_id, charges_enabled)
values (pg_temp.u('a1'), 'acct_test_run_trash', true);

insert into routes (id, user_id, name, waypoints, distance_m) values
  (pg_temp.u('e1'), pg_temp.u('a1'), 'River loop', '[{"lat":37.0,"lng":-77.0},{"lat":37.004,"lng":-77.0}]', 5000);
insert into segments (id, route_id, name, start_distance_m, end_distance_m) values
  (pg_temp.u('e2'), pg_temp.u('e1'), 'Hill', 100, 500);
insert into global_segments (id, name, waypoints, distance_m, is_active) values
  (pg_temp.u('e3'), 'Trash course', '[{"lat":37.0,"lng":-77.0},{"lat":37.004,"lng":-77.0}]', 450, true),
  (pg_temp.u('e4'), 'Trash course two', '[{"lat":37.0,"lng":-77.0},{"lat":37.004,"lng":-77.0}]', 450, true);
insert into parks (id, slug, name, agency, region_code, country_code, timezone, is_active) values
  (pg_temp.u('e5'), 'run-trash-park', 'Run Trash Park', 'state', 'US-VA', 'US', 'America/New_York', true);
insert into park_courses (id, park_id, global_segment_id, slug, course_shape, geometry_source, checkpoints) values
  (pg_temp.u('e6'), pg_temp.u('e5'), pg_temp.u('e3'), 'run-trash-course', 'loop', 'osm',
   '[{"lat":37.001,"lng":-77.0},{"lat":37.002,"lng":-77.0},{"lat":37.003,"lng":-77.0},{"lat":37.0035,"lng":-77.0}]');
insert into gear (id, owner_id, kind, name, is_default) values
  (pg_temp.u('91'), pg_temp.u('a1'), 'shoe', 'Default shoe', true),
  (pg_temp.u('92'), pg_temp.u('a1'), 'shoe', 'Race shoe', false);
insert into challenges (id, creator_id, title, metric, goal_value, starts_at, ends_at, scope) values
  (pg_temp.u('93'), pg_temp.u('a1'), 'Trash challenge', 'distance', 9000, now() - interval '10 days', now() + interval '10 days', 'individual');
insert into challenge_participants (challenge_id, user_id) values (pg_temp.u('93'), pg_temp.u('a1'));

insert into training_plans (id, user_id, name, goal_event, goal_distance_m, start_date, end_date, days_per_week, status) values
  (pg_temp.u('f0'), pg_temp.u('a1'), 'Plan', 'distance_10k', 10000, current_date - 20, current_date + 20, 7, 'active');
insert into plan_weeks (id, plan_id, week_index) values (pg_temp.u('f1'), pg_temp.u('f0'), 0);
insert into plan_workouts (id, week_id, scheduled_date, kind, target_distance_m) values
  (pg_temp.u('f2'), pg_temp.u('f1'), (now() at time zone 'America/New_York')::date, 'easy', 5000),
  (pg_temp.u('f3'), pg_temp.u('f1'), current_date - 5, 'easy', 8000);

insert into clubs (id, owner_id, name, slug, is_public) values (pg_temp.u('41'), pg_temp.u('a1'), 'Trash Club', 'run-trash-club', true);
insert into events (id, club_id, title, starts_at, author_id) values (pg_temp.u('42'), pg_temp.u('41'), 'Trash 5k', now() - interval '1 hour', pg_temp.u('a1'));

insert into storage.objects (bucket_id, name, version) select 'runs', pg_temp.u('a1') || '/' || pg_temp.u('1') || s, 'v1'
  from unnest(array['.json.gz', '.hr.json.gz', '.matched.json.gz', '.smoothed.json.gz']) s;
insert into storage.objects (bucket_id, name, version) values
  ('runs', pg_temp.u('a1') || '/' || pg_temp.u('2') || '.json.gz', 'v1'),
  ('run-photos', pg_temp.u('a1') || '/p1.jpg', 'v1'), ('run-photos', pg_temp.u('a1') || '/p1_512.jpg', 'v1');

-- The run under test, recorded an hour ago, and an older slower one of the
-- same length.
insert into runs (id, user_id, started_at, duration_s, distance_m, source, external_id, route_id, track_url, hr_series_url,
                  is_public, activity_type, elevation_gain_m, fastest_5k_s, metadata) values
  (pg_temp.u('2'), pg_temp.u('a1'), now() - interval '9 days', 1900, 5000, 'app', null, pg_temp.u('e1'), pg_temp.u('a1') || '/' || pg_temp.u('2') || '.json.gz', null,
   false, 'run', 10, null, '{}'),
  (pg_temp.u('1'), pg_temp.u('a1'), now() - interval '1 hour', 1500.0, 5000.25, 'app', 'strava:77', pg_temp.u('e1'),
   pg_temp.u('a1') || '/' || pg_temp.u('1') || '.json.gz', pg_temp.u('a1') || '/' || pg_temp.u('1') || '.hr.json.gz',
   true, 'run', 33.5, 1490, '{"title": "Morning run", "notes": "Heart rate stayed low", "avg_bpm": 141, "max_bpm": 170, "steps": 6100}');
delete from run_gear where run_id = pg_temp.u('1');
insert into run_gear (run_id, gear_id) values (pg_temp.u('1'), pg_temp.u('92'));
insert into run_photos (id, run_id, owner_id, storage_path, thumb_512_path, caption) values
  (pg_temp.u('11'), pg_temp.u('1'), pg_temp.u('a1'), pg_temp.u('a1') || '/p1.jpg', pg_temp.u('a1') || '/p1_512.jpg', 'Sunrise');
update run_matched_tracks set status = 'matched', attempts = 1, matched_at = now() - interval '30 minutes',
       matched_track_url = pg_temp.u('a1') || '/' || pg_temp.u('1') || '.matched.json.gz' where run_id = pg_temp.u('1');
insert into run_track_extents (run_id, track_version, min_lat, max_lat, min_lng, max_lng) values (pg_temp.u('1'), 'v1', 37.000000000000014, 37.1, -77.1, -77);
update private.run_track_scored_hash set rewritten_after_scoring_at = now() - interval '5 minutes' where run_id = pg_temp.u('1');
insert into run_route_coverage (run_id, route_id, covered_m, route_m, reversed, is_attempt, measure_version, track_version) values
  (pg_temp.u('1'), pg_temp.u('e1'), 4900.123456789, 5000, false, true, 1, 'v1');
insert into run_motion (run_id, user_id, track_url, track_version, moving_time_s, splits_km, splits_mi) values
  (pg_temp.u('1'), pg_temp.u('a1'), pg_temp.u('a1') || '/' || pg_temp.u('1') || '.json.gz', 'v1', 1480, '[{"n": 1}]', '[]');
insert into private.run_signal_quality (run_id, track_version, detector_version, findings) values (pg_temp.u('1'), 'v1', 1, '{"x": 1}');
insert into private.run_attestations (run_id, platform, track_version, passed, verifier_version, reasons) values
  (pg_temp.u('1'), 'play_integrity', 'v1', true, 1, '{one,two}');
insert into segment_efforts (segment_id, run_id, user_id, time_seconds, started_at) values
  (pg_temp.u('e2'), pg_temp.u('1'), pg_temp.u('a1'), 95.5, now() - interval '55 minutes');
insert into global_segment_efforts (id, global_segment_id, run_id, user_id, time_seconds, started_at, state, state_reason, created_at) values
  (pg_temp.u('12'), pg_temp.u('e3'), pg_temp.u('1'), pg_temp.u('a1'), 120.25, now() - interval '50 minutes', 'excluded', 'Cut the corner', now() - interval '40 minutes'),
  (pg_temp.u('13'), pg_temp.u('e4'), pg_temp.u('1'), pg_temp.u('a1'), 121.25, now() - interval '50 minutes', 'ok', null, now() - interval '40 minutes');
-- As a steward leaves it after looking: back on the board.
update global_segment_efforts set state = 'ok', state_reason = null where id = pg_temp.u('13');
insert into park_course_attempts (run_id, user_id, park_course_id, outcome, checkpoint_count, course_m, progress_m, matcher_version) values
  (pg_temp.u('1'), pg_temp.u('a1'), pg_temp.u('e6'), 'stopped_short', 4, 450, 200, 1);
insert into park_course_claims (run_id, park_course_id, user_id, claimed_at) values
  (pg_temp.u('1'), pg_temp.u('e6'), pg_temp.u('a1'), now() - interval '30 minutes');
insert into run_kudos (run_id, user_id) values (pg_temp.u('1'), pg_temp.u('b2')), (pg_temp.u('1'), pg_temp.u('c3'));
insert into run_reactions (run_id, user_id, reaction) values (pg_temp.u('1'), pg_temp.u('b2'), 'fire');
insert into run_comments (id, run_id, author_id, parent_comment_id, body) values
  (pg_temp.u('21'), pg_temp.u('1'), pg_temp.u('c3'), null, 'Great run');
insert into run_comments (id, run_id, author_id, parent_comment_id, body) values
  (pg_temp.u('22'), pg_temp.u('1'), pg_temp.u('a1'), pg_temp.u('21'), 'Thanks'),
  (pg_temp.u('23'), pg_temp.u('1'), pg_temp.u('b2'), null, 'Nice');
insert into run_comment_likes (comment_id, user_id) values (pg_temp.u('23'), pg_temp.u('a1')), (pg_temp.u('23'), pg_temp.u('c3'));
insert into run_shares (run_id, owner_id, recipient_id) values (pg_temp.u('1'), pg_temp.u('a1'), pg_temp.u('c3'));
insert into fundraisers (id, owner_user_id, run_id, charity_name, title, goal_cents) values
  (pg_temp.u('31'), pg_temp.u('a1'), pg_temp.u('1'), 'Red Cross', 'Run for relief', 50000);
insert into private.plan_workout_link_refusals (workout_id, run_id) values (pg_temp.u('f2'), pg_temp.u('1'));
update plan_workouts set completed_run_id = null, completed_at = null, manually_completed = false where id = pg_temp.u('f2');
update plan_workouts set completed_run_id = pg_temp.u('1'), completed_at = now() - interval '3 minutes' where id = pg_temp.u('f3');
insert into event_results (id, event_id, instance_start, user_id, run_id, duration_s, distance_m) values
  (pg_temp.u('43'), pg_temp.u('42'), now() - interval '1 hour', pg_temp.u('a1'), pg_temp.u('1'), 1500, 5000);
insert into live_run_pings (run_id, user_id, lat, lng, bpm) values (pg_temp.u('1'), pg_temp.u('a1'), 37, -77, 140);
-- One of its times still waits to be looked at.
delete from private.segment_effort_outlier_queue;
insert into private.segment_effort_outlier_queue (effort_id) values (pg_temp.u('13'));
delete from jobs;
insert into jobs (kind, payload) values ('run_climb', jsonb_build_object('run_id', pg_temp.u('1'), 'user_id', pg_temp.u('a1')));

-- Every kept row and every figure worked out from the run, as text.
create function pg_temp.snapshot(p_run uuid) returns table (rel text, saved jsonb) language plpgsql as $$
declare
  r record;
begin
  return query select 'runs', jsonb_agg(to_jsonb(t) - 'updated_at') from public.runs t where t.id = p_run;
  for r in select x.rel, x.col, x.parent from private.run_references() x where x.treatment = 'keep' loop
    return query execute format('select %L, jsonb_agg(to_jsonb(t) order by to_jsonb(t)::text) from %s t where t.%I %s', r.rel,
      private.run_reference_table(r.rel), r.col,
      case when r.parent is null then '= $1' else format('in (select p.id from public.%I p where p.run_id = $1)', r.parent) end)
      || case when r.rel = 'notifications' then format(' and t.user_id = %L', pg_temp.u('a1')) else '' end
      using p_run;
  end loop;
  return query select 'records', jsonb_agg(to_jsonb(t) order by t.distance) from public.personal_records t where t.user_id = pg_temp.u('a1');
  return query select 'improvements', jsonb_agg(to_jsonb(t) order by t.id) from public.personal_record_improvements t where t.user_id = pg_temp.u('a1');
  return query select 'ticks', jsonb_agg(jsonb_build_array(w.id, w.completed_run_id, w.completed_at, w.manually_completed, w.skipped_at,
           exists (select 1 from private.plan_workout_auto_links a where a.workout_id = w.id)) order by w.id)
      from public.plan_workouts w where w.week_id = pg_temp.u('f1');
  return query select 'results', jsonb_agg(to_jsonb(t) - 'updated_at' order by t.id) from public.event_results t where t.user_id = pg_temp.u('a1');
  return query select 'badges', jsonb_agg(to_jsonb(t) order by t.id) from public.achievements t where t.user_id = pg_temp.u('a1');
  return query select 'challenge', jsonb_build_array(
      (select jsonb_agg(to_jsonb(t)) from public.challenge_participants t where t.challenge_id = pg_temp.u('93')),
      (select sum(x.distance_m) from public.runs x where x.user_id = pg_temp.u('a1')));
  return query select 'route count', to_jsonb(t.run_count) from public.routes t where t.id = pg_temp.u('e1');
  return query select 'shoes', jsonb_agg(jsonb_build_array(g.gear_id, x.distance_m) order by g.gear_id, x.distance_m)
      from public.run_gear g join public.runs x on x.id = g.run_id where x.user_id = pg_temp.u('a1');
end;
$$;
create temp table before as select * from pg_temp.snapshot(pg_temp.u('1'));

create function pg_temp.become(p uuid) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', case when p is null then '' else jsonb_build_object('sub', p, 'role', 'authenticated')::text end, true);
end;
$$;

select is_empty($$ select rel from before where saved is null and rel not in ('private.withheld_run_hr') $$,
  'the run under test has a row in every table that is kept with one');

-- ── 2. The catalogue ──
select is_empty($$
  with recursive kept as (
    select 'public.runs'::regclass::oid as rel
    union
    select c.conrelid from kept k join pg_constraint c on c.confrelid = k.rel and c.contype = 'f' and c.confdeltype = 'c'
  ), found as (
    select c.conrelid::regclass::text as rel, a.attname::text as col
      from pg_constraint c
      join pg_attribute a on a.attrelid = c.conrelid and a.attnum = any(c.conkey)
     where c.contype = 'f' and c.confrelid in (select rel from kept) and c.confrelid <> c.conrelid
    union
    select a.attrelid::regclass::text, a.attname
      from pg_attribute a join pg_class t on t.oid = a.attrelid and t.relkind in ('r', 'p')
     where t.relnamespace in ('public'::regnamespace, 'private'::regnamespace) and a.attnum > 0 and not a.attisdropped
       and a.atttypid = 'uuid'::regtype
       and (a.attname like '%run\_id%' or a.attname in ('activity_id', 'entity_id', 'source_id', 'subject_id'))
  )
  (select rel, col from found except select r.rel, r.col from private.run_references() r)
  union all
  (select r.rel, r.col from private.run_references() r
    except select rel, col from found
    except select 'reports', 'target_id')
$$, 'every column that points at a run is listed as keep, recalculate, drop, block or stay');

select is_empty($$
  select c.conrelid::regclass, c.conname from pg_constraint c
   where c.contype = 'f' and cardinality(c.conkey) > 1
     and c.conrelid in (select private.run_reference_table(r.rel) from private.run_references() r where r.treatment = 'keep'
                        union select 'public.runs'::regclass)
$$, 'every foreign key of a kept table has one column, as prune_saved_rows reads them');

select is(
  (select array_agg(t.tgname::text order by t.tgname::text collate "C") from pg_trigger t
    where t.tgrelid = 'public.runs'::regclass and not t.tgisinternal and (t.tgtype & 12) <> 0),
  array['runs_a_skip_held_activity', 'runs_a_skip_trashed', 'runs_auto_tag_default_gear', 'runs_award_achievements_delete',
        'runs_award_achievements_insert', 'runs_clear_deletions', 'runs_drop_change_requests', 'runs_enqueue_climb_insert',
        'runs_enqueue_match_job_trigger',
        'runs_enqueue_motion_insert', 'runs_enqueue_safety_finish', 'runs_enqueue_segment_match', 'runs_enqueue_watch_distance_recompute',
        'runs_follow_strava_activity', 'runs_health_hr_gate', 'runs_import_recompute_challenges_insert', 'runs_keep_import_provenance', 'runs_keep_paid_fundraiser', 'runs_lock_caller',
        'runs_lock_owner', 'runs_maintain_route_run_count', 'runs_match_plan_workouts_delete', 'runs_match_plan_workouts_insert',
        'runs_normalize_audience', 'runs_normalize_safety_audience', 'runs_personal_records_delete', 'runs_personal_records_insert',
        'runs_record_deletions', 'runs_require_consent', 'runs_road_distance_matches_track', 'runs_stamp_updated_at', 'trg_notify_run_completed'],
  'a new insert or delete trigger on runs is looked at for what a restore should do before it is added here');

-- ── 1. The switches ──
select pg_temp.become(pg_temp.u('a1'));
update private.feature_flags set enabled = false where name = 'recently_deleted_runs';
select throws_ok($$ select move_to_trash('run', pg_temp.u('1')) $$, '0A000', null, 'the runs switch off refuses a run');
update private.feature_flags set enabled = true where name = 'recently_deleted_runs';
update private.feature_flags set enabled = false where name = 'recently_deleted';
select throws_ok($$ select move_to_trash('run', pg_temp.u('1')) $$, '0A000', null, 'and so does the trash switch off');
update private.feature_flags set enabled = true where name = 'recently_deleted';
select is((select count(*)::int from runs where id = pg_temp.u('1')), 1, 'the run is still there');
select pg_temp.become(pg_temp.u('b2'));
select is(move_to_trash('run', pg_temp.u('1')), 'not_found', 'another runner''s run is not found');
select pg_temp.become(pg_temp.u('a1'));

-- ── 6. Refused ──
update runs set metadata = metadata || '{"in_progress": true}' where id = pg_temp.u('2');
select throws_ok($$ select move_to_trash('run', pg_temp.u('2')) $$, '55006', null, 'a run being recorded is refused');
update runs set metadata = metadata - 'in_progress' where id = pg_temp.u('2');
savepoint donated;
select pg_temp.become(null);
insert into donations (fundraiser_id, owner_user_id, amount_cents, currency, status)
  values (pg_temp.u('31'), pg_temp.u('a1'), 500, 'usd', 'paid');
select pg_temp.become(pg_temp.u('a1'));
select throws_ok($$ select move_to_trash('run', pg_temp.u('1')) $$, '55006', null, 'and one whose fundraiser has donations');
rollback to savepoint donated;

-- ── 3. Away and back ──
delete from jobs where kind <> 'run_climb';
select is(move_to_trash('run', pg_temp.u('1')), 'moved', 'the run goes in the trash');
select is_empty($$ select s.rel from pg_temp.snapshot(pg_temp.u('1')) s
   where s.saved is not null and s.rel in (select 'runs' union select r.rel from private.run_references() r where r.treatment = 'keep') $$,
  'and no table still holds a row of it');
select is((select best_time_s from personal_records where user_id = pg_temp.u('a1') and distance = '5k'), 1900, 'the record falls back to the older run');
select is((select run_count from routes where id = pg_temp.u('e1')), 0, 'the route no longer counts it');
select is((select completed_run_id from plan_workouts where id = pg_temp.u('f3')), null, 'the workout is open again');
select results_eq($$ select item_kind, name from list_deleted_items() $$, $$ values ('run', 'Morning run') $$, 'it is listed by its title');
select is((select distance_m from list_deleted_items() where item_id = pg_temp.u('1')), 5000.25::double precision, 'with how far it went, for an import to know it by');
select is((select duration_s from list_deleted_items() where item_id = pg_temp.u('1')), 1500, 'and how long it lasted, to tell it from the next lap');
select is((select count(*)::int from run_deletions where run_id = pg_temp.u('1')), 1, 'phones are told to drop their copy');
select ok(not exists (select 1 from deleted_items d where d.content ?| array['run_shares', 'private.run_signal_quality', 'run_track_extents']
                        or d.content::text like '%Great run%'),
  'what the export gives holds no one else''s rows and none of the server''s own');

-- ── 7. Not saved again beside it ──
insert into runs (id, user_id, started_at, duration_s, distance_m, source) values (pg_temp.u('1'), pg_temp.u('a1'), now(), 1500, 5000, 'app');
insert into runs (id, user_id, started_at, duration_s, distance_m, source, external_id) values (pg_temp.u('7'), pg_temp.u('a1'), now(), 1500, 5000, 'strava', 'strava:77');
select is((select count(*)::int from runs where user_id = pg_temp.u('a1')), 1, 'neither a stale phone nor the next import brings it back');
select pg_temp.become(null);
insert into runs (id, user_id, started_at, duration_s, distance_m, source, external_id) values (pg_temp.u('8'), pg_temp.u('b2'), now(), 1500, 5000, 'strava', 'strava:77');
select is((select count(*)::int from runs where id = pg_temp.u('8')), 1, 'another account''s import of the same activity is its own');
select pg_temp.become(pg_temp.u('a1'));
savepoint merged;
insert into runs (id, user_id, started_at, duration_s, distance_m, source) values (pg_temp.u('9'), pg_temp.u('a1'), now() - interval '30 days', 1500, 5000, 'race');
update runs set external_id = (select links ->> 'external_id' from deleted_items where item_id = pg_temp.u('1')) where id = pg_temp.u('9');
insert into runs (id, user_id, started_at, duration_s, distance_m, source) values (pg_temp.u('9'), pg_temp.u('a1'), now() - interval '30 days', 1500, 5100, 'race')
  on conflict (id) do update set distance_m = excluded.distance_m;
select is((select distance_m::int from runs where id = pg_temp.u('9')), 5100, 'a run still here is saved, though it took the external id of one in the trash');
rollback to savepoint merged;

-- ── 7b. Hidden on Strava while in the trash ──
savepoint hidden;
create function pg_temp.kept_audience() returns text language sql as $$
  select concat_ws(',', content #>> '{runs,0,is_public}', content #>> '{runs,0,followers_only}', content #>> '{runs,0,metadata,strava_audience}')
    from deleted_items where item_id = pg_temp.u('1') $$;
update deleted_items set content = jsonb_set(content, '{runs,0,is_public}', 'true') where item_id = pg_temp.u('1');
select is(narrow_trashed_strava_run(pg_temp.u('a1'), pg_temp.u('1'), false, true, 'followers'), true, 'a run in the trash is narrowed');
select is(pg_temp.kept_audience(), 'false,true,followers', 'from everyone to followers');
select is((select content #>> '{runs,0,metadata,title}' from deleted_items where item_id = pg_temp.u('1')), 'Morning run', 'and keeps the rest');
select narrow_trashed_strava_run(pg_temp.u('a1'), pg_temp.u('1'), true, true, null);
select is(pg_temp.kept_audience(), 'false,true', 'it is never widened');
select narrow_trashed_strava_run(pg_temp.u('a1'), pg_temp.u('1'), false, false, 'only_me');
select is(restore_deleted_item('run', pg_temp.u('1')), 'restored', 'it still comes back');
select is((select concat_ws(',', is_public, followers_only) from runs where id = pg_temp.u('1')), 'f,f', 'and only the runner sees it');
select is(narrow_trashed_strava_run(pg_temp.u('a1'), pg_temp.u('1'), false, false, null), false, 'a run no longer in the trash answers false');
set local role authenticated;
select throws_ok($$ select narrow_trashed_strava_run(pg_temp.u('a1'), pg_temp.u('1'), false, false, null) $$, '42501', null, 'the runner cannot call it');
reset role;
rollback to savepoint hidden;

-- ── 8. The files ──
set local role authenticated;
select is((select count(*)::int from storage.objects where name like pg_temp.u('a1') || '/' || pg_temp.u('1') || '%'), 0, 'the owner cannot read its files');
select is((select count(*)::int from storage.objects where bucket_id = 'run-photos'), 0, 'nor its photos');
select is((select count(*)::int from storage.objects where bucket_id = 'runs' and name like pg_temp.u('a1') || '/' || pg_temp.u('2') || '%'), 1, 'another run''s track is still theirs');
select throws_ok($$ insert into storage.objects (bucket_id, name) values ('runs', pg_temp.u('a1') || '/' || pg_temp.u('1') || '.extra.json.gz') $$,
  '42501', null, 'nor write beside them');
select set_config('storage.allow_delete_query', 'true', true);
delete from storage.objects where name like pg_temp.u('a1') || '/' || pg_temp.u('1') || '%' or bucket_id = 'run-photos';
reset role;
select is((select count(*)::int from storage.objects where name like pg_temp.u('a1') || '/' || pg_temp.u('1') || '%' or bucket_id = 'run-photos' and name like pg_temp.u('a1') || '%'), 6,
  'an older app''s clean-up removes none of them');
select is_empty($$ select * from run_file_erase_paths() $$, 'and the worker is given none');
-- As the every-minute sweep leaves it, finding no such time.
delete from private.segment_effort_outlier_queue;

delete from jobs;
select is(restore_deleted_item('run', pg_temp.u('1')), 'restored', 'the run comes back');
select results_eq(
  $$ select s.rel, s.saved from pg_temp.snapshot(pg_temp.u('1')) s order by s.rel $$,
  $$ select b.rel, b.saved from before b order by b.rel $$,
  'every row, record, tick, badge, total and shoe is as it was');
select is_empty($$ select n.id from notifications n where n.user_id = pg_temp.u('b2') and n.run_id = pg_temp.u('1') $$, 'no follower is told again');
select is((select array_agg(kind order by kind) from jobs where status = 'queued'), array['run_climb'], 'only the work that was waiting is queued again: no email, push or rescore');
select is((select count(*)::int from run_deletions where run_id = pg_temp.u('1')), 0, 'phones may fetch it again');
select ok((select updated_at = now() from runs where id = pg_temp.u('1')), 'and it is stamped as changed now, so their next pull does');
select is_empty($$ select 1 from private.segment_effort_decision_tombstones where user_id = pg_temp.u('a1') $$, 'the decision kept for a later upload is not left behind');
select results_eq($$ select effort_id from private.segment_effort_outlier_queue where effort_id in (pg_temp.u('12'), pg_temp.u('13')) $$,
  $$ values (pg_temp.u('13')) $$, 'only the time that was waiting to be judged still is');
select is(restore_deleted_item('run', pg_temp.u('1')), 'already_restored', 'a restore sent twice changes nothing');
set local role authenticated;
select is((select count(*)::int from storage.objects where bucket_id = 'runs' and name like pg_temp.u('a1') || '/' || pg_temp.u('1') || '%'), 4, 'its files open again');
reset role;

-- ── 4. A notice no row of the run names, and a page whose owner lost payouts ──
savepoint quiet;
select set_config('threkir.restoring_run', 'on', true);
insert into notifications (user_id, actor_id, kind) values (pg_temp.u('c3'), pg_temp.u('a1'), 'follow');
select set_config('threkir.restoring_run', '', true);
select is_empty($$ select 1 from notifications where user_id = pg_temp.u('c3') and actor_id = pg_temp.u('a1') and kind = 'follow' $$,
  'nothing written during a restore tells anyone');
rollback to savepoint quiet;
select is(move_to_trash('run', pg_temp.u('1')), 'moved', 'the run goes in before its owner loses payments');
update instructor_payout_accounts set charges_enabled = false where user_id = pg_temp.u('a1');
select is(restore_deleted_item('run', pg_temp.u('1')), 'restored', 'the run comes back although its owner lost payments');
select isnt_empty($$ select 1 from fundraisers where id = pg_temp.u('31') $$, 'a fundraiser comes back although its owner can no longer take payments');
rollback to savepoint quiet;

-- ── 4. A tick the runner changed since ──
savepoint changed;
select is(move_to_trash('run', pg_temp.u('1')), 'moved', 'the run goes in before the runner ticks its workout');
update plan_workouts set manually_completed = true where id = pg_temp.u('f3');
select is(restore_deleted_item('run', pg_temp.u('1')), 'restored', 'the run comes back after its workout was ticked by hand');
select results_eq($$ select completed_run_id, manually_completed from plan_workouts where id = pg_temp.u('f3') $$,
  $$ values (null::uuid, true) $$, 'a workout ticked by hand meanwhile keeps that');
rollback to savepoint changed;

-- ── 4b. A run that took the automatic tick gives it back ──
savepoint matched;
insert into plan_workouts (id, week_id, scheduled_date, kind, target_distance_m) values
  (pg_temp.u('f5'), pg_temp.u('f1'), (now() at time zone 'America/New_York')::date - 7, 'easy', 6000);
insert into runs (id, user_id, started_at, duration_s, distance_m, source) values
  (pg_temp.u('5'), pg_temp.u('a1'), now() - interval '7 days', 2000, 6000, 'app'),
  (pg_temp.u('6'), pg_temp.u('a1'), now() - interval '7 days', 2000, 6300, 'app');
select is((select completed_run_id from plan_workouts where id = pg_temp.u('f5')), pg_temp.u('5'), 'the closest run has the tick');
select is(move_to_trash('run', pg_temp.u('5')), 'moved', 'the run with the automatic tick goes in');
select is((select completed_run_id from plan_workouts where id = pg_temp.u('f5')), pg_temp.u('6'), 'the other run takes it while that one is in the trash');
select is(restore_deleted_item('run', pg_temp.u('5')), 'restored', 'the run with the automatic tick comes back');
select is((select completed_run_id from plan_workouts where id = pg_temp.u('f5')), pg_temp.u('5'), 'and gives it back');
rollback to savepoint matched;

-- ── 3b. Something saved since ──
savepoint taken;
select is(move_to_trash('run', pg_temp.u('1')), 'moved', 'the run goes in before it is imported again');
update private.feature_flags set enabled = false where name = 'recently_deleted';
insert into runs (id, user_id, started_at, duration_s, distance_m, source, external_id) values (pg_temp.u('7'), pg_temp.u('a1'), now(), 1500, 5000, 'strava', 'strava:77');
update private.feature_flags set enabled = true where name = 'recently_deleted';
select is(restore_deleted_item('run', pg_temp.u('1')), 'conflict', 'a restore over a re-import answers conflict');
select is((select count(*)::int from deleted_items where item_id = pg_temp.u('1')), 1, 'and keeps the run in the trash');
select is(coalesce(current_setting('threkir.restoring_run', true), ''), '', 'and leaves nothing silenced behind it');
rollback to savepoint taken;

-- ── 5 and 10. The other end has gone ──
savepoint gone;
select is(move_to_trash('run', pg_temp.u('1')), 'moved', 'the run goes in before its gear, route and course are deleted');
delete from gear where id = pg_temp.u('92');
delete from routes where id = pg_temp.u('e1');
delete from global_segments where id = pg_temp.u('e4');
select pg_temp.become(null);
delete from auth.users where id = pg_temp.u('c3');
select ok((select d.internal::text not like '%' || pg_temp.u('c3') || '%' from deleted_items d where d.item_id = pg_temp.u('1')),
  'an account''s rows leave other runners'' trash when it is deleted');
select pg_temp.become(pg_temp.u('a1'));
select is(restore_deleted_item('run', pg_temp.u('1')), 'restored', 'the run still comes back');
select results_eq(
  $$ select (select route_id from runs where id = pg_temp.u('1')),
            (select count(*)::int from run_gear where run_id = pg_temp.u('1')),
            (select count(*)::int from run_kudos where run_id = pg_temp.u('1')),
            (select array_agg(id) from run_comments where run_id = pg_temp.u('1')),
            (select count(*)::int from run_shares where run_id = pg_temp.u('1')),
            (select array_agg(id) from global_segment_efforts where run_id = pg_temp.u('1')) $$,
  $$ values (null::uuid, 0, 1, array[pg_temp.u('23')], 0, array[pg_temp.u('12')]) $$,
  'without the route, the shoe, the course, or what the deleted account left on it and the reply under that');
rollback to savepoint gone;

-- ── 8b. A rewritten file is measured again ──
savepoint rewritten;
select is(move_to_trash('run', pg_temp.u('1')), 'moved', 'the run goes in before its track is rewritten');
update storage.objects set version = 'v2' where name = pg_temp.u('a1') || '/' || pg_temp.u('1') || '.json.gz';
select is(restore_deleted_item('run', pg_temp.u('1')), 'restored', 'the run comes back after its track was rewritten');
select ok((select array_agg(kind::text) from jobs where status = 'queued') @> array['map_match', 'segment_match', 'run_motion'],
  'a track rewritten in the meantime is measured again');
rollback to savepoint rewritten;

-- ── 9. Health-data consent ──
savepoint withdrawn;
select is(move_to_trash('run', pg_temp.u('1')), 'moved', 'the run goes in before consent is withdrawn');
select is((select array_agg(has_hr) from trashed_runs_for_health_erase(pg_temp.u('a1'))), array[true], 'its heart rate is in the trash');
select withdraw_health_data_consent();
select ok((select d.content::text !~* 'bpm|heart|\.hr\.' from deleted_items d where d.item_id = pg_temp.u('1')), 'withdrawing consent takes it out, with the note that mentions it');
select results_eq($$ select track_url, has_hr from trashed_runs_for_health_erase(pg_temp.u('a1')) $$,
  $$ values (pg_temp.u('a1') || '/' || pg_temp.u('1') || '.json.gz', false) $$, 'and the worker is given its files to clear');
select pg_temp.become(null);
update user_profiles set health_data_consent_at = now() where id = pg_temp.u('a1');
select pg_temp.become(pg_temp.u('a1'));
select is(restore_deleted_item('run', pg_temp.u('1')), 'restored', 'the run comes back after consent is given again');
select is((select metadata from runs where id = pg_temp.u('1')), '{"title": "Morning run", "steps": 6100}'::jsonb, 'no restore brings it back');
rollback to savepoint withdrawn;

savepoint withheld;
insert into private.withheld_run_hr (run_id, user_id, hr) values (pg_temp.u('2'), pg_temp.u('a1'), '{"avg_bpm": 133}');
select is(move_to_trash('run', pg_temp.u('2')), 'moved', 'the run with withheld heart rate goes in');
select is(restore_deleted_item('run', pg_temp.u('2')), 'restored', 'the run with withheld heart rate comes back');
select is((select metadata -> 'avg_bpm' from runs where id = pg_temp.u('2')), '133'::jsonb, 'heart rate withheld before consent is given back to a run restored after it');
rollback to savepoint withheld;

-- ── 9b. The worker's list is read in pages ──
savepoint pages;
select pg_temp.become(null);
insert into deleted_items (user_id, item_kind, item_id, content, links)
select pg_temp.u('a1'), 'run', pg_temp.u((7000 + n)::text), '{"runs": [{}]}', '{}' from generate_series(1, 1203) n;
select is((select count(*)::int from trashed_runs_for_health_erase(pg_temp.u('a1'), null, 100000)), 500, 'one page is never cut at the API row limit');
create temporary table read_ids (n int, id uuid) on commit drop;
do $$
declare v_after uuid; v_n int := 0;
begin
  loop
    insert into read_ids select v_n, r.id from trashed_runs_for_health_erase(pg_temp.u('a1'), v_after, 500) r;
    exit when not found;
    select max(id::text)::uuid into v_after from read_ids where n = v_n;
    v_n := v_n + 1;
  end loop;
end $$;
select results_eq($$ select count(*)::int, count(distinct id)::int from read_ids $$, $$ values (1203, 1203) $$, 'and the pages hold every run once');
rollback to savepoint pages;

-- ── 8c. Gone for good ──
select is(move_to_trash('run', pg_temp.u('1')), 'moved', 'the run goes in to be deleted for good');
delete from jobs;
savepoint purged;
update deleted_items set deleted_at = now() - interval '28 days' where item_id = pg_temp.u('1');
select is(restore_deleted_item('run', pg_temp.u('1')), 'not_found', 'past 28 days it cannot be restored');
select is(private.purge_deleted_items(), 1, 'and the purge removes it');
select is((select count(*)::int from run_file_erase_paths()), 6, 'leaving its files to the worker');
rollback to savepoint purged;
select ok(delete_for_good('run', pg_temp.u('1')), 'delete for good removes it');
select results_eq($$ select bucket, count(*)::int from run_file_erase_paths() group by bucket order by bucket $$,
  $$ values ('run-photos', 2), ('runs', 4) $$, 'and lists its track, its derived files and its photos');
select is((select count(*)::int from jobs where kind = 'run_file_erase'), 1, 'one job is queued');
set local role authenticated;
select is((select count(*)::int from storage.objects where bucket_id = 'runs' and name like pg_temp.u('a1') || '/' || pg_temp.u('1') || '%'), 0, 'they stay closed until then');
select throws_ok($$ select * from run_file_erase_paths() $$, '42501', null, 'the list is the worker''s alone');
reset role;
savepoint late;
update private.run_file_erasures set requested_at = now() - interval '25 hours';
select is((private.deleted_items_overdue_summary() ->> 'overdue_count')::int, 1, 'files still there a day later raise the alert');
rollback to savepoint late;
select set_config('storage.allow_delete_query', 'true', true);
delete from storage.objects where name like pg_temp.u('a1') || '/' || pg_temp.u('1') || '.%' or bucket_id = 'run-photos';
select is_empty($$ select * from run_file_erase_paths() $$, 'erased files are not given again');
select is((select count(*)::int from private.run_file_erasures), 0, 'and the run leaves the list');

select is(move_to_trash('run', pg_temp.u('2')), 'moved', 'the runner''s other run goes in before the account is deleted');
select pg_temp.become(null);
-- Rows written and unlinked in one transaction, which only a test does, trip
-- their own foreign keys in the cascade.
delete from training_plans where user_id = pg_temp.u('a1');
delete from notifications where user_id = pg_temp.u('a1') or actor_id = pg_temp.u('a1');
delete from auth.users where id = pg_temp.u('a1');
select is((select count(*)::int from deleted_items where user_id = pg_temp.u('a1')), 0, 'the account takes its trash with it');

select * from finish();
rollback;
