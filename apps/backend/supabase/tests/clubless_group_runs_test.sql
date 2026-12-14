-- Pins 20280214100000 .. 20280214100008: a public group run posted without a
-- club (issue #1623, decisions § 2982, docs/features/clubless_group_runs.md).
--
--   * posting: works with the flag on and the public-place tick, and builds a
--     host club around one public run at the next weekday and time in the
--     poster's zone; refused for anon, with the flag off, without the tick,
--     on an invalid field and at the limit of 3 live runs;
--   * the host club: a client can neither set nor change clubs.kind, nobody
--     joins it by any path, no second event goes into it, no club feature
--     takes it, and no Strava club is linked to it;
--   * discovery: host clubs are in no club reader (search_clubs,
--     clubs_in_bbox, happening_near's club arm, explore_nearest, the admin
--     supply club count, the activation joined_club count); the run is in the
--     event readers with host_run true while the flag is on, and out of them
--     while it is off;
--   * the meeting point: anyone reads a posted run's, a club event's stays
--     members-only;
--   * moderation: admin_hide_target hides the run's host club (the run leaves
--     happening_near and its point goes private), refuses non-admins and a
--     club event; admin_unhide_target puts it back; the reports queue reads
--     the run as hidden while its host club is (report_target_shadow_hidden),
--     and a club event stays false even when its club is hidden;
--   * deleting the run deletes its host club.
--
-- Everything sits in the Southern Ocean (-61, -150), far from seed data and
-- other suites.

begin;
select plan(68);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at) values
  ('c1e55000-0000-0000-0000-000000000001', 'authenticated', 'authenticated', 'host@cgr.local', '', now(), now()),
  ('c1e55000-0000-0000-0000-000000000002', 'authenticated', 'authenticated', 'stranger@cgr.local', '', now(), now()),
  ('c1e55000-0000-0000-0000-00000000000a', 'authenticated', 'authenticated', 'admin@cgr.local', '', now(), now())
on conflict (id) do nothing;

insert into user_profiles (id, display_name) values
  ('c1e55000-0000-0000-0000-000000000001', 'Pat Host'),
  ('c1e55000-0000-0000-0000-000000000002', 'Sam Stranger'),
  ('c1e55000-0000-0000-0000-00000000000a', 'Ada Admin')
on conflict (id) do update set display_name = excluded.display_name;

insert into app_admins (user_id) values ('c1e55000-0000-0000-0000-00000000000a')
on conflict do nothing;

-- A normal club beside the runs, with a members-only meeting point on its event.
insert into clubs (id, owner_id, name, slug, is_public, location_point) values
  ('c1e51111-0000-0000-0000-000000000001', 'c1e55000-0000-0000-0000-00000000000a', 'Ocean Club', 'cgr-ocean-club', true,
   ST_SetSRID(ST_MakePoint(-150.00, -61.02), 4326)::geography);
insert into events (id, club_id, author_id, title, category, starts_at, timezone, is_public, meet_lat, meet_lng) values
  ('c1e52222-0000-0000-0000-000000000001', 'c1e51111-0000-0000-0000-000000000001', 'c1e55000-0000-0000-0000-00000000000a',
   'Ocean club run', 'run', now() + interval '2 days', 'UTC', true, -61.0201, -150.0001);

update private.feature_flags set enabled = true where name = 'clubless_group_runs';
insert into private.feature_flags (name, enabled) values ('clubless_group_runs', true)
on conflict (name) do update set enabled = true;

create temporary table cgr (k text primary key, id uuid);
grant all on cgr to anon, authenticated, service_role;

-- ── Posting ──────────────────────────────────────────────────────────────────

set local role anon;
set local "request.jwt.claims" = '{"role":"anon"}';
select throws_ok(
  $$ select post_group_run('Anon run', 'SA', '08:00', 'weekly', 'America/New_York', 'Pier', -61.0, -150.0, true) $$,
  '42501', null, 'anon cannot post a group run');
reset role;

