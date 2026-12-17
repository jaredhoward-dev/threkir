-- global_segment_board_standing (migration 20280215100000, decisions § 3003):
-- the leader's time and the caller's own place on a board. The board's own
-- rules are pinned by its suites; these pin that the standing is read from
-- that board: ties, a place past the 50 rows a page shows, private and
-- blocked runners, the period, and no anon.

begin;

select plan(10);

-- 60 runners: 1..60, runner n timed 1000 + n seconds, except runner 2, who
-- ties runner 1. Runner 60 is the reader past the page.
insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
select ('00000000-0000-0000-0000-0000005a' || lpad(n::text, 4, '0'))::uuid,
       'authenticated', 'authenticated', 'standing-' || n || '@gsbs.local', '', now(), now()
  from generate_series(1, 61) n;
insert into user_profiles (id, display_name)
select ('00000000-0000-0000-0000-0000005a' || lpad(n::text, 4, '0'))::uuid, 'Standing ' || n
  from generate_series(1, 61) n;
select tests.confirm_consent();

insert into global_segments (id, name, waypoints, distance_m, is_active)
values
  ('a5a5a5a5-0000-0000-0000-0000000000d1', 'Standing Loop',
   '[{"lat":36.0,"lng":-77.0},{"lat":36.004,"lng":-77.0}]', 450, true),
  ('a5a5a5a5-0000-0000-0000-0000000000d2', 'Empty Loop',
   '[{"lat":36.1,"lng":-77.0},{"lat":36.104,"lng":-77.0}]', 450, true);

insert into runs (id, user_id, started_at, distance_m, duration_s, source, metadata, is_public)
select ('b5b5b5b5-0000-0000-0000-0000005a' || lpad(n::text, 4, '0'))::uuid,
       ('00000000-0000-0000-0000-0000005a' || lpad(n::text, 4, '0'))::uuid,
       '2026-06-15 12:00+00', 5000, 1800, 'app', '{"activity_type":"run"}'::jsonb, true
  from generate_series(1, 60) n;
insert into global_segment_efforts (global_segment_id, run_id, user_id, time_seconds, started_at)
select 'a5a5a5a5-0000-0000-0000-0000000000d1',
       ('b5b5b5b5-0000-0000-0000-0000005a' || lpad(n::text, 4, '0'))::uuid,
       ('00000000-0000-0000-0000-0000005a' || lpad(n::text, 4, '0'))::uuid,
       case when n = 2 then 1001 else 1000 + n end, '2026-06-15 12:00+00'
  from generate_series(1, 60) n;

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"00000000-0000-0000-0000-0000005a0060"}';

select results_eq(
  $$ select leader_seconds, my_rank, my_seconds from global_segment_board_standing('a5a5a5a5-0000-0000-0000-0000000000d1') $$,
  $$ values (1001, 60, 1060) $$,
  'a runner past the first 50 gets their place'
);
select results_eq(
  $$ select leader_seconds, my_rank, my_seconds from global_segment_board_standing('a5a5a5a5-0000-0000-0000-0000000000d1', p_season => 2026, p_month => 6) $$,
  $$ values (1001, 60, 1060) $$,
  'the month the efforts fall in gives the same standing'
);
select results_eq(
  $$ select leader_seconds, my_rank, my_seconds, my_verified from global_segment_board_standing('a5a5a5a5-0000-0000-0000-0000000000d1', p_season => 2025) $$,
  $$ values (null::integer, null::integer, null::integer, false) $$,
  'a season with no times is one row of nulls'
);
select results_eq(
  $$ select leader_seconds, my_rank, my_seconds, my_verified from global_segment_board_standing('a5a5a5a5-0000-0000-0000-0000000000d2') $$,
  $$ values (null::integer, null::integer, null::integer, false) $$,
  'a course nobody has run is one row of nulls'
);

set local "request.jwt.claims" = '{"sub":"00000000-0000-0000-0000-0000005a0002"}';
select is(
  (select my_rank from global_segment_board_standing('a5a5a5a5-0000-0000-0000-0000000000d1')),
  1, 'a tie for first is first');
set local "request.jwt.claims" = '{"sub":"00000000-0000-0000-0000-0000005a0003"}';
select is(
  (select my_rank from global_segment_board_standing('a5a5a5a5-0000-0000-0000-0000000000d1')),
  3, 'the runner after a tie for first is third, as the board ranks them');

set local "request.jwt.claims" = '{"sub":"00000000-0000-0000-0000-0000005a0061"}';
select results_eq(
  $$ select leader_seconds, my_rank, my_seconds from global_segment_board_standing('a5a5a5a5-0000-0000-0000-0000000000d1') $$,
  $$ values (1001, null::integer, null::integer) $$,
  'a reader with no time sees the leader and no place'
);

-- Runners 1 and 2 hide: 1 goes private, 2 is blocked by runner 60.
reset role;
update runs set is_public = false where id = 'b5b5b5b5-0000-0000-0000-0000005a0001';
insert into user_blocks (blocker_id, blocked_id)
values ('00000000-0000-0000-0000-0000005a0060', '00000000-0000-0000-0000-0000005a0002');
set local role authenticated;
set local "request.jwt.claims" = '{"sub":"00000000-0000-0000-0000-0000005a0060"}';
select results_eq(
  $$ select leader_seconds, my_rank, my_seconds from global_segment_board_standing('a5a5a5a5-0000-0000-0000-0000000000d1') $$,
  $$ values (1003, 58, 1060) $$,
  'a private runner and a blocked one are neither the leader nor counted above the reader'
);
select is(
  (select my_rank from global_segment_board_standing('a5a5a5a5-0000-0000-0000-0000000000d1')),
  (select count(*)::integer from global_segment_leaderboard('a5a5a5a5-0000-0000-0000-0000000000d1', p_limit => 100)),
  'the place agrees with the board''s own rows');

set local role anon;
set local "request.jwt.claims" = '{}';
select throws_ok(
  $$ select * from global_segment_board_standing('a5a5a5a5-0000-0000-0000-0000000000d1') $$,
  '42501', null, 'signed out, the standing is refused');

select * from finish();
rollback;
