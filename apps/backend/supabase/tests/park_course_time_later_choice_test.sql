-- A park course time follows a choice its runner makes after the run was
-- scored, and a time that reaches the board late gets the signal-quality
-- review (decisions § 3419, migrations 20280629100000 and 20280629100001).
--
--   S1  course C1, route RT; the event EV names C1
--   S3  course C3, route RT3, closed after r7's time on it was written
--
-- O's runs, each a plain run scored `unclaimed` on S1 (r7 on S3):
--   r1  linked to RT by its runner          -> ok
--   r2  linked to EV by its runner          -> ok
--   r3  its track was changed after scoring -> linked, held under_review
--   r4  linked, then excluded by a person   -> stays excluded through relinks
--   r5  new track bytes not scored yet      -> linked, stays unclaimed
--   r6  linked by the server, by a connected app, then by a type change
--       waiting for its pass                -> stays unclaimed
--   r7  on the closed course                -> linked, stays unclaimed
--   r8  its time was removed by a re-score  -> linked, no time appears
--   r9  linked to a route that is no course -> stays unclaimed
--   ra  flagged, gate off then on           -> claimed, held; restored, stays
--   rb  flagged                             -> linked, held
--   rc  flagged, then scored again clean    -> claimed, stays ok
--   rd  excluded, deleted, saved again      -> linked, excluded again

begin;

select plan(38);

-- ── Fixture ──
insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values
  ('00000000-0000-0000-0000-000034190001', 'authenticated', 'authenticated', 'o@later.local', '', now(), now()),
  ('00000000-0000-0000-0000-000034190002', 'authenticated', 'authenticated', 'y@later.local', '', now(), now());

insert into user_profiles (id, display_name)
values
  ('00000000-0000-0000-0000-000034190001', 'Later Owner'),
  ('00000000-0000-0000-0000-000034190002', 'Later Organiser')
on conflict (id) do update set display_name = excluded.display_name;

select tests.confirm_consent();

insert into global_segments (id, name, waypoints, distance_m, is_active)
values
  ('c3190000-0000-0000-0000-0000000000d1', 'Later Loop',
   '[{"lat":37.3,"lng":-77.3},{"lat":37.304,"lng":-77.3}]', 450, true),
  ('c3190000-0000-0000-0000-0000000000d3', 'Later Closed Loop',
   '[{"lat":37.32,"lng":-77.3},{"lat":37.324,"lng":-77.3}]', 450, true);

insert into parks (id, slug, name, agency, region_code, country_code, timezone, is_active)
values ('c3190000-0000-0000-0000-0000000000a1', 'later-state-park', 'Later State Park',
        'state', 'US-VA', 'US', 'America/New_York', true);

insert into routes (id, user_id, name, waypoints, distance_m, is_public)
values
  ('c3190000-0000-0000-0000-0000000000f1', '00000000-0000-0000-0000-000034190002', 'Later Loop',
   '[{"lat":37.3,"lng":-77.3},{"lat":37.304,"lng":-77.3}]', 450, true),
  ('c3190000-0000-0000-0000-0000000000f3', '00000000-0000-0000-0000-000034190002', 'Later Closed Loop',
   '[{"lat":37.32,"lng":-77.3},{"lat":37.324,"lng":-77.3}]', 450, true),
  ('c3190000-0000-0000-0000-0000000000f9', '00000000-0000-0000-0000-000034190001', 'My own way',
   '[{"lat":37.3,"lng":-77.3},{"lat":37.304,"lng":-77.3}]', 450, false);

insert into park_courses (id, park_id, global_segment_id, slug, course_shape, geometry_source, route_id)
values
  ('c3190000-0000-0000-0000-0000000000c1', 'c3190000-0000-0000-0000-0000000000a1',
   'c3190000-0000-0000-0000-0000000000d1', 'later-loop', 'loop', 'osm', 'c3190000-0000-0000-0000-0000000000f1'),
  ('c3190000-0000-0000-0000-0000000000c3', 'c3190000-0000-0000-0000-0000000000a1',
   'c3190000-0000-0000-0000-0000000000d3', 'later-closed-loop', 'loop', 'osm', 'c3190000-0000-0000-0000-0000000000f3');

insert into clubs (id, owner_id, name, slug, is_public, join_policy)
values ('c3190000-0000-0000-0000-0000000000b1', '00000000-0000-0000-0000-000034190002',
        'Later Club', 'later-club-3419', true, 'open');

