-- Pins 20280204100000 / 20280204100001 (issue #1596 follow-up, decisions
-- § 2976): a club event is a report target of its own, for anyone who can
-- read it.
--
--   1-2.   A runner outside the club reports a public event; the report
--          copies nothing of the event.
--   3-6.   An event the caller cannot read answers "not found", as an unknown
--          id does: members-only, in a private club, in a shadow-hidden club.
--   7.     A member reports a members-only event.
--   8.     The host cannot report their own event.
--   9.     The reasons are the general ones.
--   10.    A second pending report on the same event is refused.
--   11-13. The kinds that were already reportable still are, and each
--          report is written.
--   14.    The admin queue resolves the event to its page id.
--   15.    The organiser dispute pairing still refuses the new kind.
--   16.    The constraint the migration replaced is validated.

begin;
select plan(16);

insert into auth.users (id, email, encrypted_password, email_confirmed_at, instance_id, aud, role)
select ('b2976000-0000-0000-0000-0000000000' || s)::uuid, 'evr-' || s || '@example.com', '', now(),
       '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated'
  from unnest(array['a0', 'a1', 'a2', 'ad']) as s;

insert into user_profiles (id, display_name)
values ('b2976000-0000-0000-0000-0000000000a0', 'Event Host')
on conflict (id) do nothing;

insert into app_admins (user_id) values ('b2976000-0000-0000-0000-0000000000ad');

insert into clubs (id, owner_id, name, slug, is_public, shadow_hidden)
values
  ('c2976000-0000-0000-0000-0000000000c1', 'b2976000-0000-0000-0000-0000000000a0',
   'Open Report CC', 'evr-open-cc', true, false),
  ('c2976000-0000-0000-0000-0000000000c2', 'b2976000-0000-0000-0000-0000000000a0',
   'Private Report CC', 'evr-private-cc', false, false),
  ('c2976000-0000-0000-0000-0000000000c3', 'b2976000-0000-0000-0000-0000000000a0',
   'Hidden Report CC', 'evr-hidden-cc', true, true);

insert into club_members (club_id, user_id, role, status)
values ('c2976000-0000-0000-0000-0000000000c1', 'b2976000-0000-0000-0000-0000000000a2', 'member', 'active');

insert into events (id, club_id, title, starts_at, author_id, is_public, meet_lat, meet_lng, meet_label)
values
  ('e2976000-0000-0000-0000-0000000000e1', 'c2976000-0000-0000-0000-0000000000c1',
   'Open social run', now() + interval '7 days', 'b2976000-0000-0000-0000-0000000000a0', true,
   37.5407, -77.4360, 'Behind the boathouse'),
  ('e2976000-0000-0000-0000-0000000000e2', 'c2976000-0000-0000-0000-0000000000c1',
   'Members long run', now() + interval '7 days', 'b2976000-0000-0000-0000-0000000000a0', false,
   null, null, null),
  ('e2976000-0000-0000-0000-0000000000e3', 'c2976000-0000-0000-0000-0000000000c2',
   'Private club run', now() + interval '7 days', 'b2976000-0000-0000-0000-0000000000a0', true,
   null, null, null),
  ('e2976000-0000-0000-0000-0000000000e4', 'c2976000-0000-0000-0000-0000000000c3',
   'Hidden club run', now() + interval '7 days', 'b2976000-0000-0000-0000-0000000000a0', true,
   null, null, null);

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"b2976000-0000-0000-0000-0000000000a1","role":"authenticated"}';

select lives_ok(
  $$ select submit_report('event', 'e2976000-0000-0000-0000-0000000000e1', 'spam', 'sells shoes') $$,
  'a runner outside the club reports a public event');

reset role;
select is(
  (select r.reason = 'spam'
          and r.notes = 'sells shoes'
          and r.status = 'pending'
          and r.snapshot_body is null
          and r.snapshot_author_id is null
          and r.snapshot_sent_at is null
          and to_jsonb(r)::text not like '%boathouse%'
     from reports r
    where r.target_kind = 'event' and r.target_id = 'e2976000-0000-0000-0000-0000000000e1'),
  true,
  'the report copies nothing of the event, the meeting point included');

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"b2976000-0000-0000-0000-0000000000a1","role":"authenticated"}';

