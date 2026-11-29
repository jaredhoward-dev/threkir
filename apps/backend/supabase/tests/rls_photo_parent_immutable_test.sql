-- A club photo's club and a route photo's route are fixed at upload
-- (migration 20280108071512). The UPDATE policies on club_photos and
-- route_photos check only `auth.uid() = owner_id`, so before the
-- `*_parent_immutable` BEFORE UPDATE triggers an owner could move their own
-- row into a club they are not in, or onto someone else's public route.
--
-- Pinned here, per table: the parent id, owner_id and a set storage_path are
-- refused to a client UPDATE (42501, by message, so the refusal is the
-- trigger's and not an RLS WITH CHECK); the row is unchanged afterwards; a
-- caption edit and the mobile placeholder fill ('' -> real path) still work;
-- clearing a set path still raises the older no-blank-clear message; the
-- service role may still change the parent. The placeholder fill itself can't
-- land under another user's folder: the `*_storage_path_shape` CHECKs
-- (20270301_001, 20270114_001) pin every write to `owner_id || '/%'`, and the
-- trigger can't loosen that because it also fixes owner_id.

begin;

select plan(24);

-- ── Fixture ──
-- dd001 is a member of club A and owns route A; dd002 owns club B (dd001 is
-- not in it) and route B, both public.
insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values
  ('00000000-0000-0000-0000-0000000dd001', 'authenticated', 'authenticated',
   'photo-mover@parent.local', '', now(), now()),
  ('00000000-0000-0000-0000-0000000dd002', 'authenticated', 'authenticated',
   'other-owner@parent.local', '', now(), now());

select tests.confirm_consent();

insert into clubs (id, owner_id, name, slug, is_public, join_policy)
values
  ('11111111-1111-1111-1111-1111000dd001',
   '00000000-0000-0000-0000-0000000dd001', 'Mover Club', 'mover-club-dd', true, 'open'),
  ('11111111-1111-1111-1111-1111000dd002',
   '00000000-0000-0000-0000-0000000dd002', 'Other Club', 'other-club-dd', true, 'open');

insert into routes (id, user_id, name, waypoints, distance_m, is_public)
values
  ('22222222-2222-2222-2222-2222000dd001',
   '00000000-0000-0000-0000-0000000dd001', 'Mover Loop',
   '[{"lat":47.37,"lng":8.54},{"lat":47.38,"lng":8.55}]', 5000, true),
  ('22222222-2222-2222-2222-2222000dd002',
   '00000000-0000-0000-0000-0000000dd002', 'Other Loop',
   '[{"lat":47.37,"lng":8.54},{"lat":47.38,"lng":8.55}]', 5000, true);

insert into club_photos (id, club_id, owner_id, storage_path, caption)
values
  ('33333333-3333-3333-3333-3333000dd001',
   '11111111-1111-1111-1111-1111000dd001',
   '00000000-0000-0000-0000-0000000dd001',
   '00000000-0000-0000-0000-0000000dd001/club1.jpg', 'club photo'),
  ('33333333-3333-3333-3333-3333000dd002',
   '11111111-1111-1111-1111-1111000dd001',
   '00000000-0000-0000-0000-0000000dd001',
   '', null),
  ('33333333-3333-3333-3333-3333000dd003',
   '11111111-1111-1111-1111-1111000dd001',
   '00000000-0000-0000-0000-0000000dd001',
   '', null);

insert into route_photos (id, route_id, owner_id, storage_path, caption)
values
  ('44444444-4444-4444-4444-4444000dd001',
   '22222222-2222-2222-2222-2222000dd001',
   '00000000-0000-0000-0000-0000000dd001',
   '00000000-0000-0000-0000-0000000dd001/route1.jpg', 'route photo'),
  ('44444444-4444-4444-4444-4444000dd002',
   '22222222-2222-2222-2222-2222000dd001',
   '00000000-0000-0000-0000-0000000dd001',
   '', null),
  ('44444444-4444-4444-4444-4444000dd003',
   '22222222-2222-2222-2222-2222000dd001',
   '00000000-0000-0000-0000-0000000dd001',
   '', null);

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"00000000-0000-0000-0000-0000000dd001","role":"authenticated"}';

-- ── club_photos ──

