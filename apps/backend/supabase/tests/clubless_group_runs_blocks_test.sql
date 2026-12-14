-- Pins 20280214150000: a posted group run leaves the event discovery reads
-- for a caller blocked either way with its host (decisions § 2993,
-- docs/features/clubless_group_runs.md § Before the flag goes on).
--
--   * happening_near, public_events_in_bbox and search_public_events hide the
--     run from a runner the host blocked and from a runner who blocked the host;
--   * an unblocked runner and a signed-out caller still see it in each;
--   * a club event is the club's listing, so the host's block does not hide
--     the club event the host wrote from either blocked runner.
--
-- Everything sits in the Southern Ocean (-62, -140), away from seed data and
-- clubless_group_runs_test.sql's (-61, -150).

begin;
select plan(15);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at) values
  ('c1eb0000-0000-0000-0000-000000000001', 'authenticated', 'authenticated', 'host@cgrb.local', '', now(), now()),
  ('c1eb0000-0000-0000-0000-000000000002', 'authenticated', 'authenticated', 'blocked@cgrb.local', '', now(), now()),
  ('c1eb0000-0000-0000-0000-000000000003', 'authenticated', 'authenticated', 'blocker@cgrb.local', '', now(), now()),
  ('c1eb0000-0000-0000-0000-000000000004', 'authenticated', 'authenticated', 'other@cgrb.local', '', now(), now())
on conflict (id) do nothing;

insert into user_profiles (id, display_name) values
  ('c1eb0000-0000-0000-0000-000000000001', 'Hana Host'),
  ('c1eb0000-0000-0000-0000-000000000002', 'Bo Blocked'),
  ('c1eb0000-0000-0000-0000-000000000003', 'Kit Blocker'),
  ('c1eb0000-0000-0000-0000-000000000004', 'Oli Other')
on conflict (id) do update set display_name = excluded.display_name;

update private.feature_flags set enabled = true where name = 'clubless_group_runs';
insert into private.feature_flags (name, enabled) values ('clubless_group_runs', true)
on conflict (name) do update set enabled = true;

-- The host also owns an ordinary club with a public event of their own.
insert into clubs (id, owner_id, name, slug, is_public, location_point) values
  ('c1eb1111-0000-0000-0000-000000000001', 'c1eb0000-0000-0000-0000-000000000001', 'Southern Striders', 'cgrb-southern-striders', true,
   ST_SetSRID(ST_MakePoint(-140.00, -62.02), 4326)::geography);
insert into events (id, club_id, author_id, title, category, starts_at, timezone, is_public) values
  ('c1eb2222-0000-0000-0000-000000000001', 'c1eb1111-0000-0000-0000-000000000001', 'c1eb0000-0000-0000-0000-000000000001',
   'Striders track night', 'run', now() + interval '2 days', 'UTC', true);

create temporary table cgrb (k text primary key, id uuid);
grant all on cgrb to anon, authenticated, service_role;

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"c1eb0000-0000-0000-0000-000000000001","role":"authenticated"}';
insert into cgrb (k, id)
select 'run', post_group_run('Southern dawn run', 'SA', '07:00', 'weekly', 'UTC',
                             'Harbour steps', -62.00, -140.00, true);
reset role;

-- The host blocks one runner; another runner blocks the host.
insert into user_blocks (blocker_id, blocked_id) values
  ('c1eb0000-0000-0000-0000-000000000001', 'c1eb0000-0000-0000-0000-000000000002'),
  ('c1eb0000-0000-0000-0000-000000000003', 'c1eb0000-0000-0000-0000-000000000001');

-- ── A runner the host blocked ────────────────────────────────────────────────

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"c1eb0000-0000-0000-0000-000000000002","role":"authenticated"}';
select is(
  (select count(*)::int from happening_near(-62.00, -140.00) where id = (select id from cgrb where k = 'run')),
  0, 'happening_near hides a posted run from a runner its host blocked');
