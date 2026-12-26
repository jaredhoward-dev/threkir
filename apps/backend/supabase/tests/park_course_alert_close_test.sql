-- Pins 20280526100000 (issue #1647, decisions § 3268): a course is closed for
-- an NPS alert with nobody reading it only when the sweep's rule passed the
-- alert and the database agrees.
--
-- The database keeps a pair the sweep sends only when the flag is this park's,
-- matched a whole trail, is a Park Closure, is still listed and waiting for
-- review and has never closed the course, and the course is open. With
-- `park_course_alert_close` off it stamps close_ready_at and closes nothing.
-- With it on it closes the course with a note naming the source, logs the
-- closure with no actor, ties it to the alert and files the flag as reviewed.
-- A second sweep changes nothing, an admin who reopens the course is not
-- overruled, and the course reopens through settle_park_alert_closures when
-- the alert is over.

begin;
select plan(36);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values
  ('d3254000-0000-0000-0000-000000000001', 'authenticated', 'authenticated', 'close-runner@pac.local', '', now(), now()),
  ('d3254000-0000-0000-0000-000000000002', 'authenticated', 'authenticated', 'close-admin@pac.local', '', now(), now());
select tests.confirm_consent();
insert into app_admins (user_id) values ('d3254000-0000-0000-0000-000000000002');

insert into parks (id, slug, name, agency, region_code, country_code, timezone, is_active, nps_park_code)
values
  ('d3254222-0000-0000-0000-000000000001', 'pac-main', 'PAC Main', 'nps', 'US-VA', 'US', 'America/New_York', true, 'zzyc'),
  ('d3254222-0000-0000-0000-000000000002', 'pac-other', 'PAC Other', 'nps', 'US-VA', 'US', 'America/New_York', true, 'zzyd');

create function pg_temp.course_id(p_n integer) returns uuid language sql immutable as $$
  select ('d3254333-0000-0000-0000-' || lpad(p_n::text, 12, '0'))::uuid;
$$;

create function pg_temp.act_as_admin(p_on boolean) returns void language sql as $$
  select set_config('request.jwt.claims',
    case when p_on then '{"sub":"d3254000-0000-0000-0000-000000000002","role":"authenticated"}' else '{}' end, true);
$$;

-- One course with one alert on it, `A-<slug>`.
create function pg_temp.mk(
  p_n integer, p_slug text, p_match text default 'trail', p_category text default 'Park Closure',
  p_status text default 'open', p_park text default 'pac-main', p_url text default null
) returns void language plpgsql as $$
declare
  v_segment uuid := gen_random_uuid();
begin
  insert into global_segments (id, name, waypoints, distance_m, is_active)
  values (v_segment, 'PAC ' || p_slug,
          jsonb_build_array(jsonb_build_object('lat', 21 + p_n * 0.1, 'lng', -78.4),
                            jsonb_build_object('lat', 21.004 + p_n * 0.1, 'lng', -78.4)), 450, true);
  insert into park_courses (id, park_id, global_segment_id, slug, course_shape, geometry_source, status)
  values (pg_temp.course_id(p_n), (select id from parks where slug = p_park), v_segment, 'pac-' || p_slug, 'loop', 'nps',
          p_status);
  insert into park_course_nps_alerts (park_course_id, alert_id, category, title, match, url, matched_trail, matched_text)
  values (pg_temp.course_id(p_n), 'A-' || p_slug, p_category, 'Alert ' || p_slug, p_match, p_url,
          case when p_match like 'trail%' then 'Limberlost Trail' end,
          case when p_match like 'trail%' then 'Limberlost Trail closed through March 14, 2027' end);
end;
$$;

create function pg_temp.statuses() returns text language sql as $$
  select string_agg(substr(pc.slug, 5) || ':' || pc.status, ',' order by pc.id)
    from park_courses pc where pc.slug like 'pac-%';
$$;

select pg_temp.mk(1, 'plain');
select pg_temp.mk(2, 'linked', p_url => 'https://www.nps.gov/zzyc/learn/news/limberlost.htm');
select pg_temp.mk(3, 'named', p_match => 'named');
select pg_temp.mk(4, 'caution', p_category => 'Caution');
select pg_temp.mk(5, 'unclear', p_match => 'trail_unclear');
select pg_temp.mk(6, 'reviewed');
select pg_temp.mk(7, 'gone');
select pg_temp.mk(8, 'seasonal', p_status => 'seasonal');
select pg_temp.mk(9, 'shut', p_status => 'closed');
select pg_temp.mk(10, 'elsewhere', p_park => 'pac-other');
select pg_temp.mk(11, 'reopen');
select pg_temp.mk(12, 'missing');
select pg_temp.mk(13, 'dismissed');
-- A link of 490 characters: with it the note would run past 500.
select pg_temp.mk(14, 'longlink', p_url => 'https://www.nps.gov/zzyc/' || repeat('a', 465));
update park_course_nps_alerts set review_status = 'dismissed', reviewed_at = now() where alert_id = 'A-dismissed';
update park_course_nps_alerts set review_status = 'reviewed', reviewed_at = now() where alert_id = 'A-reviewed';
update park_course_nps_alerts set gone_at = now() where alert_id = 'A-gone';
update park_course_nps_alerts set missing_since = now(), missing_reads = 1 where alert_id = 'A-missing';

-- Every pair, as a sweep whose rule passed them all would send them, and one
-- for an alert that was never recorded.
create temp table t_pairs as
  select coalesce(jsonb_agg(jsonb_build_object('course_id', a.park_course_id, 'alert_id', a.alert_id)), '[]'::jsonb)
         || jsonb_build_array(jsonb_build_object('course_id', pg_temp.course_id(1), 'alert_id', 'A-never')) as pairs
    from park_course_nps_alerts a where a.alert_id like 'A-%'
     and a.park_course_id in (select id from park_courses where slug like 'pac-%');
grant select on t_pairs to service_role;
create temp table t_result (n int, closed int, would_close int);
grant insert on t_result to service_role;

-- ── The flag, the grants ────────────────────────────────────────────────────

select is((select enabled from private.feature_flags where name = 'park_course_alert_close'), false,
  'closing is seeded off');
select ok(not has_function_privilege('authenticated', 'public.close_park_courses_for_alerts(uuid, jsonb)', 'execute'),
  'authenticated cannot close a course for an alert');
select ok(not has_function_privilege('anon', 'public.close_park_courses_for_alerts(uuid, jsonb)', 'execute'),
  'anon cannot close a course for an alert');
select ok(has_function_privilege('service_role', 'public.close_park_courses_for_alerts(uuid, jsonb)', 'execute'),
  'the sweep can');

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"d3254000-0000-0000-0000-000000000002","role":"authenticated"}';
select throws_ok(
  $$select * from close_park_courses_for_alerts('d3254222-0000-0000-0000-000000000001', '[]')$$,
  '42501', null, 'an admin signed in is refused too: only the sweep calls it');