update private.feature_flags set enabled = false where name = 'clubless_group_runs';
set local role authenticated;
set local "request.jwt.claims" = '{"sub":"c1e55000-0000-0000-0000-000000000001","role":"authenticated"}';
select is(clubless_group_runs_enabled(), false, 'the reader reports the flag off');
select throws_ok(
  $$ select post_group_run('Off run', 'SA', '08:00', 'weekly', 'America/New_York', 'Pier', -61.0, -150.0, true) $$,
  'P0001', 'group_runs_disabled', 'posting is refused while the flag is off');
reset role;
update private.feature_flags set enabled = true where name = 'clubless_group_runs';

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"c1e55000-0000-0000-0000-000000000001","role":"authenticated"}';
select is(clubless_group_runs_enabled(), true, 'the reader reports the flag on');
select throws_ok(
  $$ select post_group_run('No tick', 'SA', '08:00', 'weekly', 'America/New_York', 'Pier', -61.0, -150.0, false) $$,
  'P0001', 'public_place_ack_required', 'posting is refused without the public-place tick');
select throws_ok(
  $$ select post_group_run('Bad cadence', 'SA', '08:00', 'monthly', 'America/New_York', 'Pier', -61.0, -150.0, true) $$,
  '22023', null, 'a cadence outside weekly / biweekly / once is refused');
select throws_ok(
  $$ select post_group_run('Bad day', 'XX', '08:00', 'weekly', 'America/New_York', 'Pier', -61.0, -150.0, true) $$,
  '22023', null, 'a weekday outside MO..SU is refused');
select throws_ok(
  $$ select post_group_run('Off globe', 'SA', '08:00', 'weekly', 'America/New_York', 'Pier', -91.0, -150.0, true) $$,
  '22023', null, 'a pin off the globe is refused');
select throws_ok(
  $$ select post_group_run('Bad zone', 'SA', '08:00', 'weekly', 'Not/AZone', 'Pier', -61.0, -150.0, true) $$,
  '22023', null, 'a zone that is not an IANA name is refused');

insert into cgr (k, id)
select 'run', post_group_run('Saturday pier run', 'SA', '08:00', 'weekly', 'America/New_York',
                             'Pier steps', -61.00, -150.00, true, 8000, 330);
select isnt((select id from cgr where k = 'run'), null, 'posting returns the new event id');
reset role;

insert into cgr (k, id) select 'host', club_id from events where id = (select id from cgr where k = 'run');

select results_eq(
  $$ select c.kind, c.name, c.is_public, c.join_policy, c.location_label, c.owner_id::text,
            round(ST_Y(c.location_point::geometry)::numeric, 2), round(ST_X(c.location_point::geometry)::numeric, 2)
       from clubs c where c.id = (select id from cgr where k = 'host') $$,
  $$ values ('host'::text, 'Pat Host'::text, true, 'invite'::text, 'Pier steps'::text,
             'c1e55000-0000-0000-0000-000000000001'::text, -61.00::numeric, -150.00::numeric) $$,
  'the host club is a public, invite-only host club named for the host, at the meeting point');
select matches((select slug from clubs where id = (select id from cgr where k = 'host')), '^host-[0-9a-f]{12}$',
  'the host club slug is host- plus a random suffix');
select results_eq(
  $$ select e.category, e.is_public, e.recurrence_freq, e.recurrence_byday, e.timezone, e.meet_label,
            e.distance_m, e.pace_target_sec, e.author_id::text
       from events e where e.id = (select id from cgr where k = 'run') $$,
  $$ values ('run'::text, true, 'weekly'::text, array['SA']::text[], 'America/New_York'::text, 'Pier steps'::text,
             8000.00::numeric(10,2), 330.00::numeric(12,2), 'c1e55000-0000-0000-0000-000000000001'::text) $$,
  'the run is a public weekly Saturday run event authored by the host');
select ok(
  (select starts_at > now() and starts_at <= now() + interval '7 days'
          and extract(isodow from starts_at at time zone 'America/New_York') = 6
          and (starts_at at time zone 'America/New_York')::time = '08:00'
     from events where id = (select id from cgr where k = 'run')),
  'the first occurrence is the next Saturday at 08:00 New York time');