-- 1. The owner can read their photo (positive control for the read-backs).
select is(
  (select club_id from club_photos where id = '33333333-3333-3333-3333-3333000dd001'),
  '11111111-1111-1111-1111-1111000dd001'::uuid,
  'club photo owner reads their photo in club A'
);

-- 2. Moving it into a club the owner is not in is refused.
select throws_ok(
  $$ update club_photos set club_id = '11111111-1111-1111-1111-1111000dd002'
     where id = '33333333-3333-3333-3333-3333000dd001' $$,
  '42501',
  'a club photo''s club and owner are fixed at upload',
  'club photo owner cannot move a photo to another club'
);

-- 3. Handing it to another user is refused by the trigger, not only RLS.
select throws_ok(
  $$ update club_photos set owner_id = '00000000-0000-0000-0000-0000000dd002'
     where id = '33333333-3333-3333-3333-3333000dd001' $$,
  '42501',
  'a club photo''s club and owner are fixed at upload',
  'club photo owner cannot change owner_id'
);

-- 4. Re-pointing a set storage_path, even inside the owner's folder.
select throws_ok(
  $$ update club_photos set storage_path = '00000000-0000-0000-0000-0000000dd001/other.jpg'
     where id = '33333333-3333-3333-3333-3333000dd001' $$,
  '42501',
  'club_photos.storage_path is fixed once set; upload a new photo instead',
  'club photo owner cannot re-point a set storage_path'
);

-- 5. Clearing it still raises the older no-blank-clear trigger's message.
select throws_ok(
  $$ update club_photos set storage_path = ''
     where id = '33333333-3333-3333-3333-3333000dd001' $$,
  '42501',
  'club_photos.storage_path cannot be cleared via UPDATE — use DELETE to remove a photo',
  'clearing a club photo storage_path still hits the no-blank-clear trigger'
);

-- 6. A caption edit still works.
select lives_ok(
  $$ update club_photos set caption = 'new caption'
     where id = '33333333-3333-3333-3333-3333000dd001' $$,
  'club photo owner can still edit the caption'
);

-- 7. The mobile placeholder fill ('' -> real path) still works.
select lives_ok(
  $$ update club_photos set storage_path = '00000000-0000-0000-0000-0000000dd001/club2.jpg'
     where id = '33333333-3333-3333-3333-3333000dd002' $$,
  'club photo placeholder path can still be filled once'
);

-- 8. The row kept its club, owner and path, and took the caption.
select results_eq(
  $$ select club_id, owner_id, storage_path, caption from club_photos
     where id = '33333333-3333-3333-3333-3333000dd001' $$,
  $$ values ('11111111-1111-1111-1111-1111000dd001'::uuid,
             '00000000-0000-0000-0000-0000000dd001'::uuid,
             '00000000-0000-0000-0000-0000000dd001/club1.jpg'::text,
             'new caption'::text) $$,
  'club photo kept its club, owner and path after the refused updates'
);

-- 9. The filled placeholder reads back with its path.
select is(
  (select storage_path from club_photos where id = '33333333-3333-3333-3333-3333000dd002'),
  '00000000-0000-0000-0000-0000000dd001/club2.jpg',
  'club photo placeholder fill landed'
);

-- ── route_photos ──

-- 10. Positive control.
select is(
  (select route_id from route_photos where id = '44444444-4444-4444-4444-4444000dd001'),
  '22222222-2222-2222-2222-2222000dd001'::uuid,
  'route photo owner reads their photo on route A'
);

-- 11. Moving it onto someone else's public route is refused.
select throws_ok(
  $$ update route_photos set route_id = '22222222-2222-2222-2222-2222000dd002'
     where id = '44444444-4444-4444-4444-4444000dd001' $$,
  '42501',
  'a route photo''s route and owner are fixed at upload',
  'route photo owner cannot move a photo to another route'
);

-- 12.
select throws_ok(
  $$ update route_photos set owner_id = '00000000-0000-0000-0000-0000000dd002'
     where id = '44444444-4444-4444-4444-4444000dd001' $$,
  '42501',
  'a route photo''s route and owner are fixed at upload',
  'route photo owner cannot change owner_id'
);

