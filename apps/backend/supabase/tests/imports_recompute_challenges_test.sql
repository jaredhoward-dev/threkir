-- Pins 20280217130000 / 20280217130100 (issue #1638, decisions § 3018): an
-- import that reaches the goal of a joined challenge earns its badge, however
-- long ago the challenge ended and whichever path wrote the run.

begin;
select plan(7);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values
  ('1d000000-0000-0000-0000-0000000000a1', 'authenticated', 'authenticated', 'ch1@imports.local', '', now(), now()),
  ('1d000000-0000-0000-0000-0000000000b2', 'authenticated', 'authenticated', 'ch2@imports.local', '', now(), now());
insert into user_profiles (id, display_name) values
  ('1d000000-0000-0000-0000-0000000000a1', 'Joined'),
  ('1d000000-0000-0000-0000-0000000000b2', 'Not joined');
select tests.confirm_consent();

insert into challenges (id, creator_id, title, metric, scope, goal_value, starts_at, ends_at, is_public) values
  ('1d000000-0000-0000-0000-0000000000c1', '1d000000-0000-0000-0000-0000000000a1', 'Long over',
   'distance', 'individual', 10000, now() - interval '200 days', now() - interval '170 days', true),
  ('1d000000-0000-0000-0000-0000000000c2', '1d000000-0000-0000-0000-0000000000a1', 'Too far',
   'distance', 'individual', 90000, now() - interval '200 days', now() - interval '170 days', true);
insert into challenge_participants (challenge_id, user_id) values
  ('1d000000-0000-0000-0000-0000000000c1', '1d000000-0000-0000-0000-0000000000a1'),
  ('1d000000-0000-0000-0000-0000000000c2', '1d000000-0000-0000-0000-0000000000a1')
on conflict do nothing;

-- The phone's chunk: several runs in one statement, as their owner.
set local role authenticated;
set local "request.jwt.claims" = '{"sub":"1d000000-0000-0000-0000-0000000000a1","role":"authenticated"}';
insert into runs (user_id, started_at, duration_s, distance_m, source, external_id, metadata) values
  ('1d000000-0000-0000-0000-0000000000a1', now() - interval '190 days', 1800, 6000, 'strava', 'strava:c1', '{"imported_from":"strava"}'),
  ('1d000000-0000-0000-0000-0000000000a1', now() - interval '180 days', 1800, 6000, 'strava', 'strava:c2', '{"imported_from":"strava"}'),
  ('1d000000-0000-0000-0000-0000000000a1', now() - interval '100 days', 1800, 6000, 'strava', 'strava:c3', '{"imported_from":"strava"}');
reset role;
set local "request.jwt.claims" = '';

select is((select final_value from challenge_badges
            where challenge_id = '1d000000-0000-0000-0000-0000000000c1'
              and user_id = '1d000000-0000-0000-0000-0000000000a1'),
  12000::numeric, 'an import reaches the goal of a challenge that ended 170 days ago');
select isnt((select completed_at from challenge_participants
              where challenge_id = '1d000000-0000-0000-0000-0000000000c1'
                and user_id = '1d000000-0000-0000-0000-0000000000a1'),
  null, 'and the challenge reads as completed');
select is((select count(*)::int from challenge_badges
            where challenge_id = '1d000000-0000-0000-0000-0000000000c2'), 0,
  'a goal it does not reach earns nothing');

-- A correction that reaches the goal, written by the server.
update runs set distance_m = 85000 where external_id = 'strava:c1';
select is((select count(*)::int from challenge_badges
            where challenge_id = '1d000000-0000-0000-0000-0000000000c2'), 1,
  'a corrected import that reaches it does');
select is((select count(*)::int from notifications
            where kind = 'challenge_complete' and user_id = '1d000000-0000-0000-0000-0000000000a1'), 2,
  'each badge is announced once, to the runner');

insert into runs (user_id, started_at, duration_s, distance_m, source, metadata) values
  ('1d000000-0000-0000-0000-0000000000b2', now() - interval '190 days', 1800, 20000, 'strava', '{"imported_from":"strava"}');
select is((select count(*)::int from challenge_badges
            where user_id = '1d000000-0000-0000-0000-0000000000b2'), 0,
  'someone who never joined earns nothing');
select ok(
  not has_function_privilege('authenticated', 'private.recompute_challenges_for_imports()', 'execute'),
  'no client can call the trigger function');

select * from finish();
rollback;
