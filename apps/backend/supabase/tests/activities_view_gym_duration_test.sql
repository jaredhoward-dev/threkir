-- activities view projects gym_workouts.duration_s into the lift-branch
-- summary jsonb (migration 20270429_001). The mobile nutrition surface derives
-- its exercise calories + hydration minutes from this field, so without it a
-- logged strength session contributed zero on both counts. A session with no
-- timer must still project the key, as an explicit null — "unknown", never 0.

begin;

select plan(11);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values
  ('00000000-0000-0000-0000-0000e0000001', 'authenticated', 'authenticated', 'g@dur.local', '', now(), now()),
  ('00000000-0000-0000-0000-0000e0000002', 'authenticated', 'authenticated', 'h@dur.local', '', now(), now());

insert into user_profiles (id, display_name) values
  ('00000000-0000-0000-0000-0000e0000001', 'Gee')
on conflict (id) do nothing;

-- A timed gym workout and an untimed one.
insert into gym_workouts (id, user_id, started_at, duration_s, is_public) values
  ('eeeeeeee-eeee-eeee-eeee-eeee00000001', '00000000-0000-0000-0000-0000e0000001', '2026-07-03 06:00:00+00', 3600, true),
  ('eeeeeeee-eeee-eeee-eeee-eeee00000002', '00000000-0000-0000-0000-0000e0000001', '2026-07-04 06:00:00+00', null, true);

insert into gym_workouts (id, user_id, started_at, duration_s, is_public, metadata) values
  ('eeeeeeee-eeee-eeee-eeee-eeee00000004', '00000000-0000-0000-0000-0000e0000001', '2026-07-06 06:00:00+00', 1800, false,
   '{"session_plan_id": "ffffffff-ffff-ffff-ffff-ffff00000001", "session_discipline": "Hatha yoga", "session_checkin": {"label": "Back", "score": 4}}'),
  ('eeeeeeee-eeee-eeee-eeee-eeee00000005', '00000000-0000-0000-0000-0000e0000001', '2026-07-07 06:00:00+00', 1800, true,
   '{"session_plan_id": "ffffffff-ffff-ffff-ffff-ffff00000002", "session_discipline": "Back pain rehab"}');

insert into runs (id, user_id, started_at, distance_m, duration_s, source, is_public, activity_type) values
  ('eeeeeeee-eeee-eeee-eeee-eeee00000003', '00000000-0000-0000-0000-0000e0000001', '2026-07-05 06:00:00+00', 10000, 3000, 'app', true, 'run');

-- The session keys are the owner's only (auth.uid() = user_id), so the reads
-- below run as the owner; the last block reads as another signed-in user.
set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000e0000001","role":"authenticated"}', true);

-- The timed session projects its real duration.
select is(
  (select (summary->>'duration_s')::int from activities where id = 'eeeeeeee-eeee-eeee-eeee-eeee00000001'),
  3600, 'activities: a timed gym workout projects duration_s');

-- The untimed one still carries the key, as null — a consumer must be able to
-- tell "no timer" from "zero seconds".
select ok(
  (select summary ? 'duration_s' from activities where id = 'eeeeeeee-eeee-eeee-eeee-eeee00000002'),
  'activities: an untimed gym workout still carries the duration_s key');

select is(
  (select summary->>'duration_s' from activities where id = 'eeeeeeee-eeee-eeee-eeee-eeee00000002'),
  null, 'activities: an untimed gym workout projects duration_s as null');

-- The lift branch keeps its existing keys …
select ok(
  (select summary ? 'volume_kg' and summary ? 'set_count' and summary ? 'title'
   from activities where id = 'eeeeeeee-eeee-eeee-eeee-eeee00000001'),
  'activities: the lift summary keeps title / set_count / volume_kg');

-- A follow-along session projects its plan link and discipline for the
-- exercise-calorie MET (migration 20280220130500), and not its check-in.
select is(
  (select summary->>'session_discipline' from activities where id = 'eeeeeeee-eeee-eeee-eeee-eeee00000004'),
  'Hatha yoga', 'activities: a session workout projects session_discipline');

select ok(
  (select summary->>'session_plan_id' = 'ffffffff-ffff-ffff-ffff-ffff00000001'
     and not summary ? 'session_checkin'
   from activities where id = 'eeeeeeee-eeee-eeee-eeee-eeee00000004'),
  'activities: a session workout projects session_plan_id and no check-in');

select ok(
  (select summary ? 'session_plan_id' and summary->>'session_plan_id' is null
     and summary->>'session_discipline' is null
   from activities where id = 'eeeeeeee-eeee-eeee-eeee-eeee00000001'),
  'activities: an ordinary gym workout projects the session keys as null');

-- … and the runs branch is untouched.
select is(
  (select (summary->>'duration_s')::int from activities where id = 'eeeeeeee-eeee-eeee-eeee-eeee00000003'),
  3000, 'activities: the runs branch still projects duration_s');

-- A public session read by someone else. gym_workouts' base RLS is owner-only
-- today (20270313_001), so a signed-in stranger sees no row at all; the view
-- still withholds the keys from any reader who can see the row and is not its
-- owner (a later public branch, a definer or service path). The table owner
-- bypasses RLS, so reading as it with another user's claims stands in for
-- that reader.
select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000e0000002","role":"authenticated"}', true);

select is(
  (select count(*)::int from activities where id = 'eeeeeeee-eeee-eeee-eeee-eeee00000005'),
  0, 'activities: a signed-in stranger reads no gym workout of another user (owner-only base RLS)');

reset role;

select ok(
  (select summary ? 'session_discipline' and summary->>'session_discipline' is null
     and summary->>'session_plan_id' is null
   from activities where id = 'eeeeeeee-eeee-eeee-eeee-eeee00000005'),
  'activities: a session read by anyone but its owner projects session_discipline and session_plan_id as null');

select is(
  (select count(*)::int from activities where id = 'eeeeeeee-eeee-eeee-eeee-eeee00000005'),
  1, 'activities: the reader above saw the row, so the null check is not vacuous');

select * from finish();

rollback;