insert into events (id, club_id, title, starts_at, author_id, park_course_id)
values ('c3190000-0000-0000-0000-0000000000e1', 'c3190000-0000-0000-0000-0000000000b1',
        'Saturday loop', '2026-10-17T13:00:00Z', '00000000-0000-0000-0000-000034190002',
        'c3190000-0000-0000-0000-0000000000c1');

create function pg_temp.lc_run(p_k text) returns uuid language sql immutable as $$
  select ('c3200000-0000-0000-0000-00000000000' || p_k)::uuid
$$;

create function pg_temp.lc_add_run(p_k text, p_day integer) returns void language plpgsql as $$
begin
  insert into runs (id, user_id, started_at, distance_m, duration_s, source, activity_type, track_url, is_public)
  values (pg_temp.lc_run(p_k), '00000000-0000-0000-0000-000034190001',
          '2026-10-01T14:00:00Z'::timestamptz + make_interval(days => p_day), 5000, 1200, 'app', 'run',
          '00000000-0000-0000-0000-000034190001/' || pg_temp.lc_run(p_k)::text || '.json.gz', true);
  insert into storage.objects (bucket_id, name, version)
  values ('runs', '00000000-0000-0000-0000-000034190001/' || pg_temp.lc_run(p_k)::text || '.json.gz', 'v1');
end;
$$;

-- One pass of the run's v1 bytes, timing p_segment, or nothing when it is null.
create function pg_temp.lc_score(p_k text, p_segment text) returns void language plpgsql as $$
declare
  v_status text;
begin
  select record_segment_match(
    r.id, 'v1', 37.2, -77.4, 37.4, -77.2,
    array['c3190000-0000-0000-0000-0000000000d1', 'c3190000-0000-0000-0000-0000000000d3']::uuid[],
    case when p_segment is null then '[]'::jsonb
         else jsonb_build_array(jsonb_build_object(
           'global_segment_id', 'c3190000-0000-0000-0000-0000000000d' || p_segment,
           'time_seconds', 200, 'started_at', r.started_at + interval '5 minutes', 'matched_by', 'gate')) end,
    'run')
    into v_status
    from runs r where r.id = pg_temp.lc_run(p_k);
  if v_status is distinct from 'recorded' then
    raise exception 'lc_score %: %', p_k, v_status;
  end if;
end;
$$;

create function pg_temp.lc_state(p_k text) returns text language sql stable as $$
  select coalesce((select e.state from global_segment_efforts e where e.run_id = pg_temp.lc_run(p_k)), 'none')
$$;

create function pg_temp.lc_counts(p_k text) returns boolean language sql stable as $$
  select coalesce((select private.effort_counts_on_boards(e.run_id, e.state)
                     from global_segment_efforts e where e.run_id = pg_temp.lc_run(p_k)), false)
$$;

create function pg_temp.lc_flag(p_k text, p_flags text[]) returns void language plpgsql as $$
begin
  perform record_run_signal_quality(pg_temp.lc_run(p_k), 'v1', 2, '{"accuracy":{"fixes":3}}'::jsonb, p_flags);
end;
$$;

-- The runner's own session, for the statements that follow.
create function pg_temp.lc_as_owner() returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims',
    '{"sub":"00000000-0000-0000-0000-000034190001","role":"authenticated"}', true);
end;
$$;
create function pg_temp.lc_as_server() returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', '{}', true);
end;
$$;

do $$
declare k text; n integer := 0;
begin
  foreach k in array array['1', '2', '3', '4', '5', '6', '7', '8', '9', 'a', 'b', 'c', 'd'] loop
    n := n + 1;
    perform pg_temp.lc_add_run(k, n);
    perform pg_temp.lc_score(k, case when k = '7' then '3' else '1' end);
  end loop;
end $$;

update park_courses set status = 'closed', status_note = 'Closed for the test.'
 where id = 'c3190000-0000-0000-0000-0000000000c3';

-- 1.
select is(
  (select count(*)::int from global_segment_efforts e
    where e.user_id = '00000000-0000-0000-0000-000034190001' and e.state = 'unclaimed'),
  13, 'every plain run starts with an unclaimed time');

-- ── Grants ──

-- 2.
select ok(
  not has_function_privilege('authenticated', 'private.run_scoring_is_current(uuid)', 'EXECUTE')
  and not has_function_privilege('authenticated', 'private.hold_effort_for_signal_quality(uuid, text[], integer)', 'EXECUTE')
  and not has_function_privilege('anon', 'private.run_scoring_is_current(uuid)', 'EXECUTE')
  and not has_function_privilege('anon', 'private.hold_effort_for_signal_quality(uuid, text[], integer)', 'EXECUTE'),
  'no client calls the helpers');

