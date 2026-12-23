-- Pins 20280410140000 (issue #1647, decisions § 3207): a course closed for an
-- NPS alert reopens when the alert is over, and only then.
--
-- "Over" is three days and three complete reads off the feed, or the recorded
-- reopening day on the park's own calendar. That day is dropped once the
-- alert's text changes, whether or not it still names the course, until an
-- admin gives a new one. A failed, partial or empty read
-- never counts, and a listed alert starts the count again. Each reason to stay
-- closed holds the course by itself: another standing alert, a season (stored,
-- due, or set by hand), a later closure by an admin or by the failing-runs
-- sweep, a report open now or when it closed, and a closure no alert made.
-- With the flag off nothing reopens and the would-be reopening is recorded.
-- A reopening is logged with no actor and the alert as its reason.

begin;
select plan(63);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values
  ('d3207000-0000-0000-0000-000000000001', 'authenticated', 'authenticated', 'reopen-runner@pcr.local', '', now(), now()),
  ('d3207000-0000-0000-0000-000000000002', 'authenticated', 'authenticated', 'reopen-admin@pcr.local', '', now(), now());
select tests.confirm_consent();
insert into app_admins (user_id) values ('d3207000-0000-0000-0000-000000000002');

insert into parks (id, slug, name, agency, region_code, country_code, timezone, is_active, nps_park_code)
values
  ('d3207222-0000-0000-0000-000000000001', 'pcr-main', 'PCR Main', 'nps', 'US-VA', 'US', 'America/New_York', true, 'zzza'),
  ('d3207222-0000-0000-0000-000000000002', 'pcr-east', 'PCR East', 'nps', 'US-VA', 'US', 'Pacific/Kiritimati', true, 'zzzb'),
  ('d3207222-0000-0000-0000-000000000003', 'pcr-west', 'PCR West', 'nps', 'US-VA', 'US', 'Pacific/Pago_Pago', true, 'zzzc');

create temp table t_course (slug text primary key, id uuid not null, flag_id bigint not null);

create function pg_temp.act_as_admin(p_on boolean) returns void language sql as $$
  select set_config('request.jwt.claims',
    case when p_on then '{"sub":"d3207000-0000-0000-0000-000000000002","role":"authenticated"}' else '{}' end, true);
$$;

-- One course with one alert naming it.
create function pg_temp.mk(p_slug text, p_park text default 'pcr-main', p_status text default 'open')
returns void language plpgsql as $$
declare
  v_segment uuid := gen_random_uuid();
  v_course uuid;
  v_flag bigint;
  v_lat numeric := 20 + (select count(*) from t_course) * 0.1;
begin
  insert into global_segments (id, name, waypoints, distance_m, is_active)
  values (v_segment, 'PCR ' || p_slug,
          jsonb_build_array(jsonb_build_object('lat', v_lat, 'lng', -78.4),
                            jsonb_build_object('lat', v_lat + 0.004, 'lng', -78.4)), 450, true);
  insert into park_courses (park_id, global_segment_id, slug, course_shape, geometry_source, status)
  values ((select id from parks where slug = p_park), v_segment, p_slug, 'loop', 'nps', p_status)
  returning id into v_course;
  insert into park_course_nps_alerts (park_course_id, alert_id, category, title, match, url)
  values (v_course, 'A-' || p_slug, 'Park Closure', 'Alert ' || p_slug, 'named', 'https://www.nps.gov/zzza/' || p_slug)
  returning id into v_flag;
  insert into t_course values (p_slug, v_course, v_flag);
end;
$$;

create function pg_temp.close(p_slug text, p_reopens_on date default null) returns void language plpgsql as $$
begin
  perform pg_temp.act_as_admin(true);
  perform public.admin_review_park_nps_alert(
    (select flag_id from t_course where slug = p_slug), 'close', 'Closed for ' || p_slug || '.', p_reopens_on);
  perform pg_temp.act_as_admin(false);
end;
$$;

create function pg_temp.missing(p_slug text, p_since interval, p_reads integer) returns void language sql as $$
  update park_course_nps_alerts set missing_since = now() - p_since, missing_reads = p_reads
   where id = (select flag_id from t_course where slug = p_slug);
$$;

create function pg_temp.status(p_slug text) returns text language sql as $$
  select pc.status from park_courses pc join t_course t on t.id = pc.id where t.slug = p_slug;
$$;

create function pg_temp.ready(p_slug text) returns text language sql as $$
  select c.ready_reason from park_course_alert_closures c join t_course t on t.id = c.park_course_id where t.slug = p_slug;
$$;

create function pg_temp.review(p_slug text, p_action text) returns void language plpgsql as $$
begin
  perform pg_temp.act_as_admin(true);
  perform public.admin_review_park_nps_alert((select flag_id from t_course where slug = p_slug), p_action);
  perform pg_temp.act_as_admin(false);
end;
$$;

create function pg_temp.days_pass(p_days integer) returns void language sql as $$
  update park_course_alert_closures set reopens_on = reopens_on - p_days;
$$;

-- One alert as the feed lists it; no title is one the sweep could not read.
create function pg_temp.listed(p_slug text, p_title text) returns jsonb language sql as $$
  select jsonb_build_array(jsonb_build_object('id', 'A-' || p_slug, 'title', p_title, 'description', '', 'category', 'Park Closure'));
$$;

-- What the Edge Function does with one park's complete read: record the
-- alerts that name a course, then settle with all of them.
create function pg_temp.sweep(p_park text, p_alerts jsonb, p_named text[]) returns void language plpgsql as $$
declare
  v_park uuid := (select id from parks where slug = p_park);
  v_seen text[] := array(select x ->> 'id' from jsonb_array_elements(p_alerts) x);
  v_read jsonb := (select coalesce(jsonb_agg(x), '[]') from jsonb_array_elements(p_alerts) x where x ->> 'title' is not null);
begin
  perform public.record_park_nps_alerts(v_park,
    (select coalesce(jsonb_agg(jsonb_build_object('course_id', t.id, 'alert_id', x ->> 'id', 'category', x ->> 'category',
              'title', x ->> 'title', 'description', x ->> 'description', 'url', null, 'match', 'named')), '[]')
       from jsonb_array_elements(v_read) x join t_course t on x ->> 'id' = 'A-' || t.slug
      where t.slug = any (p_named)),
    v_seen);
  perform public.settle_park_alert_closures(v_park, v_seen, true, v_read);
end;
$$;

-- ── The flag, the grants ────────────────────────────────────────────────────

select is((select enabled from private.feature_flags where name = 'park_course_alert_reopen'), false,
  'reopening is seeded off');
select ok(not has_table_privilege('authenticated', 'public.park_course_alert_closures', 'SELECT'),
  'authenticated cannot read the closures');
select ok(not has_table_privilege('anon', 'public.park_course_alert_closures', 'SELECT'), 'anon cannot read the closures');
select ok(not has_function_privilege('authenticated', 'public.settle_park_alert_closures(uuid, text[], boolean, jsonb)', 'execute'),
  'authenticated cannot settle closures');
select ok(not has_function_privilege('authenticated', 'public.park_alert_watch_targets()', 'execute'),
  'authenticated cannot list the watched courses');
select ok(not has_function_privilege('anon', 'public.admin_park_alert_activity(integer)', 'execute'),
  'anon cannot read the activity');
select ok(not has_function_privilege('anon', 'public.admin_park_alert_open_closures()', 'execute'),
  'anon cannot read the open closures');
select ok(not has_function_privilege('anon', 'public.admin_review_park_nps_alert(bigint, text, text, date)', 'execute'),
  'anon cannot review a flag');

-- ── The link ────────────────────────────────────────────────────────────────

select pg_temp.mk('ended');
select pg_temp.close('ended');
select is(
  (select s.action || ':' || s.status_before || ':' || (c.flag_id = t.flag_id)::text
     from park_course_alert_closures c
     join t_course t on t.id = c.park_course_id
     join park_course_status_actions s on s.id = c.close_action_id
    where t.slug = 'ended'),
  'close:open:true', 'closing from an alert ties the closure to it');

select pg_temp.mk('already');
update park_courses set status = 'closed', status_note = 'Bridge out.' where slug = 'already';
select pg_temp.close('already');
select is((select count(*)::int from park_course_alert_closures c join t_course t on t.id = c.park_course_id
            where t.slug = 'already'), 0, 'a course already closed for another reason is not tied to the alert');

select pg_temp.mk('dated');
select pg_temp.act_as_admin(true);
select throws_ok(
  format('select admin_review_park_nps_alert(%s, ''close'', ''Closed.'', %L)',
         (select flag_id from t_course where slug = 'dated'), (now() at time zone 'America/New_York')::date),
  '22023', null, 'a reopening day that is not after today in the park is refused');
select throws_ok(
  format('select admin_review_park_nps_alert(%s, ''dismissed'', null, %L)',
         (select flag_id from t_course where slug = 'dated'), current_date + 30),
  '22023', null, 'only a closure takes a reopening day');
select pg_temp.act_as_admin(false);
select pg_temp.close('dated', current_date + 30);
select is((select reopens_on from park_course_alert_closures c join t_course t on t.id = c.park_course_id
            where t.slug = 'dated'), current_date + 30, 'the reopening day is recorded');

-- ── Every reason to stay closed, the closing alert long gone in each ────────

select pg_temp.mk('second-alert');
select pg_temp.close('second-alert');
insert into park_course_nps_alerts (park_course_id, alert_id, category, title, match)
select id, 'B-second-alert', 'Caution', 'Another alert', 'named' from t_course where slug = 'second-alert';

select pg_temp.mk('second-dismissed');
select pg_temp.close('second-dismissed');
insert into park_course_nps_alerts (park_course_id, alert_id, category, title, match, review_status)
select id, 'B-second-dismissed', 'Caution', 'Not about this course', 'named', 'dismissed'
  from t_course where slug = 'second-dismissed';

select pg_temp.mk('season-stored');
select pg_temp.close('season-stored');
update park_courses set season_open_ended = true where slug = 'season-stored';

select pg_temp.mk('season-due');
select pg_temp.close('season-due');
update park_courses set seasonal_closures = '[{"closed_from": null, "reopens_on": null}]' where slug = 'season-due';

select pg_temp.mk('season-by-hand', p_status => 'seasonal');
select pg_temp.close('season-by-hand');

select pg_temp.mk('admin-again');
select pg_temp.close('admin-again');
select pg_temp.act_as_admin(true);
select admin_set_park_course_status((select id from t_course where slug = 'admin-again'), 'closed', 'Stays closed.');
select pg_temp.act_as_admin(false);

select pg_temp.mk('failing-runs');
select pg_temp.close('failing-runs');
insert into park_course_status_actions (park_course_id, course_slug, actor_id, action, status_before, note)
select id, slug, null, v.action, v.before, v.note
  from t_course, (values (1, 'reopen', 'closed', null),
                         (2, 'close', 'open', 'Closed automatically: most recent runs on this course missed checkpoint 3.'))
                 v (n, action, before, note)
 where slug = 'failing-runs' order by v.n;

select pg_temp.mk('report-now');
select pg_temp.close('report-now');
insert into reports (reporter_id, target_kind, target_id, reason, notes, signed_out)
select null, 'park_course', id, 'other', 'Tree down.', false from t_course where slug = 'report-now';

select pg_temp.mk('report-then');
insert into reports (reporter_id, target_kind, target_id, reason, notes, signed_out)
select null, 'park_course', id, 'other', 'Tree down.', false from t_course where slug = 'report-then';
select pg_temp.close('report-then');

select pg_temp.mk('no-alert');
select pg_temp.act_as_admin(true);
select admin_set_park_course_status((select id from t_course where slug = 'no-alert'), 'closed', 'My decision.');
select pg_temp.act_as_admin(false);

select pg_temp.missing(slug, interval '4 days', 2) from t_course;

select pg_temp.mk('blip-days');
select pg_temp.close('blip-days');
select pg_temp.missing('blip-days', interval '2 days', 9);

select pg_temp.mk('blip-reads');
select pg_temp.close('blip-reads');
select pg_temp.missing('blip-reads', interval '9 days', 0);

select pg_temp.mk('listed');
select pg_temp.close('listed');
select pg_temp.missing('listed', interval '9 days', 9);

-- ── The watch list ──────────────────────────────────────────────────────────

set local role service_role;
select is(
  (select string_agg(c ->> 'name', ',' order by c ->> 'name')
     from park_alert_watch_targets() w, jsonb_array_elements(w.courses) c
    where w.nps_park_code = 'zzza'
      and c ->> 'name' in ('PCR ended', 'PCR no-alert', 'PCR admin-again', 'PCR already')),
  'PCR ended', 'only a course closed for an alert, and not acted on since, stays in the sweep');
select is(
  (select jsonb_typeof(w.courses -> 0 -> 'trail_names') from park_alert_watch_targets() w where w.nps_park_code = 'zzza'),
  'array', 'a watched course carries a list of trail names');

-- ── Reads that prove nothing ────────────────────────────────────────────────

create temp table settled (n int, reopened int, would_reopen int);
insert into settled select 1, * from settle_park_alert_closures('d3207222-0000-0000-0000-000000000001', array[]::text[], false, '[]');
reset role;
select is((select (reopened, would_reopen)::text from settled where n = 1), '(0,0)', 'an incomplete read settles nothing');
select is((select missing_reads from park_course_nps_alerts where alert_id = 'A-ended'), 2,
  'and does not count toward the alert being over');
select is((select count(*)::int from park_course_alert_closures where ready_at is not null), 0,
  'and records no would-be reopening');
set local role service_role;
select throws_ok(
  $$select * from settle_park_alert_closures('d3207222-0000-0000-0000-000000000001', null, true, '[]')$$,
  '22023', null, 'a read with no list of seen alerts is refused');
select throws_ok(
  $$select * from settle_park_alert_closures(gen_random_uuid(), array[]::text[], true, '[]')$$,
  '22023', null, 'an unknown park is refused');

-- ── Flag off: recorded, not done ────────────────────────────────────────────

insert into settled select 2, *
  from settle_park_alert_closures('d3207222-0000-0000-0000-000000000001', array['A-listed', 'B-second-alert'], true, '[]');
reset role;
select is((select (reopened, would_reopen)::text from settled where n = 2), '(0,3)',
  'with the flag off nothing reopens and three would have');
select is(pg_temp.status('ended'), 'closed', 'the course stays closed');
select is(pg_temp.ready('ended'), 'alert_ended', 'the would-be reopening is recorded with its reason');
select is((select count(*)::int from park_course_status_actions s join t_course t on t.id = s.park_course_id
            where t.slug = 'ended'), 1, 'and the status history says nothing');
select is((select (missing_since is null)::text || ':' || missing_reads from park_course_nps_alerts where alert_id = 'A-listed'),
  'true:0', 'an alert back on the feed starts its count again');

select pg_temp.act_as_admin(true);
select is(
  (select string_agg(x ->> 'course_slug' || ':' || (x ->> 'reason'), ',' order by x ->> 'course_slug')
     from jsonb_array_elements(admin_park_alert_activity(30) -> 'held') x where x ->> 'park_slug' = 'pcr-main'),
  'dated:alert_ended,ended:alert_ended,second-dismissed:alert_ended', 'an admin sees what would have reopened');
select pg_temp.act_as_admin(false);

-- ── Flag on ─────────────────────────────────────────────────────────────────

update private.feature_flags set enabled = true where name = 'park_course_alert_reopen';
set local role service_role;
insert into settled select 3, *
  from settle_park_alert_closures('d3207222-0000-0000-0000-000000000001', array['A-listed', 'B-second-alert'], true, '[]');
reset role;

select is((select (reopened, would_reopen)::text from settled where n = 3), '(3,0)', 'with the flag on all three reopen');
select is(
  (select pc.status || ':' || coalesce(pc.status_note, '-') from park_courses pc where pc.slug = 'ended'),
  'open:-', 'an ended alert reopens its course and clears the note');
select is(
  (select s.action || ':' || coalesce(s.actor_id::text, 'nobody') || ':' || s.status_before || ':' || s.note
     from park_course_status_actions s
     join park_course_alert_closures c on c.reopen_action_id = s.id
     join t_course t on t.id = c.park_course_id where t.slug = 'ended'),
  'reopen:nobody:closed:NPS alert ended: Alert ended', 'the reopening is logged with no actor and the alert as its reason');
select is(pg_temp.status('second-dismissed'), 'open', 'a second alert an admin dismissed does not hold the course');

select is(pg_temp.status('second-alert'), 'closed', 'a second standing alert holds the course');
select is(pg_temp.status('season-stored'), 'closed', 'a season holds the course');
select is(pg_temp.status('season-due'), 'closed', 'a season the hourly sync has not stored yet holds the course');
select is(pg_temp.status('season-by-hand'), 'closed', 'a course an operator had marked seasonal is not opened');
select is(pg_temp.status('admin-again'), 'closed', 'an admin''s later closure holds');
select is(pg_temp.status('failing-runs'), 'closed', 'a later failing-runs closure holds');
select is(pg_temp.status('report-now'), 'closed', 'a waiting report holds the course');
select is(pg_temp.status('report-then'), 'closed', 'a report open when the course closed holds it');
select is(pg_temp.status('no-alert') || pg_temp.status('already'), 'closedclosed', 'a closure no alert made is never touched');
select is(pg_temp.status('blip-days'), 'closed', 'two days off the feed is not long enough');
select is(pg_temp.status('blip-reads'), 'closed', 'two reads off the feed are not enough');
select is(pg_temp.status('listed') || pg_temp.status('dated'), 'closedopen',
  'an alert still listed holds, and one that ended before its date does not wait for it');

-- ── The end date, on the park's own calendar ────────────────────────────────
-- Kiritimati (UTC+14) and Pago Pago (UTC-11) never share a calendar day, so
-- Kiritimati's today has come there and not yet in Pago Pago. Both alerts are
-- still listed.

select pg_temp.mk('east', 'pcr-east');
select pg_temp.mk('west', 'pcr-west');
select pg_temp.close(slug, current_date + 30) from t_course where slug in ('east', 'west');
update park_course_alert_closures c set reopens_on = (now() at time zone 'Pacific/Kiritimati')::date
  from t_course t where t.id = c.park_course_id and t.slug in ('east', 'west');
select pg_temp.sweep('pcr-east', pg_temp.listed('east', 'Alert east'), array['east']);
select pg_temp.sweep('pcr-west', pg_temp.listed('west', 'Alert west'), array['west']);
select is(pg_temp.status('east') || ':' || pg_temp.ready('east'), 'open:end_date',
  'the reopening day has come in the park, so the course opens');
select is(pg_temp.status('west'), 'closed', 'it has not come in a park a day behind');

-- ── An alert whose text changes after the day was recorded ──────────────────
-- Through the sweep's own two calls and the admin's review. The clock cannot
-- move inside a transaction, so `days_pass` moves the recorded day instead.

insert into parks (id, slug, name, agency, region_code, country_code, timezone, is_active, nps_park_code)
values ('d3207222-0000-0000-0000-000000000004', 'pcr-edits', 'PCR Edits', 'nps', 'US-VA', 'US', 'America/New_York', true, 'zzzd');
select pg_temp.mk(v, 'pcr-edits') from unnest(array['edit-none', 'edit-dismissed', 'edit-new-day', 'edit-unnamed', 'edit-unread']) v;
select pg_temp.close(slug, current_date + 30) from t_course where slug like 'edit-%';

create function pg_temp.sweep_edits(p_unread boolean default false) returns void language sql as $$
  select pg_temp.sweep('pcr-edits',
    (select jsonb_agg(x) from (
       select jsonb_array_elements(pg_temp.listed(v, 'Alert ' || v || ' until July 15')) x
         from unnest(array['edit-none', 'edit-dismissed', 'edit-new-day']) v
       union all select jsonb_array_elements(pg_temp.listed('edit-unnamed', 'A trail is closed until July 15'))
       union all select jsonb_array_elements(pg_temp.listed('edit-unread', case when not p_unread then 'Alert edit-unread' end))) t),
    -- `edit-unnamed` no longer names its course, so the matcher sends no flag.
    array['edit-none', 'edit-dismissed', 'edit-new-day', 'edit-unread']);
$$;

select pg_temp.sweep_edits();
select is(
  (select string_agg(t.slug, ',' order by t.slug) from park_course_nps_alerts a join t_course t on t.flag_id = a.id
    where a.review_status = 'pending' and t.slug like 'edit-%'),
  'edit-dismissed,edit-new-day,edit-none,edit-unnamed',
  'every changed alert goes back to review, the one that no longer names its course too');
select is(
  (select a.title from park_course_nps_alerts a where a.alert_id = 'A-edit-unnamed'),
  'A trail is closed until July 15', 'and the admin reads its new text');
select is(
  (select string_agg(t.slug, ',') from park_course_alert_closures c join t_course t on t.id = c.park_course_id
    where t.slug like 'edit-%' and c.reopens_on is not null),
  'edit-unread', 'the day read from the old text is gone, and an unchanged alert keeps its own');

select pg_temp.review('edit-none', 'reviewed');
select pg_temp.review('edit-dismissed', 'dismissed');
select pg_temp.review('edit-unnamed', 'reviewed');
select pg_temp.act_as_admin(true);
select throws_ok(
  format('select admin_review_park_nps_alert(%s, ''reviewed'', null, %L)',
         (select flag_id from t_course where slug = 'edit-new-day'), (now() at time zone 'America/New_York')::date),
  '22023', null, 'a new day that is not after today in the park is refused');
select throws_ok(
  format('select admin_review_park_nps_alert(%s, ''reviewed'', null, %L)',
         (select flag_id from t_course where slug = 'no-alert'), current_date + 60),
  '22023', null, 'a day for a course not closed for this alert is refused');
select is(
  admin_review_park_nps_alert((select flag_id from t_course where slug = 'edit-new-day'), 'reviewed', null, current_date + 60),
  1, 'an admin who reviews the change gives the new day');
select is(
  (select string_agg(t.slug || ':' || coalesce((o.reopens_on - current_date)::text, '-'), ',' order by t.slug)
     from admin_park_alert_open_closures() o join t_course t on t.flag_id = o.flag_id
    where t.slug like 'edit-%' or t.slug in ('east', 'no-alert', 'admin-again')),
  'edit-dismissed:-,edit-new-day:60,edit-none:-,edit-unnamed:-,edit-unread:30',
  'an admin reads which closures still wait on their alert, and until when');
select pg_temp.act_as_admin(false);

select pg_temp.days_pass(40);
select pg_temp.sweep_edits(p_unread => true);
select is(pg_temp.status('edit-none'), 'closed', 'a changed alert reviewed with no new day: the old day opens nothing');
select is(pg_temp.status('edit-dismissed'), 'closed', 'a changed alert dismissed: the old day opens nothing');
select is(pg_temp.status('edit-unnamed'), 'closed',
  'a changed alert that no longer names the course: the old day opens nothing');
select is(pg_temp.status('edit-new-day'), 'closed', 'the new day has not come');
select is(pg_temp.status('edit-unread'), 'closed', 'the day has come but the alert could not be read, so it may have changed');

select pg_temp.sweep_edits();
select is(pg_temp.status('edit-unread'), 'open', 'it is read again, unchanged, and the day counts');
select pg_temp.days_pass(40);
select pg_temp.sweep_edits();
select is(
  (select string_agg(slug || ':' || pg_temp.status(slug), ',' order by slug) from t_course where slug like 'edit-%'),
  'edit-dismissed:closed,edit-new-day:open,edit-none:closed,edit-unnamed:closed,edit-unread:open',
  'the new day opens its course, and no other');

-- ── The admin view ──────────────────────────────────────────────────────────

insert into park_course_nps_alerts (park_course_id, alert_id, category, title, match)
select id, 'W-ended', 'Park Closure', 'The park is closed', 'park_wide' from t_course where slug = 'ended';

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"d3207000-0000-0000-0000-000000000001","role":"authenticated"}';
select throws_ok($$select admin_park_alert_activity(30)$$, '42501', null, 'a runner cannot read the activity');
select throws_ok($$select * from admin_park_alert_open_closures()$$, '42501', null, 'a runner cannot read the open closures');
set local "request.jwt.claims" = '{"sub":"d3207000-0000-0000-0000-000000000002","role":"authenticated"}';
select throws_ok($$select admin_park_alert_activity(0)$$, '22023', null, 'a period of no days is refused');
select is(
  (select string_agg(x ->> 'source' || ':' || (x ->> 'action'), ',' order by x ->> 'source', x ->> 'action')
     from jsonb_array_elements(admin_park_alert_activity(30) -> 'changes') x
    where x ->> 'course_slug' in ('ended', 'failing-runs')),
  'alert:reopen,failing_runs:close,other:reopen',
  'the changes are the ones no person made, each with where it came from');
select is(
  admin_park_alert_activity(30) -> 'outcomes',
  '{"closed": 20, "dismissed": 2, "reviewed": 1, "waiting": 2, "ambiguous": 1}'::jsonb,
  'every flag is counted once, by where it stands');
reset role;

select * from finish();
rollback;