select is(
  (select count(*)::int from club_members where club_id = (select id from cgr where k = 'host')),
  1, 'the host is the host club''s only member');

-- 'once' is a one-off; a third run reaches the limit and a fourth is refused.
set local role authenticated;
set local "request.jwt.claims" = '{"sub":"c1e55000-0000-0000-0000-000000000001","role":"authenticated"}';
insert into cgr (k, id)
select 'once', post_group_run('One-off pier run', 'WE', '18:30', 'once', 'UTC', 'Pier steps', -61.00, -150.01, true);
select is((select recurrence_freq from events where id = (select id from cgr where k = 'once')), null,
  'once posts a one-off');
insert into cgr (k, id)
select 'third', post_group_run('Fortnightly run', 'SU', '07:00', 'biweekly', 'UTC', 'Pier steps', -61.00, -150.02, true);
select throws_ok(
  $$ select post_group_run('Fourth run', 'MO', '07:00', 'weekly', 'UTC', 'Pier steps', -61.00, -150.03, true) $$,
  'P0001', 'group_run_limit_reached', 'a fourth live run is refused');

-- ── The host club stays closed ────────────────────────────────────────────

insert into clubs (id, owner_id, name, slug, kind)
values ('c1e51111-0000-0000-0000-000000000002', 'c1e55000-0000-0000-0000-000000000001', 'Sneaky', 'cgr-sneaky', 'host');
update clubs
   set kind = 'club', join_policy = 'open', name = 'Renamed', slug = 'cgr-renamed', is_public = false,
       location_label = 'Elsewhere', description = 'x', avatar_url = 'https://example.com/a.png',
       location_point = ST_SetSRID(ST_MakePoint(-150.50, -61.50), 4326)::geography
 where id = (select id from cgr where k = 'host');
reset role;
select is((select kind from clubs where id = 'c1e51111-0000-0000-0000-000000000002'), 'club',
  'a client cannot create a host club');
select results_eq(
  $$ select kind, join_policy, name, slug like 'host-%', is_public, location_label, description, avatar_url,
            round(ST_Y(location_point::geometry)::numeric, 2)
       from clubs where id = (select id from cgr where k = 'host') $$,
  $$ values ('host'::text, 'invite'::text, 'Pat Host'::text, true, true, 'Pier steps'::text, null::text, null::text,
             -61.00::numeric) $$,
  'the owner cannot change kind or any other column of their host club');

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"c1e55000-0000-0000-0000-000000000001","role":"authenticated"}';
select throws_ok(
  format($$ insert into events (club_id, author_id, title, category, starts_at, timezone)
            values (%L, 'c1e55000-0000-0000-0000-000000000001', 'Second', 'run', now() + interval '1 day', 'UTC') $$,
         (select id from cgr where k = 'host')),
  '42501', 'host_club_one_run', 'a client cannot add a second event to a host club');
select throws_ok(
  format($$ update events set club_id = 'c1e51111-0000-0000-0000-000000000002' where id = %L $$,
         (select id from cgr where k = 'run')),
  '42501', 'host_run_club_fixed', 'a posted run cannot move to another club');
select throws_ok(
  format($$ update events set is_public = false where id = %L $$, (select id from cgr where k = 'run')),
  '42501', 'host_run_public', 'a posted run cannot be made members-only');
select throws_ok(
  format($$ update events set meet_lat = null, meet_lng = null where id = %L $$, (select id from cgr where k = 'run')),
  '22023', 'host_run_meeting_point_required', 'a posted run keeps its meeting point');
reset role;

-- The self-join policy needs an open club; only the server could make a
-- host club open, so the test does.
update clubs set join_policy = 'open' where id = (select id from cgr where k = 'host');
set local role authenticated;
set local "request.jwt.claims" = '{"sub":"c1e55000-0000-0000-0000-000000000002","role":"authenticated"}';
select throws_ok(
  format($$ insert into club_members (club_id, user_id, role, status)
            values (%L, 'c1e55000-0000-0000-0000-000000000002', 'member', 'active') $$,
         (select id from cgr where k = 'host')),
  '42501', 'host_club_not_joinable', 'nobody self-joins a host club, even with its policy set to open');