select throws_ok(
  $$ select submit_report('event', 'e2976000-0000-0000-0000-0000000000e2', 'spam', null) $$,
  '02000', null,
  'a members-only event is not found for a runner outside the club');

select throws_ok(
  $$ select submit_report('event', 'e2976000-0000-0000-0000-0000000000e3', 'spam', null) $$,
  '02000', null,
  'an event of a private club is not found for a runner outside it');

select throws_ok(
  $$ select submit_report('event', 'e2976000-0000-0000-0000-0000000000e4', 'spam', null) $$,
  '02000', null,
  'an event of a shadow-hidden club is not found for a runner outside it');

select throws_ok(
  $$ select submit_report('event', 'e2976000-0000-0000-0000-0000000000ff', 'spam', null) $$,
  '02000', null,
  'an unknown event id is refused the same way');

set local "request.jwt.claims" = '{"sub":"b2976000-0000-0000-0000-0000000000a2","role":"authenticated"}';
select lives_ok(
  $$ select submit_report('event', 'e2976000-0000-0000-0000-0000000000e2', 'inappropriate', null) $$,
  'a member reports a members-only event');

set local "request.jwt.claims" = '{"sub":"b2976000-0000-0000-0000-0000000000a0","role":"authenticated"}';
select throws_ok(
  $$ select submit_report('event', 'e2976000-0000-0000-0000-0000000000e1', 'spam', null) $$,
  '22023', 'submit_report: cannot report your own event',
  'the host cannot report their own event');

set local "request.jwt.claims" = '{"sub":"b2976000-0000-0000-0000-0000000000a1","role":"authenticated"}';
select throws_ok(
  $$ select submit_report('event', 'e2976000-0000-0000-0000-0000000000e1', 'course_hazard', null) $$,
  '22023', 'submit_report: invalid reason course_hazard',
  'an event takes the general reasons only');

select throws_ok(
  $$ select submit_report('event', 'e2976000-0000-0000-0000-0000000000e1', 'harassment', null) $$,
  '23505', 'submit_report: already reported',
  'a second pending report on the same event is refused');

select lives_ok(
  $$ select submit_report('club', 'c2976000-0000-0000-0000-0000000000c1', 'spam', null) $$,
  'a club is still reportable');

select lives_ok(
  $$ select submit_report('user', 'b2976000-0000-0000-0000-0000000000a0', 'impersonation', null) $$,
  'a profile is still reportable');

select is(
  (select array_agg(r.target_kind order by r.target_kind) from reports r
    where r.reporter_id = 'b2976000-0000-0000-0000-0000000000a1'),
  array['club', 'event', 'user'],
  'each of the three reports was written');

set local "request.jwt.claims" = '{"sub":"b2976000-0000-0000-0000-0000000000ad","role":"authenticated"}';
select is(
  (select page_id from fetch_pending_reports()
    where target_kind = 'event' and target_id = 'e2976000-0000-0000-0000-0000000000e1'),
  'e2976000-0000-0000-0000-0000000000e1'::uuid,
  'the admin queue resolves the event to its page id');

reset role;
select throws_ok(
  $$ insert into reports (reporter_id, target_kind, target_id, reason)
     values ('b2976000-0000-0000-0000-0000000000a2', 'event',
             'e2976000-0000-0000-0000-0000000000e1', 'organiser_dispute') $$,
  '23514', null,
  'an event cannot carry an organiser dispute');

select is(
  (select count(*)::int from pg_constraint
    where conrelid = 'public.reports'::regclass
      and conname = 'reports_target_kind_check'
      and convalidated
      and pg_get_constraintdef(oid) like '%''event''%'),
  1,
  'the kind constraint lists event and is validated');

select * from finish();
rollback;