-- 3.
select ok(
  not has_function_privilege('mcp_connector', 'private.run_scoring_is_current(uuid)', 'EXECUTE')
  and not has_function_privilege('mcp_connector', 'private.hold_effort_for_signal_quality(uuid, text[], integer)', 'EXECUTE'),
  'nor does a connected app');

-- ── The runner links a route, then an event ──

delete from jobs where kind = 'segment_match';

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"00000000-0000-0000-0000-000034190001","role":"authenticated"}';
update runs set route_id = 'c3190000-0000-0000-0000-0000000000f1' where id = 'c3200000-0000-0000-0000-000000000001';
reset role;

-- 4.
select is(pg_temp.lc_state('1') || ':' || pg_temp.lc_counts('1')::text, 'ok:true',
  'linking the course''s route puts the time on the board at once');

-- 5.
select is(
  (select tier from achievements
    where user_id = '00000000-0000-0000-0000-000034190001' and badge_key = 'park_courses'),
  'bronze', 'and earns what a time the run chose earns');

-- 6.
select is(
  (select count(*)::int from private.segment_effort_state_log l
     join global_segment_efforts e on e.id = l.effort_id where e.run_id = pg_temp.lc_run('1'))
  + (select count(*)::int from park_course_claims where run_id = pg_temp.lc_run('1')),
  0, 'the link is no decision and no Add to board: neither is recorded');

-- 7. The one job is the route coverage the link already queued.
select is(
  (select string_agg(j.payload::text, ',') from jobs j where j.kind = 'segment_match'),
  jsonb_build_object('coverage_run_id', pg_temp.lc_run('1'))::text,
  'the link queues no scoring pass');

delete from jobs where kind = 'segment_match';
select pg_temp.lc_as_owner();
update runs set event_id = 'c3190000-0000-0000-0000-0000000000e1' where id = pg_temp.lc_run('2');

-- 8.
select is(pg_temp.lc_state('2') || ':' || pg_temp.lc_counts('2')::text, 'ok:true',
  'linking an event that names the course does the same');

-- 9.
select is((select count(*)::int from jobs where kind = 'segment_match'), 0,
  'and queues nothing at all');

-- 10. The pass that comes later changes nothing and queues nothing.
do $$ begin perform pg_temp.lc_score('2', '1'); end $$;
select is(
  pg_temp.lc_state('2') || ':' || (select count(*)::text from jobs where kind = 'segment_match'),
  'ok:0', 'a later pass agrees with it and starts no other');

-- 11.
update runs set route_id = null where id = pg_temp.lc_run('1');
select is(pg_temp.lc_state('1'), 'ok', 'taking the link off leaves the time on the board, as a pass does');

-- 12.
update runs set route_id = 'c3190000-0000-0000-0000-0000000000f9' where id = pg_temp.lc_run('9');
select is(pg_temp.lc_state('9'), 'unclaimed', 'a route that is no course''s chooses no course');

-- ── Not a way around a hold ──

-- 13.
insert into private.run_track_scored_hash (run_id, scored_version, rewritten_after_scoring_at)
values (pg_temp.lc_run('3'), 'v1', now())
on conflict (run_id) do update set rewritten_after_scoring_at = excluded.rewritten_after_scoring_at;
update runs set route_id = 'c3190000-0000-0000-0000-0000000000f1' where id = pg_temp.lc_run('3');
select is(pg_temp.lc_state('3') || ':' || pg_temp.lc_counts('3')::text, 'under_review:false',
  'a run whose track was changed after scoring is held, not published');

-- 14.
update runs set route_id = null where id = pg_temp.lc_run('3');
update runs set route_id = 'c3190000-0000-0000-0000-0000000000f1' where id = pg_temp.lc_run('3');
select is(pg_temp.lc_state('3'), 'under_review', 'and linking it again does not lift the hold');

-- 15.
update runs set route_id = 'c3190000-0000-0000-0000-0000000000f1' where id = pg_temp.lc_run('4');
do $$ begin
  perform private.set_segment_effort_state(
    (select id from global_segment_efforts where run_id = pg_temp.lc_run('4')), 'excluded', 'Recorded on a bike.');
end $$;
update runs set route_id = null where id = pg_temp.lc_run('4');
update runs set route_id = 'c3190000-0000-0000-0000-0000000000f1' where id = pg_temp.lc_run('4');
update runs set event_id = 'c3190000-0000-0000-0000-0000000000e1' where id = pg_temp.lc_run('4');
select is(pg_temp.lc_state('4') || ':' || pg_temp.lc_counts('4')::text, 'excluded:false',
  'an excluded time stays excluded through every link');