reset role;
select pg_temp.act_as_admin(false);

set local role service_role;
select throws_ok(
  $$select * from close_park_courses_for_alerts('d3254222-0000-0000-0000-000000000001', '{}')$$,
  '22023', null, 'closures that are not a list are refused');
select throws_ok(
  $$select * from close_park_courses_for_alerts(gen_random_uuid(), '[]')$$,
  '22023', null, 'an unknown park is refused');

-- ── Flag off: recorded, not done ────────────────────────────────────────────

insert into t_result select 1, * from close_park_courses_for_alerts('d3254222-0000-0000-0000-000000000001', (select pairs from t_pairs));
reset role;

select is((select (closed, would_close)::text from t_result where n = 1), '(0,4)',
  'with the flag off nothing closes and four would have');
select is(pg_temp.statuses(),
  'plain:open,linked:open,named:open,caution:open,unclear:open,reviewed:open,gone:open,seasonal:seasonal,shut:closed,'
  || 'elsewhere:open,reopen:open,missing:open,dismissed:open,longlink:open',
  'every course stands as it did');
select is(
  (select string_agg(alert_id, ',' order by alert_id) from park_course_nps_alerts
    where alert_id like 'A-%' and close_ready_at is not null),
  'A-linked,A-longlink,A-plain,A-reopen',
  'the would-be closures are recorded: a whole trail, a Park Closure, listed, unreviewed, on an open course of this park');
select is(
  (select string_agg(distinct review_status, ',') from park_course_nps_alerts where alert_id in ('A-linked', 'A-longlink', 'A-plain', 'A-reopen')),
  'pending', 'and they stay in the review queue');
select is(
  (select count(s.id)::int + count(c.id)::int
     from park_courses pc
     left join park_course_status_actions s on s.park_course_id = pc.id
     left join park_course_alert_closures c on c.park_course_id = pc.id
    where pc.slug like 'pac-%'),
  0, 'the status history and the closures say nothing');

select pg_temp.act_as_admin(true);
select is(
  (select (admin_park_alert_activity(30) ->> 'close_enabled')
          || ':' || string_agg(x ->> 'course_slug' || '=' || (x ->> 'matched_trail')
                               || '=' || ((x ->> 'alert_title') is not null)::text, ',' order by x ->> 'course_slug')
     from jsonb_array_elements(admin_park_alert_activity(30) -> 'would_close') x where x ->> 'park_slug' = 'pac-main'),
  'false:pac-linked=Limberlost Trail=true,pac-longlink=Limberlost Trail=true,pac-plain=Limberlost Trail=true,'
  || 'pac-reopen=Limberlost Trail=true',
  'the activity page lists each would-be closure with its alert, its course and the trail, and says closing is off');
