-- Pins 20280725700000 (decisions § 3528): a challenge cannot be created with, or
-- moved to, a retired park collection, and one whose collection was retired
-- afterwards is still edited, joined and left as any other.

begin;

select plan(14);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values
  ('00000000-0000-0000-0000-0000000d3528', 'authenticated', 'authenticated', 'host@crc.local', '', now(), now()),
  ('00000000-0000-0000-0000-0000000d3529', 'authenticated', 'authenticated', 'entrant@crc.local', '', now(), now());

select tests.confirm_consent();

insert into park_collections (id, slug, title, is_active, rule_region_codes)
values
  ('d3528000-0000-0000-0000-0000000000a1', 'crc-kept', 'Kept', true, array['US-ZQ']),
  ('d3528000-0000-0000-0000-0000000000a2', 'crc-retired', 'Retired', false, array['US-ZQ']),
  ('d3528000-0000-0000-0000-0000000000a3', 'crc-later', 'Retired later', true, array['US-ZQ']);

create function pg_temp.create_challenge(p_id text, p_collection text) returns text
language sql immutable as $$
  select format(
    'insert into challenges (id, creator_id, title, metric, scope, goal_value, starts_at, ends_at, is_public, park_collection_id)
     values (%L, %L, ''CRC'', ''parks'', ''individual'', 3, now() - interval ''1 day'', now() + interval ''30 days'', true, %L)',
    'd3528000-0000-0000-0000-0000000000' || p_id, '00000000-0000-0000-0000-0000000d3528',
    'd3528000-0000-0000-0000-0000000000' || p_collection);
$$;
create function pg_temp.collection_of(p_id text) returns text
language sql stable as $$
  select right(park_collection_id::text, 2) from challenges
   where id = ('d3528000-0000-0000-0000-0000000000' || p_id)::uuid;
$$;

-- ── A new challenge ──
set local "request.jwt.claims" = '{"sub":"00000000-0000-0000-0000-0000000d3528","role":"authenticated"}';
set local role authenticated;
select lives_ok(pg_temp.create_challenge('c1', 'a1'), 'an active collection is taken');
select lives_ok(pg_temp.create_challenge('c3', 'a3'), 'so is one that will be retired');
select throws_ok(pg_temp.create_challenge('c2', 'a2'), 'P0001', 'park_collection_retired',
  'a retired collection the client cannot read is refused by name');
select throws_ok(pg_temp.create_challenge('c4', 'a9'), '23503', null,
  'an id that names no collection is still the foreign key''s to refuse');
select lives_ok($$
  insert into challenges (creator_id, title, metric, scope, starts_at, ends_at, is_public)
  values ('00000000-0000-0000-0000-0000000d3528', 'CRC any park', 'parks', 'individual', now(), now() + interval '9 days', true) $$,
  'a park challenge with no collection is taken');

-- ── A collection retired after the challenge was made ──
reset role;
set local "request.jwt.claims" = '';
update park_collections set is_active = false where id = 'd3528000-0000-0000-0000-0000000000a3';

set local "request.jwt.claims" = '{"sub":"00000000-0000-0000-0000-0000000d3528","role":"authenticated"}';
set local role authenticated;
select lives_ok($$
  update challenges set title = 'CRC edited', ends_at = now() + interval '40 days'
   where id = 'd3528000-0000-0000-0000-0000000000c3' $$,
  'its challenge is still edited');
select lives_ok($$
  update challenges set goal_value = 4, park_collection_id = 'd3528000-0000-0000-0000-0000000000a3'
   where id = 'd3528000-0000-0000-0000-0000000000c3' $$,
  'and by a write that sends the collection back unchanged');
select is(
  (select title || ' ' || goal_value::int from challenges where id = 'd3528000-0000-0000-0000-0000000000c3'),
  'CRC edited 4', 'both edits landed');

select throws_ok($$
  update challenges set park_collection_id = 'd3528000-0000-0000-0000-0000000000a3'
   where id = 'd3528000-0000-0000-0000-0000000000c1' $$,
  'P0001', 'park_collection_retired', 'another challenge cannot be moved to it');
select is(pg_temp.collection_of('c1'), 'a1', 'and keeps the collection it had');

set local "request.jwt.claims" = '{"sub":"00000000-0000-0000-0000-0000000d3529","role":"authenticated"}';
select lives_ok($$
  insert into challenge_participants (challenge_id, user_id)
  values ('d3528000-0000-0000-0000-0000000000c3', '00000000-0000-0000-0000-0000000d3529') $$,
  'a runner can still join it');

set local "request.jwt.claims" = '{"sub":"00000000-0000-0000-0000-0000000d3528","role":"authenticated"}';
select lives_ok($$
  update challenges set park_collection_id = 'd3528000-0000-0000-0000-0000000000a1'
   where id = 'd3528000-0000-0000-0000-0000000000c3' $$,
  'and it can be moved to an active one');

-- ── Whoever writes it ──
reset role;
set local role service_role;
set local "request.jwt.claims" = '{"role":"service_role"}';
select throws_ok(pg_temp.create_challenge('c5', 'a2'), 'P0001', 'park_collection_retired',
  'the service role is refused too');
reset role;
set local "request.jwt.claims" = '';
update park_collections set is_active = true where id = 'd3528000-0000-0000-0000-0000000000a2';
select lives_ok(pg_temp.create_challenge('c6', 'a2'), 'a collection brought back is taken again');

select * from finish();
rollback;