-- 16.
update storage.objects set version = 'v2'
 where bucket_id = 'runs' and name like '%/' || pg_temp.lc_run('5')::text || '.json.gz';
insert into private.run_track_scored_hash (run_id, scored_version, rewritten_after_scoring_at)
values (pg_temp.lc_run('5'), 'v1', null)
on conflict (run_id) do update set rewritten_after_scoring_at = null;
update runs set route_id = 'c3190000-0000-0000-0000-0000000000f1' where id = pg_temp.lc_run('5');
select is(pg_temp.lc_state('5'), 'unclaimed',
  'a time from bytes the run no longer has waits for the pass of the new ones');

-- 17.
select pg_temp.lc_as_server();
update runs set route_id = 'c3190000-0000-0000-0000-0000000000f1' where id = pg_temp.lc_run('6');
select is(pg_temp.lc_state('6'), 'unclaimed', 'a route the server linked by itself is no choice of the runner''s');

-- 18.
update runs set route_id = null where id = pg_temp.lc_run('6');
select set_config('request.jwt.claims',
  '{"sub":"00000000-0000-0000-0000-000034190001","role":"mcp_connector"}', true);
update runs set route_id = 'c3190000-0000-0000-0000-0000000000f1' where id = pg_temp.lc_run('6');
select is(pg_temp.lc_state('6'), 'unclaimed', 'nor is one a connected app linked');

-- 19.
select pg_temp.lc_as_owner();
update runs set route_id = null where id = pg_temp.lc_run('6');
update runs set activity_type = 'walk' where id = pg_temp.lc_run('6');
update runs set route_id = 'c3190000-0000-0000-0000-0000000000f1' where id = pg_temp.lc_run('6');
select is(pg_temp.lc_state('6'), 'unclaimed',
  'a time checked under another activity type waits for the pass of the new one');

-- 20.
update runs set route_id = 'c3190000-0000-0000-0000-0000000000f3' where id = pg_temp.lc_run('7');
select is(pg_temp.lc_state('7'), 'unclaimed', 'a closed course''s board takes no time');

-- 21.
do $$ begin perform pg_temp.lc_score('8', null); end $$;
update runs set route_id = 'c3190000-0000-0000-0000-0000000000f1' where id = pg_temp.lc_run('8');
select is(pg_temp.lc_state('8'), 'none', 'a time a pass removed does not come back with a link');

-- ── The signal-quality review reaches a time claimed later ──

do $$ begin
  perform pg_temp.lc_flag('a', array['fabricated_shape', 'over_smooth_line']);
  perform pg_temp.lc_flag('b', array['fabricated_shape']);
  perform pg_temp.lc_flag('c', array['fabricated_shape']);
end $$;

-- 22.
select is(
  review_run_signal_quality(pg_temp.lc_run('a'), 'v1', 2, array['fabricated_shape']),
  'disabled', 'the review does nothing to a time while its gate is off');

-- 23.
select is(
  (select q.review_flags from private.run_signal_quality q where q.run_id = pg_temp.lc_run('a')),
  array['fabricated_shape'], 'and keeps the flags its version''s review set names');

update private.feature_flags set enabled = true where name = 'park_course_signal_quality_review';

-- 24.
select is(
  review_run_signal_quality(pg_temp.lc_run('b'), 'v1', 2, array['fabricated_shape']),
  'none', 'with the gate on, the review holds no unclaimed time');

-- 25.
select is(pg_temp.lc_state('b'), 'unclaimed', 'which stays its runner''s own');

create temp table lc_out (k text primary key, v text);

-- 26.
insert into lc_out
select 'a', claim_park_course_effort((select id from global_segment_efforts where run_id = pg_temp.lc_run('a')));
select is((select v from lc_out where k = 'a') || ':' || pg_temp.lc_counts('a')::text, 'under_review:false',
  'Add to board on a flagged run is held for a person');

-- 27.
select results_eq(
  $$ select e.state_reason, l.old_state, l.new_state, l.decided_by is null
       from global_segment_efforts e
       join private.segment_effort_state_log l on l.effort_id = e.id
      where e.run_id = pg_temp.lc_run('a') $$,
  $$ values ('This time is off the board while a person checks it, because the run''s GPS recording looked unusual.'::text,
             'ok'::text, 'under_review'::text, true) $$,
  'with the sentence and the system decision an ordinary time gets');