reset role;

update clubs set invite_token = 'cgr-host-token' where id = (select id from cgr where k = 'host');
set local role authenticated;
set local "request.jwt.claims" = '{"sub":"c1e55000-0000-0000-0000-000000000002","role":"authenticated"}';
select throws_ok(
  $$ select join_club_by_token('cgr-host-token') $$,
  '42501', 'host_club_not_joinable', 'nobody joins a host club by invite token');
reset role;
update clubs set join_policy = 'invite', invite_token = null where id = (select id from cgr where k = 'host');

-- ── Discovery ─────────────────────────────────────────────────────────────

set local role anon;
set local "request.jwt.claims" = '{"role":"anon"}';

select is(
  (select count(*)::int from search_clubs('Pat Host') where id = (select id from cgr where k = 'host')),
  0, 'search_clubs leaves host clubs out');
select is(
  (select count(*)::int from clubs_in_bbox(-150.10, -61.10, -149.90, -60.90) where id = (select id from cgr where k = 'host')),
  0, 'clubs_in_bbox leaves host clubs out');
select is(
  (select count(*)::int from clubs_in_bbox(-150.10, -61.10, -149.90, -60.90) where id = 'c1e51111-0000-0000-0000-000000000001'),
  1, 'clubs_in_bbox still lists the normal club');

create temporary table cgr_near on commit drop as select * from happening_near(-61.00, -150.00);

select is(
  (select count(*)::int from cgr_near where kind = 'club' and id in (select club_id from events where club_id in (
     select c.id from clubs c where c.owner_id = 'c1e55000-0000-0000-0000-000000000001'))),
  0, 'happening_near''s club arm leaves host clubs out');
select results_eq(
  $$ select (details->>'host_run')::boolean, details->>'club_name' from cgr_near
      where kind = 'event' and id = (select id from cgr where k = 'run') $$,
  $$ values (true, 'Pat Host'::text) $$,
  'happening_near lists the posted run as an event with host_run true and the host''s name');
select is(
  (select (details->>'host_run')::boolean from cgr_near where kind = 'event' and id = 'c1e52222-0000-0000-0000-000000000001'),
  false, 'a club event has host_run false');
select is(
  (select host_run from public_events_in_bbox(-150.10, -61.10, -149.90, -60.90) where id = (select id from cgr where k = 'run')),
  true, 'public_events_in_bbox lists the posted run with host_run true');
select is(
  (select host_run from search_public_events('Saturday pier run') where id = (select id from cgr where k = 'run')),
  true, 'search_public_events lists the posted run with host_run true');
select is(
  (select id from explore_nearest(-61.00, -150.00, array['events'])),
  'c1e51111-0000-0000-0000-000000000001'::uuid,
  'explore_nearest''s events arm names the normal club, never a host club, though a host club is nearer');

-- The meeting point: anyone reads a posted run's; a club event's stays members-only.
select results_eq(
  format($$ select round(meet_lat::numeric, 2), round(meet_lng::numeric, 2) from get_event_meet_point(%L) $$,
         (select id from cgr where k = 'run')),
  $$ values (-61.00::numeric, -150.00::numeric) $$,
  'a signed-out reader gets a posted run''s meeting point');
select is(
  (select count(*)::int from get_event_meet_point('c1e52222-0000-0000-0000-000000000001')),
  0, 'a club event''s meeting point stays members-only');
reset role;

update private.feature_flags set enabled = false where name = 'clubless_group_runs';
set local role anon;
set local "request.jwt.claims" = '{"role":"anon"}';
select is(
  (select count(*)::int from happening_near(-61.00, -150.00) where id in (select id from cgr)),
  0, 'with the flag off, happening_near leaves posted runs out');
select is(
  (select count(*)::int from public_events_in_bbox(-150.10, -61.10, -149.90, -60.90) where host_run),
  0, 'with the flag off, public_events_in_bbox leaves posted runs out');
reset role;
update private.feature_flags set enabled = true where name = 'clubless_group_runs';