select is(
  (select count(*)::int from public_events_in_bbox(-140.10, -62.10, -139.90, -61.90) where id = (select id from cgrb where k = 'run')),
  0, 'public_events_in_bbox hides a posted run from a runner its host blocked');
select is(
  (select count(*)::int from search_public_events('Southern dawn run') where id = (select id from cgrb where k = 'run')),
  0, 'search_public_events hides a posted run from a runner its host blocked');
select is(
  (select count(*)::int
     from happening_near(-62.00, -140.00) h
     join public_events_in_bbox(-140.10, -62.10, -139.90, -61.90) b on b.id = h.id
     join search_public_events('Striders track night') s on s.id = h.id
    where h.id = 'c1eb2222-0000-0000-0000-000000000001'),
  1, 'a runner the host blocked still finds the host''s club event in all three reads');
reset role;

-- ── A runner who blocked the host ────────────────────────────────────────────

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"c1eb0000-0000-0000-0000-000000000003","role":"authenticated"}';
select is(
  (select count(*)::int from happening_near(-62.00, -140.00) where id = (select id from cgrb where k = 'run')),
  0, 'happening_near hides a posted run from a runner who blocked its host');
select is(
  (select count(*)::int from public_events_in_bbox(-140.10, -62.10, -139.90, -61.90) where id = (select id from cgrb where k = 'run')),
  0, 'public_events_in_bbox hides a posted run from a runner who blocked its host');
select is(
  (select count(*)::int from search_public_events('Southern dawn run') where id = (select id from cgrb where k = 'run')),
  0, 'search_public_events hides a posted run from a runner who blocked its host');
select is(
  (select count(*)::int
     from happening_near(-62.00, -140.00) h
     join public_events_in_bbox(-140.10, -62.10, -139.90, -61.90) b on b.id = h.id
     join search_public_events('Striders track night') s on s.id = h.id
    where h.id = 'c1eb2222-0000-0000-0000-000000000001'),
  1, 'a runner who blocked the host still finds the host''s club event in all three reads');
reset role;

-- ── Positive controls: an unblocked runner and a signed-out caller ───────────

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"c1eb0000-0000-0000-0000-000000000004","role":"authenticated"}';
select is(
  (select count(*)::int from happening_near(-62.00, -140.00) where id = (select id from cgrb where k = 'run')),
  1, 'happening_near lists the posted run to an unblocked runner');
select is(
  (select count(*)::int from public_events_in_bbox(-140.10, -62.10, -139.90, -61.90) where id = (select id from cgrb where k = 'run')),
  1, 'public_events_in_bbox lists the posted run to an unblocked runner');
select is(
  (select count(*)::int from search_public_events('Southern dawn run') where id = (select id from cgrb where k = 'run')),
  1, 'search_public_events lists the posted run to an unblocked runner');
reset role;

set local role anon;
set local "request.jwt.claims" = '{"role":"anon"}';
select is(
  (select count(*)::int from happening_near(-62.00, -140.00) where id = (select id from cgrb where k = 'run')),
  1, 'happening_near lists the posted run to a signed-out caller');
select is(
  (select count(*)::int from public_events_in_bbox(-140.10, -62.10, -139.90, -61.90) where id = (select id from cgrb where k = 'run')),
  1, 'public_events_in_bbox lists the posted run to a signed-out caller');
select is(
  (select count(*)::int from search_public_events('Southern dawn run') where id = (select id from cgrb where k = 'run')),
  1, 'search_public_events lists the posted run to a signed-out caller');
reset role;

-- The host sees their own run: nobody blocks themselves.
set local role authenticated;
set local "request.jwt.claims" = '{"sub":"c1eb0000-0000-0000-0000-000000000001","role":"authenticated"}';
select is(
  (select count(*)::int from happening_near(-62.00, -140.00) where id = (select id from cgrb where k = 'run')),
  1, 'happening_near lists the posted run to its own host');
reset role;

select * from finish();
rollback;