select is(
  (select count(*)::int from jsonb_array_elements(admin_park_alert_activity(1) -> 'would_close') x
    where x ->> 'park_slug' = 'pac-main'),
  4, 'a flag stamped today is in the shortest period');
select pg_temp.act_as_admin(false);

-- ── Flag on ─────────────────────────────────────────────────────────────────

update private.feature_flags set enabled = true where name = 'park_course_alert_close';
set local role service_role;
insert into t_result select 2, * from close_park_courses_for_alerts('d3254222-0000-0000-0000-000000000001', (select pairs from t_pairs));
reset role;

select is((select (closed, would_close)::text from t_result where n = 2), '(4,0)', 'with the flag on all four close');
select is(pg_temp.statuses(),
  'plain:closed,linked:closed,named:open,caution:open,unclear:open,reviewed:open,gone:open,seasonal:seasonal,shut:closed,'
  || 'elsewhere:open,reopen:closed,missing:open,dismissed:open,longlink:closed',
  'and no other: not a named course, a Caution, part of a trail, a reviewed, dismissed, gone or missing alert, a seasonal course or another park''s');
select is(
  (select status_note from park_courses where slug = 'pac-plain'),
  'Closed: the National Park Service lists the Limberlost Trail as closed. Source: National Park Service, '
  || 'https://www.nps.gov/zzyc/planyourvisit/conditions.htm',
  'the note says what is closed in our words and names the source, by the park''s conditions page when the alert has no link');
select is(
  (select status_note from park_courses where slug = 'pac-linked'),
  'Closed: the National Park Service lists the Limberlost Trail as closed. Source: National Park Service, '
  || 'https://www.nps.gov/zzyc/learn/news/limberlost.htm',
  'and by the alert''s own link when it has one');
select is(
  (select pc.status_note || ' ' || char_length(a.url) from park_courses pc join park_course_nps_alerts a on a.park_course_id = pc.id
    where pc.slug = 'pac-longlink'),
  'Closed: the National Park Service lists the Limberlost Trail as closed. Source: National Park Service, '
  || 'https://www.nps.gov/zzyc/planyourvisit/conditions.htm 490',
  'a link too long to fit whole gives way to the park''s conditions page, never a cut address');
select is(
  (select a.review_status || ':' || (a.close_ready_at is null)::text || ':' || pc.status
     from park_course_nps_alerts a join park_courses pc on pc.id = a.park_course_id where a.alert_id = 'A-dismissed'),
  'dismissed:true:open', 'a flag an admin dismissed before the sweep stays dismissed, and its course open');
select is(
  (select bool_or(pc.status_note like '%' || a.title || '%' or pc.status_note like '%' || a.matched_text || '%')
     from park_courses pc join park_course_nps_alerts a on a.park_course_id = pc.id
    where pc.slug in ('pac-plain', 'pac-linked', 'pac-reopen', 'pac-longlink')),
  false, 'the note never carries the alert''s own words');
select is(
  (select string_agg(s.action || ':' || s.status_before || ':' || s.reports_resolved || ':' || (s.actor_id is null)::text
                     || ':' || (s.note = pc.status_note)::text, ',')
     from park_course_status_actions s join park_courses pc on pc.id = s.park_course_id
    where pc.slug = 'pac-plain'),
  'close:open:0:true:true', 'the closure is logged once, with no actor and the same note');
select is(
  (select (c.flag_id = a.id)::text || ':' || (c.close_action_id = s.id)::text || ':' || (c.reopens_on is null)::text
     from park_course_alert_closures c
     join park_courses pc on pc.id = c.park_course_id
     join park_course_nps_alerts a on a.park_course_id = pc.id
     join park_course_status_actions s on s.park_course_id = pc.id
    where pc.slug = 'pac-plain'),
  'true:true:true', 'and tied to its alert, with no reopening day');
select is(
  (select review_status || ':' || (reviewed_by is null)::text || ':' || (reviewed_at is not null)::text
          || ':' || (close_ready_at is not null)::text
     from park_course_nps_alerts where alert_id = 'A-plain'),
  'reviewed:true:true:true', 'the flag leaves the queue, reviewed by nobody');
select is(
  (select string_agg(alert_id || ':' || review_status, ',' order by alert_id) from park_course_nps_alerts
    where alert_id in ('A-caution', 'A-named', 'A-unclear')),
  'A-caution:pending,A-named:pending,A-unclear:pending', 'every other flag still waits for a person');