-- This week's new accounts with an active membership of a club (not a host
-- club) within 7 days of signing up: the host owns only host clubs.
create temporary table cgr_joined as
select count(distinct cm.user_id)::bigint as n
  from club_members cm
  join clubs c on c.id = cm.club_id and c.kind = 'club'
  join auth.users u on u.id = cm.user_id
 where cm.status = 'active'
   and u.created_at >= date_trunc('week', now() at time zone 'UTC') at time zone 'UTC'
   and cm.joined_at >= u.created_at and cm.joined_at < u.created_at + interval '7 days';
grant select on cgr_joined to authenticated;

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"c1e55000-0000-0000-0000-00000000000a","role":"authenticated"}';
select is(
  (select located_public_clubs from admin_near_you_supply()),
  (select count(*) from clubs c where c.is_public and not c.shadow_hidden and c.location_point is not null and c.kind = 'club'),
  'the admin supply club count leaves host clubs out');
select is(
  (select joined_club from admin_new_account_activation_weeks() order by week_start desc limit 1),
  (select n from cgr_joined),
  'activation''s joined_club does not count owning a host club as joining');

-- ── No club feature takes a host club ─────────────────────────────────────
-- A BEFORE trigger runs ahead of the NOT NULL and FK checks, so a row naming
-- only the club is enough to reach the refusal.

reset role;
select throws_ok(format($$ insert into challenges (club_id) values (%L) $$, (select id from cgr where k = 'host')),
  '42501', 'host_club_not_allowed', 'a host club cannot hold a challenge');
select throws_ok(format($$ insert into challenge_participants (team_club_id) values (%L) $$, (select id from cgr where k = 'host')),
  '42501', 'host_club_not_allowed', 'a host club cannot be a challenge team');
select throws_ok(format($$ insert into club_photos (club_id) values (%L) $$, (select id from cgr where k = 'host')),
  '42501', 'host_club_not_allowed', 'a host club has no gallery');
select throws_ok(format($$ insert into club_posts (club_id) values (%L) $$, (select id from cgr where k = 'host')),
  '42501', 'host_club_not_allowed', 'a host club has no feed');
select throws_ok(format($$ insert into gym_routines (club_id) values (%L) $$, (select id from cgr where k = 'host')),
  '42501', 'host_club_not_allowed', 'a host club holds no gym routine template');
select throws_ok(format($$ insert into session_plans (club_id) values (%L) $$, (select id from cgr where k = 'host')),
  '42501', 'host_club_not_allowed', 'a host club holds no session plan');
select throws_ok(format($$ insert into training_plans (club_id) values (%L) $$, (select id from cgr where k = 'host')),
  '42501', 'host_club_not_allowed', 'a host club holds no training plan');
select throws_ok(format($$ insert into routes (club_id) values (%L) $$, (select id from cgr where k = 'host')),
  '42501', 'host_club_not_allowed', 'a host club holds no route');
select throws_ok(format($$ insert into race_listings (organiser_club_id) values (%L) $$, (select id from cgr where k = 'host')),
  '42501', 'host_club_not_allowed', 'a host club cannot organise a race');
select throws_ok(format($$ insert into club_verification_requests (club_id) values (%L) $$, (select id from cgr where k = 'host')),
  '42501', 'host_club_not_allowed', 'a host club cannot request verification');
select throws_ok(format($$ insert into reports (organiser_club_id) values (%L) $$, (select id from cgr where k = 'host')),
  '42501', 'host_club_not_allowed', 'a host club cannot file an organiser dispute');
select throws_ok(format($$ insert into course_alerts (club_id) values (%L) $$, (select id from cgr where k = 'host')),
  '42501', 'host_club_not_allowed', 'a host club cannot post a course alert');

-- Through the RPC the owner would use: the owner passes its own checks once
-- the club has a website, and the request is still refused.
update clubs set website_url = 'https://pier-runners.example' where id = (select id from cgr where k = 'host');
set local role authenticated;
set local "request.jwt.claims" = '{"sub":"c1e55000-0000-0000-0000-000000000001","role":"authenticated"}';
select throws_ok(
  format($$ select submit_club_verification(%L, 'Pier Runners') $$, (select id from cgr where k = 'host')),
  '42501', 'host_club_not_allowed', 'submit_club_verification refuses a host club');

