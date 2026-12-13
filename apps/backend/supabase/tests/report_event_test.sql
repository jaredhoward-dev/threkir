-- Pins 20280203110000 / 20280203110001 (issue #1596): a club event can be
-- reported on its own, by someone who can read it, and the report carries
-- the title to the admin queue.
--
--   1-2.  A signed-in runner reports a public event of a public club; the
--         report snapshots the title, the author and when.
--   3-4.  The admin queue lists it with the event as its page, and the
--         detail carries the snapshot.
--   5.    A member reports a members-only event of their club.
--   6.    A non-member cannot report a members-only event ("not found").
--   7.    Nor an event of a private club.
--   8.    Nor an event of a shadow-hidden club.
--   9.    The author cannot report their own event.
--   10.   An event that does not exist is "not found".
--   11.   An event takes the general reasons only.
--   12.   An unknown kind is still refused.
--   13.   A signed-out caller cannot report.
--   14.   The widened constraint is validated.

begin;
select plan(14);

insert into auth.users (id, email, encrypted_password, email_confirmed_at, instance_id, aud, role)
select ('e7e70000-0000-0000-0000-0000000000' || s)::uuid, 'rev-' || s || '@example.com', '', now(),
       '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated'
  from unnest(array['a0', 'a1', 'a2', 'ad']) as s;

insert into app_admins (user_id) values ('e7e70000-0000-0000-0000-0000000000ad');

-- a0 owns every club and writes every event; a1 is a member of the public
-- club; a2 belongs to nothing.
insert into clubs (id, owner_id, name, slug, is_public, shadow_hidden) values
  ('e7e71111-0000-0000-0000-000000000001', 'e7e70000-0000-0000-0000-0000000000a0', 'Open', 'rev-open', true, false),
  ('e7e71111-0000-0000-0000-000000000002', 'e7e70000-0000-0000-0000-0000000000a0', 'Closed', 'rev-closed', false, false),
  ('e7e71111-0000-0000-0000-000000000003', 'e7e70000-0000-0000-0000-0000000000a0', 'Hidden', 'rev-hidden', true, true);

insert into club_members (club_id, user_id, role, status)
values ('e7e71111-0000-0000-0000-000000000001', 'e7e70000-0000-0000-0000-0000000000a1', 'member', 'active')
on conflict do nothing;

insert into events (id, club_id, author_id, title, category, discipline, starts_at, timezone, is_public) values
  ('e7e72222-0000-0000-0000-000000000001', 'e7e71111-0000-0000-0000-000000000001', 'e7e70000-0000-0000-0000-0000000000a0',
   'Abusive event title', 'run', 'run', now() + interval '7 days', 'UTC', true),
  ('e7e72222-0000-0000-0000-000000000002', 'e7e71111-0000-0000-0000-000000000001', 'e7e70000-0000-0000-0000-0000000000a0',
   'Members only', 'run', 'run', now() + interval '7 days', 'UTC', false),
  ('e7e72222-0000-0000-0000-000000000003', 'e7e71111-0000-0000-0000-000000000002', 'e7e70000-0000-0000-0000-0000000000a0',
   'Private club run', 'run', 'run', now() + interval '7 days', 'UTC', true),
  ('e7e72222-0000-0000-0000-000000000004', 'e7e71111-0000-0000-0000-000000000003', 'e7e70000-0000-0000-0000-0000000000a0',
   'Hidden club run', 'run', 'run', now() + interval '7 days', 'UTC', true);

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"e7e70000-0000-0000-0000-0000000000a2","role":"authenticated"}';
select lives_ok(
  $$ select submit_report('event', 'e7e72222-0000-0000-0000-000000000001', 'inappropriate', 'the title is abuse') $$,
  'a signed-in runner reports a public event of a public club');

reset role;
select is(
  (select snapshot_body || '|' || snapshot_author_id::text || '|' || (snapshot_sent_at is not null)::text
     from reports where target_kind = 'event' and target_id = 'e7e72222-0000-0000-0000-000000000001'),
  'Abusive event title|e7e70000-0000-0000-0000-0000000000a0|true',
  'the report snapshots the title, the author and when');

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"e7e70000-0000-0000-0000-0000000000ad","role":"authenticated"}';
select is(
  (select page_id from fetch_pending_reports()
    where target_kind = 'event' and target_id = 'e7e72222-0000-0000-0000-000000000001'),
  'e7e72222-0000-0000-0000-000000000001'::uuid,
  'the admin queue lists the report with the event as its page');
select is(
  (select snapshot_body || '|' || snapshot_author_id::text
     from fetch_reports_for_target('event', 'e7e72222-0000-0000-0000-000000000001')),
  'Abusive event title|e7e70000-0000-0000-0000-0000000000a0',
  'the admin queue''s detail carries the title and the author');

set local "request.jwt.claims" = '{"sub":"e7e70000-0000-0000-0000-0000000000a1","role":"authenticated"}';
select lives_ok(
  $$ select submit_report('event', 'e7e72222-0000-0000-0000-000000000002', 'spam', null) $$,
  'a member reports a members-only event of their club');

set local "request.jwt.claims" = '{"sub":"e7e70000-0000-0000-0000-0000000000a2","role":"authenticated"}';
select throws_ok(
  $$ select submit_report('event', 'e7e72222-0000-0000-0000-000000000002', 'spam', null) $$,
  '02000', null,
  'a non-member cannot report a members-only event');
select throws_ok(
  $$ select submit_report('event', 'e7e72222-0000-0000-0000-000000000003', 'spam', null) $$,
  '02000', null,
  'nor an event of a private club');
select throws_ok(
  $$ select submit_report('event', 'e7e72222-0000-0000-0000-000000000004', 'spam', null) $$,
  '02000', null,
  'nor an event of a shadow-hidden club');

set local "request.jwt.claims" = '{"sub":"e7e70000-0000-0000-0000-0000000000a0","role":"authenticated"}';
select throws_ok(
  $$ select submit_report('event', 'e7e72222-0000-0000-0000-000000000001', 'spam', null) $$,
  '22023', 'submit_report: cannot report your own event',
  'the author cannot report their own event');

set local "request.jwt.claims" = '{"sub":"e7e70000-0000-0000-0000-0000000000a2","role":"authenticated"}';
select throws_ok(
  $$ select submit_report('event', 'e7e72222-0000-0000-0000-0000000000ff', 'spam', null) $$,
  '02000', null,
  'an event that does not exist is not found');
select throws_ok(
  $$ select submit_report('event', 'e7e72222-0000-0000-0000-000000000001', 'course_hazard', null) $$,
  '22023', 'submit_report: invalid reason course_hazard',
  'an event takes the general reasons only');
select throws_ok(
  $$ select submit_report('workout', 'e7e72222-0000-0000-0000-000000000001', 'spam', null) $$,
  '22023', 'submit_report: invalid target_kind workout',
  'an unknown kind is still refused');

reset role;
set local role anon;
set local "request.jwt.claims" = '{"role":"anon"}';
select throws_ok(
  $$ select submit_report('event', 'e7e72222-0000-0000-0000-000000000001', 'spam', null) $$,
  '42501', null,
  'a signed-out caller cannot report');
reset role;

select ok(
  (select convalidated from pg_constraint
    where conrelid = 'public.reports'::regclass and conname = 'reports_target_kind_check'),
  'the widened kind constraint is validated');

select * from finish();
rollback;
