-- Pins the moderation path of a posted group run end to end (issue #1623,
-- decisions § 2982 and § 2976, docs/features/clubless_group_runs.md § Hide),
-- across the three pieces that were each pinned alone: submit_report's event
-- arm (20280204100000), admin_hide_target (20280214100004) and the events
-- select policy (20270328_001).
--
--   * report: a stranger reports a posted run through submit_report('event')
--     and the report copies nothing of the public meeting point; the host
--     cannot report their own run;
--   * hide: once a moderator hides the run, a stranger reads neither its
--     events row nor its meeting point, signed in or out, and a report on it
--     answers "not found" like an unknown id; the host still reads both, so
--     the hide stays a shadow hide;
--   * limit: a hidden run does not count toward the 3 live runs, a live one
--     does;
--   * unhide puts the row and the point back;
--   * flag off: a run already posted stays readable by its id.
--
-- Everything sits in the Southern Ocean (-63, -152), away from the
-- clubless_group_runs suite's (-61, -150) and the pace suite's (-62, -151).

begin;
select plan(19);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at) values
  ('c1e56000-0000-0000-0000-000000000001', 'authenticated', 'authenticated', 'host@cgrm.local', '', now(), now()),
  ('c1e56000-0000-0000-0000-000000000002', 'authenticated', 'authenticated', 'stranger@cgrm.local', '', now(), now()),
  ('c1e56000-0000-0000-0000-000000000003', 'authenticated', 'authenticated', 'late@cgrm.local', '', now(), now()),
  ('c1e56000-0000-0000-0000-00000000000a', 'authenticated', 'authenticated', 'admin@cgrm.local', '', now(), now())
on conflict (id) do nothing;

insert into user_profiles (id, display_name) values
  ('c1e56000-0000-0000-0000-000000000001', 'Robin Host'),
  ('c1e56000-0000-0000-0000-000000000002', 'Sky Stranger'),
  ('c1e56000-0000-0000-0000-000000000003', 'Lee Late'),
  ('c1e56000-0000-0000-0000-00000000000a', 'Mo Moderator')
on conflict (id) do update set display_name = excluded.display_name;

insert into app_admins (user_id) values ('c1e56000-0000-0000-0000-00000000000a')
on conflict do nothing;

insert into private.feature_flags (name, enabled) values ('clubless_group_runs', true)
on conflict (name) do update set enabled = true;

create temporary table cgrm (k text primary key, id uuid);
grant all on cgrm to anon, authenticated, service_role;

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"c1e56000-0000-0000-0000-000000000001","role":"authenticated"}';
insert into cgrm (k, id)
select 'run', post_group_run('Harbour wall run', 'SA', '08:00', 'weekly', 'UTC',
                             'Harbour wall steps', -63.00, -152.00, true);

-- ── Report ────────────────────────────────────────────────────────────────

select throws_ok(
  format($$ select submit_report('event', %L, 'spam', null) $$, (select id from cgrm where k = 'run')),
  '22023', 'submit_report: cannot report your own event',
  'the host cannot report their own posted run');

set local "request.jwt.claims" = '{"sub":"c1e56000-0000-0000-0000-000000000002","role":"authenticated"}';
select is(
  (select count(*)::int from events where id = (select id from cgrm where k = 'run')),
  1, 'a stranger reads a posted run''s event row');
select lives_ok(
  format($$ select submit_report('event', %L, 'spam', 'not a real run') $$, (select id from cgrm where k = 'run')),
  'a stranger reports a posted run through the event report path');
reset role;

select is(
  (select r.status = 'pending'
          and r.snapshot_body is null
          and to_jsonb(r)::text not like '%Harbour wall%'
     from reports r
    where r.target_kind = 'event' and r.target_id = (select id from cgrm where k = 'run')),
  true,
  'the report copies nothing of the run, the meeting place included');

-- ── Hide ──────────────────────────────────────────────────────────────────

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"c1e56000-0000-0000-0000-00000000000a","role":"authenticated"}';
select is(admin_hide_target('event', (select id from cgrm where k = 'run')), true,
  'a moderator hides the reported run');

set local "request.jwt.claims" = '{"sub":"c1e56000-0000-0000-0000-000000000002","role":"authenticated"}';
select is(
  (select count(*)::int from events where id = (select id from cgrm where k = 'run')),
  0, 'a hidden run''s event row is not readable by a stranger');
select is(
  (select count(*)::int from get_event_meet_point((select id from cgrm where k = 'run'))),
  0, 'a hidden run''s meeting point is not readable by a stranger');