set local role service_role;
select is(
  (select string_agg(c ->> 'name', ',' order by c ->> 'name')
     from park_alert_watch_targets() w, jsonb_array_elements(w.courses) c where w.nps_park_code = 'zzyc'),
  'PAC linked,PAC longlink,PAC plain,PAC reopen', 'the closed courses stay in the sweep, so the alert ending is seen');

-- ── A second sweep, and an admin's word ─────────────────────────────────────

insert into t_result select 3, * from close_park_courses_for_alerts('d3254222-0000-0000-0000-000000000001', (select pairs from t_pairs));
reset role;
select is((select (closed, would_close)::text from t_result where n = 3), '(0,0)', 'a second sweep closes nothing more');
select is(
  (select count(*)::int from park_course_status_actions s join park_courses pc on pc.id = s.park_course_id
    where pc.slug like 'pac-%'),
  4, 'and logs nothing more');

select pg_temp.act_as_admin(true);
select public.admin_set_park_course_status(pg_temp.course_id(1), 'open', null);
select pg_temp.act_as_admin(false);
-- The alert's text changes, which sends its flag back to review.
update park_course_nps_alerts set review_status = 'pending', reviewed_at = null where alert_id = 'A-plain';
set local role service_role;
insert into t_result select 4, * from close_park_courses_for_alerts('d3254222-0000-0000-0000-000000000001', (select pairs from t_pairs));
reset role;
select is(
  (select (r.closed, r.would_close)::text || ':' || pc.status from t_result r, park_courses pc
    where r.n = 4 and pc.slug = 'pac-plain'),
  '(0,0):open', 'a course an admin reopened is never closed again for the same alert');

-- ── The alert ends ──────────────────────────────────────────────────────────

update private.feature_flags set enabled = true where name = 'park_course_alert_reopen';
update park_course_nps_alerts set missing_since = now() - interval '4 days', missing_reads = 3 where alert_id = 'A-reopen';
create temp table t_settled (reopened int, would_reopen int);
grant insert on t_settled to service_role;
set local role service_role;
insert into t_settled select * from settle_park_alert_closures(
  'd3254222-0000-0000-0000-000000000001',
  array['A-plain', 'A-linked', 'A-named', 'A-caution', 'A-unclear', 'A-reviewed', 'A-gone', 'A-seasonal', 'A-shut', 'A-dismissed', 'A-longlink'],
  true, '[]');
reset role;
select is((select (reopened, would_reopen)::text from t_settled), '(1,0)', 'a course closed this way reopens when its alert is over');
select is(
  (select pc.status || ':' || coalesce(pc.status_note, '-') from park_courses pc where pc.slug = 'pac-reopen'),
  'open:-', 'open again, the note gone');
select is(
  (select string_agg(s.action || ':' || (s.actor_id is null)::text, ',' order by s.id)
     from park_course_status_actions s join park_courses pc on pc.id = s.park_course_id where pc.slug = 'pac-reopen'),
  'close:true,reopen:true', 'both changes logged with no actor');
select is(pg_temp.statuses(),
  'plain:open,linked:closed,named:open,caution:open,unclear:open,reviewed:open,gone:open,seasonal:seasonal,shut:closed,'
  || 'elsewhere:open,reopen:open,missing:open,dismissed:open,longlink:closed',
  'a course whose alert is still listed stays closed');

set local role service_role;
insert into t_result select 5, * from close_park_courses_for_alerts('d3254222-0000-0000-0000-000000000001', (select pairs from t_pairs));
reset role;
select is((select (closed, would_close)::text from t_result where n = 5), '(0,0)',
  'and an alert that ended does not close its course again');

-- ── The admin view ──────────────────────────────────────────────────────────

select pg_temp.act_as_admin(true);
select is(
  (select string_agg(x ->> 'course_slug' || ':' || (x ->> 'source') || ':' || (x ->> 'action'), ','
                     order by x ->> 'course_slug', x ->> 'action')
     from jsonb_array_elements(admin_park_alert_activity(30) -> 'changes') x where x ->> 'park_slug' = 'pac-main'),
  'pac-linked:alert:close,pac-longlink:alert:close,pac-plain:alert:close,pac-reopen:alert:close,pac-reopen:alert:reopen',
  'the activity page lists each closure and reopening with the alert as its source');
select is(
  (select (admin_park_alert_activity(30) ->> 'close_enabled') || ':' || count(*)
     from jsonb_array_elements(admin_park_alert_activity(30) -> 'would_close') x where x ->> 'park_slug' = 'pac-main'),
  'true:0', 'a flag that closed its course is no longer a would-be closure, and closing reads as on');
select pg_temp.act_as_admin(false);

select * from finish();
rollback;
