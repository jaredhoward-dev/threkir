-- Pins the club-logo orphan sweep (migration 20280213110000, decisions
-- § 2979): which `avatars` objects the worklist hands the Go worker, that the
-- gate keeps it empty and enqueues nothing while off, and who may call it.
--
--   1-2.  Gate off: the worklist is empty although a deleted club's logo
--         exists, and the nightly enqueue queues nothing.
--   3.    Gate on: exactly the objects the logo policies admit
--         (`clubs/<uuid>/logo.(jpg|png|webp)`, private.club_logo_object_club)
--         whose club row is gone. Not a live club's logo, a user avatar, a
--         name under `clubs/` that is not a uuid, is nested deeper or is not
--         a logo file name, or an object in another bucket.
--   4.    Deleting a club puts its logo on the worklist.
--   5-6.  The limit is clamped: 1 returns one row, 0 is read as 1.
--   7-8.  The nightly enqueue queues one job and is a singleton.
--   9-10. anon and authenticated cannot call the worklist.
--   11.   The ungated list the preview ops task reads holds the same names
--         with the gate off.
--   12-13. anon and authenticated cannot call the ungated list.

begin;
select plan(13);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values ('2983c000-0000-0000-0000-0000000000a1', 'authenticated', 'authenticated',
        'owner@club-logo-sweep.local', '', now(), now());

insert into clubs (id, owner_id, name, slug, is_public, join_policy)
values
  ('2983c000-0000-0000-0000-0000000000c1', '2983c000-0000-0000-0000-0000000000a1',
   'Live Logo Club', 'live-logo-club-2983', true, 'open'),
  ('2983c000-0000-0000-0000-0000000000c2', '2983c000-0000-0000-0000-0000000000a1',
   'Doomed Logo Club', 'doomed-logo-club-2983', true, 'open');

insert into storage.objects (bucket_id, name, owner, created_at, updated_at)
values
  ('avatars', 'clubs/2983c000-0000-0000-0000-0000000000c1/logo.png', null, now(), now()),
  ('avatars', 'clubs/2983c000-0000-0000-0000-0000000000c2/logo.webp', null, now(), now()),
  ('avatars', 'clubs/2983c000-0000-0000-0000-0000000000d1/logo.jpg', null, now(), now()),
  ('avatars', 'clubs/2983c000-0000-0000-0000-0000000000d2/logo.png', null, now(), now()),
  ('avatars', 'clubs/not-a-uuid/logo.png', null, now(), now()),
  ('avatars', 'clubs/2983c000-0000-0000-0000-0000000000d3/nested/logo.png', null, now(), now()),
  ('avatars', 'clubs/2983c000-0000-0000-0000-0000000000d5/banner.png', null, now(), now()),
  ('avatars', 'clubs/2983c000-0000-0000-0000-0000000000d6/logo.gif', null, now(), now()),
  ('avatars', '2983c000-0000-0000-0000-0000000000a1/avatar.jpg', null, now(), now()),
  ('club-photos', 'clubs/2983c000-0000-0000-0000-0000000000d4/logo.png', null, now(), now());

create temporary table sweep_jobs_before as
  select count(*)::int as n from public.jobs where kind = 'club_logo_orphan_sweep';

-- ── 1-2: gate off ──────────────────────────────────────────────────────────
update private.feature_flags set enabled = false where name = 'club_logo_orphan_sweep';

select is(
  (select count(*)::int from public.club_logo_orphan_paths()),
  0,
  'gate off: the club logo worklist is empty although a deleted club''s logo exists');

select public.enqueue_club_logo_orphan_sweep();
select is(
  (select count(*)::int from public.jobs where kind = 'club_logo_orphan_sweep'),
  (select n from sweep_jobs_before),
  'gate off: the nightly enqueue queues nothing');

-- ── 3-4: gate on ───────────────────────────────────────────────────────────
update private.feature_flags set enabled = true where name = 'club_logo_orphan_sweep';

select results_eq(
  $$ select * from public.club_logo_orphan_paths(500) $$,
  $$ values ('clubs/2983c000-0000-0000-0000-0000000000d1/logo.jpg'::text),
            ('clubs/2983c000-0000-0000-0000-0000000000d2/logo.png'::text) $$,
  'the worklist is the avatars objects the logo policies admit with no club row');

delete from clubs where id = '2983c000-0000-0000-0000-0000000000c2';

select results_eq(
  $$ select * from public.club_logo_orphan_paths(500) $$,
  $$ values ('clubs/2983c000-0000-0000-0000-0000000000c2/logo.webp'::text),
            ('clubs/2983c000-0000-0000-0000-0000000000d1/logo.jpg'::text),
            ('clubs/2983c000-0000-0000-0000-0000000000d2/logo.png'::text) $$,
  'a deleted club''s logo joins the worklist; the live club''s does not');

-- ── 5-6: limit clamp ───────────────────────────────────────────────────────
select is(
  (select count(*)::int from public.club_logo_orphan_paths(1)),
  1,
  'p_limit 1 returns one row');

select is(
  (select count(*)::int from public.club_logo_orphan_paths(0)),
  1,
  'p_limit 0 is read as 1');

-- ── 7-8: nightly enqueue ───────────────────────────────────────────────────
select public.enqueue_club_logo_orphan_sweep();
select is(
  (select count(*)::int from public.jobs
    where kind = 'club_logo_orphan_sweep' and status = 'queued' and payload = '{}'::jsonb),
  1,
  'gate on: the nightly enqueue queues one sweep');

select public.enqueue_club_logo_orphan_sweep();
select is(
  (select count(*)::int from public.jobs
    where kind = 'club_logo_orphan_sweep' and status = 'queued'),
  1,
  'a second enqueue while one is queued adds nothing');

-- ── 9-10: grants ───────────────────────────────────────────────────────────
set local role anon;
select throws_ok(
  $$ select * from public.club_logo_orphan_paths() $$,
  '42501', null,
  'anon cannot read the club logo orphan worklist');
reset role;

set local role authenticated;
select throws_ok(
  $$ select * from public.club_logo_orphan_paths() $$,
  '42501', null,
  'authenticated cannot read the club logo orphan worklist');
reset role;

-- ── 11-13: the ungated list behind the preview task ────────────────────────
update private.feature_flags set enabled = false where name = 'club_logo_orphan_sweep';

select results_eq(
  $$ select t.name from private.club_logo_orphan_names() as t(name) order by t.name $$,
  $$ values ('clubs/2983c000-0000-0000-0000-0000000000c2/logo.webp'::text),
            ('clubs/2983c000-0000-0000-0000-0000000000d1/logo.jpg'::text),
            ('clubs/2983c000-0000-0000-0000-0000000000d2/logo.png'::text) $$,
  'gate off: the ungated list the preview task reads holds the worklist''s names');

set local role anon;
select throws_ok(
  $$ select * from private.club_logo_orphan_names() $$,
  '42501', null,
  'anon cannot read the ungated club logo orphan list');
reset role;

set local role authenticated;
select throws_ok(
  $$ select * from private.club_logo_orphan_names() $$,
  '42501', null,
  'authenticated cannot read the ungated club logo orphan list');
reset role;

select * from finish();
rollback;