-- set_club_strava_link runs as its owner, so the freeze on a host club's row
-- does not reach it; the strava-clubs Edge Function calls it as service_role
-- for a caller the host club counts as its owner.
reset role;
set local role service_role;
select is(
  set_club_strava_link('c1e55000-0000-0000-0000-000000000001', (select id from cgr where k = 'host'), 987654321),
  'not_club_admin', 'a Strava club cannot be linked to a host club');
reset role;
select is((select strava_club_id from clubs where id = (select id from cgr where k = 'host')), null::bigint,
  'the host club stays unlinked');

-- ── The host edits the run through its event; the pin follows ─────────────

select lives_ok(
  format($$ update events set title = 'Saturday pier run, renamed', meet_label = 'Lighthouse',
                             meet_lat = -61.03, meet_lng = -150.03
             where id = %L $$, (select id from cgr where k = 'run')),
  'the host edits their run through the organiser event path');
reset role;
select results_eq(
  format($$ select e.title, c.location_label, round(ST_Y(c.location_point::geometry)::numeric, 2),
                   round(ST_X(c.location_point::geometry)::numeric, 2)
              from events e join clubs c on c.id = e.club_id where e.id = %L $$, (select id from cgr where k = 'run')),
  $$ values ('Saturday pier run, renamed'::text, 'Lighthouse'::text, -61.03::numeric, -150.03::numeric) $$,
  'the host club''s pin and label follow the event''s meeting point');

-- ── Moderation ────────────────────────────────────────────────────────────

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"c1e55000-0000-0000-0000-000000000002","role":"authenticated"}';
select throws_ok(
  format($$ select admin_hide_target('event', %L) $$, (select id from cgr where k = 'run')),
  '42501', null, 'a non-admin cannot hide a run');

set local "request.jwt.claims" = '{"sub":"c1e55000-0000-0000-0000-00000000000a","role":"authenticated"}';
select throws_ok(
  $$ select admin_hide_target('event', 'c1e52222-0000-0000-0000-000000000001') $$,
  '22023', null, 'a club event is hidden through its club, not as an event');
select is(admin_hide_target('event', (select id from cgr where k = 'run')), true, 'an admin hides a posted run');
reset role;

select is((select shadow_hidden from clubs where id = (select id from cgr where k = 'host')), true,
  'hiding the run shadow-hides its host club');
select is(private.report_target_shadow_hidden('event', (select id from cgr where k = 'run')), true,
  'the reports queue reads a hidden run as hidden');

update clubs set shadow_hidden = true where id = 'c1e51111-0000-0000-0000-000000000001';
select is(private.report_target_shadow_hidden('event', 'c1e52222-0000-0000-0000-000000000001'), false,
  'a club event is moderated through its club and never reads as hidden itself');
update clubs set shadow_hidden = false where id = 'c1e51111-0000-0000-0000-000000000001';

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"c1e55000-0000-0000-0000-000000000002","role":"authenticated"}';
select is(
  (select count(*)::int from happening_near(-61.00, -150.00) where id = (select id from cgr where k = 'run')),
  0, 'a hidden run leaves happening_near');

set local "request.jwt.claims" = '{"sub":"c1e55000-0000-0000-0000-00000000000a","role":"authenticated"}';
select is(admin_unhide_target('event', (select id from cgr where k = 'run')), true, 'an admin puts a hidden run back');
reset role;
select is(private.report_target_shadow_hidden('event', (select id from cgr where k = 'run')), false,
  'the reports queue reads an unhidden run as live');
select is(private.report_target_shadow_hidden('event', gen_random_uuid()), false,
  'an unknown event reads as not hidden');

-- ── Deleting the run ──────────────────────────────────────────────────────

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"c1e55000-0000-0000-0000-000000000001","role":"authenticated"}';
delete from events where id = (select id from cgr where k = 'run');
reset role;
select is(
  (select count(*)::int from clubs where id = (select id from cgr where k = 'host')),
  0, 'deleting the run deletes its host club');

select * from finish();
rollback;