-- 13.
select throws_ok(
  $$ update route_photos set storage_path = '00000000-0000-0000-0000-0000000dd001/other.jpg'
     where id = '44444444-4444-4444-4444-4444000dd001' $$,
  '42501',
  'route_photos.storage_path is fixed once set; upload a new photo instead',
  'route photo owner cannot re-point a set storage_path'
);

-- 14.
select throws_ok(
  $$ update route_photos set storage_path = ''
     where id = '44444444-4444-4444-4444-4444000dd001' $$,
  '42501',
  'route_photos.storage_path cannot be cleared via UPDATE — use DELETE to remove a photo',
  'clearing a route photo storage_path still hits the no-blank-clear trigger'
);

-- 15.
select lives_ok(
  $$ update route_photos set caption = 'new caption'
     where id = '44444444-4444-4444-4444-4444000dd001' $$,
  'route photo owner can still edit the caption'
);

-- 16.
select lives_ok(
  $$ update route_photos set storage_path = '00000000-0000-0000-0000-0000000dd001/route2.jpg'
     where id = '44444444-4444-4444-4444-4444000dd002' $$,
  'route photo placeholder path can still be filled once'
);

-- 17.
select results_eq(
  $$ select route_id, owner_id, storage_path, caption from route_photos
     where id = '44444444-4444-4444-4444-4444000dd001' $$,
  $$ values ('22222222-2222-2222-2222-2222000dd001'::uuid,
             '00000000-0000-0000-0000-0000000dd001'::uuid,
             '00000000-0000-0000-0000-0000000dd001/route1.jpg'::text,
             'new caption'::text) $$,
  'route photo kept its route, owner and path after the refused updates'
);

-- 18.
select is(
  (select storage_path from route_photos where id = '44444444-4444-4444-4444-4444000dd002'),
  '00000000-0000-0000-0000-0000000dd001/route2.jpg',
  'route photo placeholder fill landed'
);

-- ── placeholder fill under another user's folder ──
-- The trigger lets an empty path be filled once; the shape CHECK is what keeps
-- that fill inside the owner's own folder (tests 7 and 16 are the
-- correct-prefix positive controls).

-- 19.
select throws_ok(
  $$ update club_photos set storage_path = '00000000-0000-0000-0000-0000000dd002/stolen.jpg'
     where id = '33333333-3333-3333-3333-3333000dd003' $$,
  '23514',
  'new row for relation "club_photos" violates check constraint "club_photos_storage_path_shape"',
  'club photo placeholder cannot be filled with another user''s prefix'
);

-- 20. The refused fill left the placeholder empty.
select is(
  (select storage_path from club_photos where id = '33333333-3333-3333-3333-3333000dd003'),
  '',
  'club photo placeholder is still empty after the foreign-prefix fill'
);

-- 21.
select throws_ok(
  $$ update route_photos set storage_path = '00000000-0000-0000-0000-0000000dd002/stolen.jpg'
     where id = '44444444-4444-4444-4444-4444000dd003' $$,
  '23514',
  'new row for relation "route_photos" violates check constraint "route_photos_storage_path_shape"',
  'route photo placeholder cannot be filled with another user''s prefix'
);

-- 22.
select is(
  (select storage_path from route_photos where id = '44444444-4444-4444-4444-4444000dd003'),
  '',
  'route photo placeholder is still empty after the foreign-prefix fill'
);

-- ── service role ──
reset "request.jwt.claims";
set local role service_role;

-- 23. The service role may still move a photo (operator repair).
update club_photos set club_id = '11111111-1111-1111-1111-1111000dd002'
  where id = '33333333-3333-3333-3333-3333000dd001';
select is(
  (select club_id from club_photos where id = '33333333-3333-3333-3333-3333000dd001'),
  '11111111-1111-1111-1111-1111000dd002'::uuid,
  'service role can change a club photo''s club'
);

-- 24.
update route_photos set route_id = '22222222-2222-2222-2222-2222000dd002'
  where id = '44444444-4444-4444-4444-4444000dd001';
select is(
  (select route_id from route_photos where id = '44444444-4444-4444-4444-4444000dd001'),
  '22222222-2222-2222-2222-2222000dd002'::uuid,
  'service role can change a route photo''s route'
);

select * from finish();
rollback;