-- 28.
select results_eq(
  $$ select r.reason, r.status, r.notes
       from reports r
      where r.target_id = (select id from global_segment_efforts where run_id = pg_temp.lc_run('a')) $$,
  $$ values ('signal_quality'::text, 'pending'::text,
             'Automatic signal-quality check, detector version 2: fabricated_shape. The findings are on /admin/signal-quality.'::text) $$,
  'and one system report, naming only the reviewed flag');

-- 29.
update runs set route_id = 'c3190000-0000-0000-0000-0000000000f1' where id = pg_temp.lc_run('b');
select is(pg_temp.lc_state('b') || ':' || pg_temp.lc_counts('b')::text, 'under_review:false',
  'a later link on a flagged run is held the same way');

-- 30.
do $$ begin
  perform private.set_segment_effort_state(
    (select id from global_segment_efforts where run_id = pg_temp.lc_run('a')), 'ok', 'Checked: a real run.');
end $$;
update runs set route_id = 'c3190000-0000-0000-0000-0000000000f1' where id = pg_temp.lc_run('a');
select is(
  pg_temp.lc_state('a') || ':'
    || review_run_signal_quality(pg_temp.lc_run('a'), 'v1', 2, array['fabricated_shape']),
  'ok:none', 'a time a person restored is never held again');

-- 31.
select is(
  review_run_signal_quality(pg_temp.lc_run('c'), 'v1', 2, array['fabricated_shape']), 'none',
  'c is flagged like the others');
do $$ begin perform pg_temp.lc_flag('c', array['fabricated_shape']); end $$;
-- 32.
select is(
  (select q.review_flags from private.run_signal_quality q where q.run_id = pg_temp.lc_run('c')),
  '{}'::text[], 'a new pass''s row starts with no reviewed flags');
insert into lc_out
select 'c', claim_park_course_effort((select id from global_segment_efforts where run_id = pg_temp.lc_run('c')));
-- 33.
select is((select v from lc_out where k = 'c'), 'ok', 'so a claim before that pass''s review is not held on old ones');
insert into lc_out
select 'c2', review_run_signal_quality(pg_temp.lc_run('c'), 'v1', 2, array['fabricated_shape']);
-- 34.
select is((select v from lc_out where k = 'c2'), 'held', 'and the review itself then holds the claimed time');
-- 35.
select is(pg_temp.lc_state('c') || ':' || pg_temp.lc_counts('c')::text, 'under_review:false',
  'which is off the board');

-- ── A deleted run saved again ──

update runs set route_id = 'c3190000-0000-0000-0000-0000000000f1' where id = pg_temp.lc_run('d');
do $$ begin
  perform private.set_segment_effort_state(
    (select id from global_segment_efforts where run_id = pg_temp.lc_run('d')), 'excluded', 'Recorded on a bike.');
end $$;
delete from runs where id = pg_temp.lc_run('d');
select pg_temp.lc_as_server();
-- The same recording under a new id.
insert into runs (id, user_id, started_at, distance_m, duration_s, source, activity_type, track_url, is_public)
values (pg_temp.lc_run('e'), '00000000-0000-0000-0000-000034190001', '2026-10-14T14:00:00Z', 5000, 1200, 'app', 'run',
        '00000000-0000-0000-0000-000034190001/' || pg_temp.lc_run('e')::text || '.json.gz', true);
insert into storage.objects (bucket_id, name, version)
values ('runs', '00000000-0000-0000-0000-000034190001/' || pg_temp.lc_run('e')::text || '.json.gz', 'v1');
do $$ begin perform pg_temp.lc_score('e', '1'); end $$;

-- 36.
select is(pg_temp.lc_state('e'), 'unclaimed', 'the same recording saved again starts unclaimed');

-- 37.
select pg_temp.lc_as_owner();
update runs set route_id = 'c3190000-0000-0000-0000-0000000000f1' where id = pg_temp.lc_run('e');
select is(pg_temp.lc_state('e') || ':' || pg_temp.lc_counts('e')::text, 'excluded:false',
  'and a link brings back the decision made on it, not its place');

-- ── Nothing loops ──

-- 38.
delete from jobs where kind = 'segment_match';
update runs set event_id = event_id, route_id = route_id
 where user_id = '00000000-0000-0000-0000-000034190001';
update runs set event_id = null where id = pg_temp.lc_run('2');
update runs set event_id = 'c3190000-0000-0000-0000-0000000000e1' where id = pg_temp.lc_run('2');
select is((select count(*)::int from jobs where kind = 'segment_match'), 0,
  'saving the same links, or taking an event off and on, queues no scoring');

select * from finish();
rollback;