set local "request.jwt.claims" = '{"sub":"c1e56000-0000-0000-0000-000000000003","role":"authenticated"}';
select throws_ok(
  format($$ select submit_report('event', %L, 'spam', null) $$, (select id from cgrm where k = 'run')),
  '02000', null,
  'a hidden run is not found for a new reporter, like an unknown id');
reset role;

set local role anon;
set local "request.jwt.claims" = '{"role":"anon"}';
select is(
  (select count(*)::int from get_event_meet_point((select id from cgrm where k = 'run'))),
  0, 'a hidden run''s meeting point is not readable signed out');
reset role;

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"c1e56000-0000-0000-0000-000000000001","role":"authenticated"}';
select is(
  (select count(*)::int from events where id = (select id from cgrm where k = 'run')),
  1, 'the host still reads their hidden run');
select is(
  (select count(*)::int from get_event_meet_point((select id from cgrm where k = 'run'))),
  1, 'the host still reads their hidden run''s meeting point');

-- ── Limit: 3 live runs, a hidden one not counted ──────────────────────────

-- Each post is read back from the rows it stored, not taken on its not
-- raising: a refused post aborts the suite here.
insert into cgrm (k, id)
select 'second', post_group_run('Second run', 'SU', '08:00', 'weekly', 'UTC', 'Harbour wall steps', -63.00, -152.01, true);
insert into cgrm (k, id)
select 'third', post_group_run('Third run', 'MO', '08:00', 'weekly', 'UTC', 'Harbour wall steps', -63.00, -152.02, true);
insert into cgrm (k, id)
select 'fourth', post_group_run('Fourth run', 'TU', '08:00', 'weekly', 'UTC', 'Harbour wall steps', -63.00, -152.03, true);
reset role;

select results_eq(
  $$ select g.k, e.title, e.recurrence_byday, e.is_public, c.kind, c.shadow_hidden
       from cgrm g
       join events e on e.id = g.id
       join clubs c on c.id = e.club_id
      where g.k in ('second', 'third', 'fourth')
      order by e.title $$,
  $$ values ('fourth'::text, 'Fourth run'::text, array['TU']::text[], true, 'host'::text, false),
            ('second'::text, 'Second run'::text, array['SU']::text[], true, 'host'::text, false),
            ('third'::text,  'Third run'::text,  array['MO']::text[], true, 'host'::text, false) $$,
  'with one run hidden the host posts three more, each stored as a live public run in its own host club');
select results_eq(
  $$ select c.shadow_hidden, count(*)::int
       from clubs c
      where c.owner_id = 'c1e56000-0000-0000-0000-000000000001' and c.kind = 'host'
      group by c.shadow_hidden order by c.shadow_hidden $$,
  $$ values (false, 3), (true, 1) $$,
  'the host holds three live runs beside the hidden one: the hidden run does not count toward the limit');

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"c1e56000-0000-0000-0000-000000000001","role":"authenticated"}';
select throws_ok(
  $$ select post_group_run('Fifth run', 'WE', '08:00', 'weekly', 'UTC', 'Harbour wall steps', -63.00, -152.04, true) $$,
  'P0001', 'group_run_limit_reached', 'a fourth live run is refused');

-- ── Unhide ────────────────────────────────────────────────────────────────

set local "request.jwt.claims" = '{"sub":"c1e56000-0000-0000-0000-00000000000a","role":"authenticated"}';
select is(admin_unhide_target('event', (select id from cgrm where k = 'run')), true,
  'a moderator puts the run back');

set local "request.jwt.claims" = '{"sub":"c1e56000-0000-0000-0000-000000000003","role":"authenticated"}';
select is(
  (select count(*)::int from events where id = (select id from cgrm where k = 'run')),
  1, 'an unhidden run is readable by a stranger again');
select is(
  (select count(*)::int from get_event_meet_point((select id from cgrm where k = 'run'))),
  1, 'and so is its meeting point');
reset role;

-- ── Flag off: a run already posted stays reachable by its id ──────────────

update private.feature_flags set enabled = false where name = 'clubless_group_runs';
set local role authenticated;
set local "request.jwt.claims" = '{"sub":"c1e56000-0000-0000-0000-000000000003","role":"authenticated"}';
select is(
  (select count(*)::int from events where id = (select id from cgrm where k = 'run')),
  1, 'with the flag off a run already posted is still readable by its id');
select is(
  (select count(*)::int from happening_near(-63.00, -152.00) where id = (select id from cgrm where k = 'run')),
  0, 'and is out of Near you');
reset role;

select * from finish();
rollback;
