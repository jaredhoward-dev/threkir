-- Atomic owner merges into the prefs bags: merge_my_settings +
-- merge_my_device_settings (migration 20271021000002_atomic_prefs_merge.sql,
-- issue #1212).
--
-- Pins:
--   * a merge sets the named keys and leaves every other key as the row holds
--     it NOW — not as the caller last read it, which is the lost update a
--     client-side read-merge-write produced.
--   * a JSON-null value removes the key (the clients' applyPrefsChanges rule).
--   * a missing row is created (the insert arm; platform is NOT NULL on the
--     device table).
--   * the write is auth.uid()-scoped.
--   * a non-object delta is refused rather than written.
--   * anon has no execute grant.

begin;

select plan(24);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values
  ('dddddddd-dddd-dddd-dddd-dddddddddd01', 'authenticated', 'authenticated', 'owner@mms.local', '', now(), now()),
  ('dddddddd-dddd-dddd-dddd-dddddddddd02', 'authenticated', 'authenticated', 'other@mms.local', '', now(), now());

insert into user_settings (user_id, prefs) values
  ('dddddddd-dddd-dddd-dddd-dddddddddd01',
   jsonb_build_object('weekly_mileage_goal_m', 60, 'privacy_zones', jsonb_build_array(jsonb_build_object('lat', 1, 'lng', 2, 'radius_m', 200)))),
  ('dddddddd-dddd-dddd-dddd-dddddddddd02',
   jsonb_build_object('weekly_mileage_goal_m', 90));

insert into user_device_settings (user_id, device_id, platform, prefs) values
  ('dddddddd-dddd-dddd-dddd-dddddddddd01', 'device-mms', 'web',
   jsonb_build_object('theme', 'dark', 'keep_screen_on', true));

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"dddddddd-dddd-dddd-dddd-dddddddddd01","role":"authenticated"}';

-- 1-2. Two writers' deltas, applied one after the other, both survive: the
--      second merge applies to the bag the first left, not to a stale copy.
select merge_my_settings(jsonb_build_object('weekly_mileage_goal_m', 8150));
select merge_my_settings(jsonb_build_object('locale', 'en'));
select is(
  (select (prefs->>'weekly_mileage_goal_m') || '/' || (prefs->>'locale')
     from user_settings where user_id = 'dddddddd-dddd-dddd-dddd-dddddddddd01'),
  '8150/en', 'a later merge of another key keeps the earlier merge''s value');
select is(
  (select jsonb_array_length(prefs->'privacy_zones')
     from user_settings where user_id = 'dddddddd-dddd-dddd-dddd-dddddddddd01'),
  1, 'keys the delta does not name are left as the row holds them');

-- 3-4. A JSON null removes the key; the returned bag is the merged row.
select is(
  merge_my_settings(jsonb_build_object('locale', null, 'time_zone', 'UTC')) ? 'locale',
  false, 'the returned bag reflects the removal');
select is(
  (select (prefs ? 'locale')::text || '/' || (prefs->>'time_zone')
     from user_settings where user_id = 'dddddddd-dddd-dddd-dddd-dddddddddd01'),
  'false/UTC', 'a JSON-null value removes the key; the other key is set');

-- 5. Nested values are stored whole, not null-stripped.
select merge_my_settings(jsonb_build_object('hr_zones', jsonb_build_object('z1', null, 'z2', 140)));
select is(
  (select (prefs->'hr_zones') ? 'z1'
     from user_settings where user_id = 'dddddddd-dddd-dddd-dddd-dddddddddd01'),
  true, 'only top-level nulls remove; a nested null is part of the value');

-- 6. Another user's bag is untouched (read as superuser — RLS hides it).
reset role;
select is(
  (select prefs from user_settings where user_id = 'dddddddd-dddd-dddd-dddd-dddddddddd02'),
  jsonb_build_object('weekly_mileage_goal_m', 90), 'the merge is auth.uid()-scoped');

-- 7. A user with no row gets one.
set local role authenticated;
set local "request.jwt.claims" = '{"sub":"dddddddd-dddd-dddd-dddd-dddddddddd02","role":"authenticated"}';
delete from user_settings where user_id = 'dddddddd-dddd-dddd-dddd-dddddddddd02';
select merge_my_settings(jsonb_build_object('weight_unit', 'kg', 'gone', null));
select is(
  (select prefs from user_settings where user_id = 'dddddddd-dddd-dddd-dddd-dddddddddd02'),
  jsonb_build_object('weight_unit', 'kg'), 'a missing row is created from the delta, nulls dropped');

-- 8. A non-object delta is refused.
select throws_ok(
  $$ select merge_my_settings('[1,2]'::jsonb) $$,
  '22023', null, 'a non-object delta is refused');

-- 9-10. Device bag: same merge, other per-device prefs survive.
set local "request.jwt.claims" = '{"sub":"dddddddd-dddd-dddd-dddd-dddddddddd01","role":"authenticated"}';
select merge_my_device_settings('device-mms', jsonb_build_object('theme', 'light', 'keep_screen_on', null), 'web');
select is(
  (select prefs from user_device_settings
    where user_id = 'dddddddd-dddd-dddd-dddd-dddddddddd01' and device_id = 'device-mms'),
  jsonb_build_object('theme', 'light'), 'device merge sets and removes per the delta');
select merge_my_device_settings('device-mms', jsonb_build_object('map_style', 'outdoors'), 'web');
select is(
  (select prefs->>'theme' from user_device_settings
    where user_id = 'dddddddd-dddd-dddd-dddd-dddddddddd01' and device_id = 'device-mms'),
  'light', 'device merge keeps keys the delta does not name');

-- 11. An unprovisioned device row is created with the caller's platform.
select merge_my_device_settings('device-fresh', jsonb_build_object('theme', 'dark'), 'android', 'Pixel');
select is(
  (select platform || '/' || label || '/' || (prefs->>'theme') from user_device_settings
    where user_id = 'dddddddd-dddd-dddd-dddd-dddddddddd01' and device_id = 'device-fresh'),
  'android/Pixel/dark', 'an unprovisioned device row is created with platform + label');

-- 12-17. `run_goals` merges goal by goal (20280308100200), so a device holding
--        yesterday's goals cannot drop the goal another one added today.
select merge_my_settings('{"run_goals": {"a": {"period": "week", "run_count": 4}, "gone": null}}'::jsonb);
select is(
  (select prefs->'run_goals' from user_settings where user_id = 'dddddddd-dddd-dddd-dddd-dddddddddd01'),
  '{"a": {"period": "week", "run_count": 4}}'::jsonb, 'a first goal is stored, nulls dropped');
select merge_my_settings('{"run_goals": {"b": {"period": "month", "time_s": 36000}}}'::jsonb);
select is(
  (select prefs->'run_goals' from user_settings where user_id = 'dddddddd-dddd-dddd-dddd-dddddddddd01'),
  '{"a": {"period": "week", "run_count": 4}, "b": {"period": "month", "time_s": 36000}}'::jsonb,
  'a change naming one goal keeps the others');
select merge_my_settings('{"run_goals": {"a": {"period": "week", "time_s": 7200}}}'::jsonb);
select is(
  (select prefs->'run_goals'->'a' from user_settings where user_id = 'dddddddd-dddd-dddd-dddd-dddddddddd01'),
  '{"period": "week", "time_s": 7200}'::jsonb, 'a named goal is replaced whole, not merged field by field');
select merge_my_settings('{"run_goals": {"a": null}, "weekly_mileage_goal_m": 30000}'::jsonb);
select is(
  (select prefs->'run_goals' from user_settings where user_id = 'dddddddd-dddd-dddd-dddd-dddddddddd01'),
  '{"b": {"period": "month", "time_s": 36000}}'::jsonb, 'a goal set to null is removed on its own');
select is(
  (select prefs->>'weekly_mileage_goal_m' from user_settings where user_id = 'dddddddd-dddd-dddd-dddd-dddddddddd01'),
  '30000', 'the other keys of the same change are set');
select merge_my_settings('{"run_goals": null}'::jsonb);
select is(
  (select prefs ? 'run_goals' from user_settings where user_id = 'dddddddd-dddd-dddd-dddd-dddddddddd01'),
  false, 'a null setting still removes every goal');

-- 18-23. `new_weekly_goal` is decided on the server, never stored.
select merge_my_settings('{"weekly_mileage_goal_m": null, "run_goals": {"weekly": {"period": "week", "run_count": 3}}}'::jsonb);
select merge_my_settings(jsonb_build_object('new_weekly_goal', jsonb_build_object(
  'id', 'web1', 'distance_m', 30000.4, 'moved_id', 'mv1', 'if_taken', 'keep',
  'entry', '{"period": "week", "distance_m": 30000.4, "title": "Base"}'::jsonb,
  'extras', '{"period": "week", "title": "Base"}'::jsonb)));
select is(
  (select prefs - 'privacy_zones' - 'hr_zones' - 'time_zone' - 'weight_unit' from user_settings
    where user_id = 'dddddddd-dddd-dddd-dddd-dddddddddd01') - 'locale',
  '{"weekly_mileage_goal_m": 30000, "run_goals": {"weekly": {"period": "week", "title": "Base"}, "mv1": {"period": "week", "run_count": 3}}}'::jsonb,
  'with no figure set the goal becomes the weekly one, and a weekly entry held without a figure moves aside');
select is(
  (select prefs ? 'new_weekly_goal' from user_settings where user_id = 'dddddddd-dddd-dddd-dddd-dddddddddd01'),
  false, 'the request itself is never stored');
-- A second device still believing no weekly figure is set.
select merge_my_settings(jsonb_build_object('new_weekly_goal', jsonb_build_object(
  'id', 'phone1', 'distance_m', 45000, 'moved_id', 'mv2', 'if_taken', 'keep',
  'entry', '{"period": "week", "distance_m": 45000}'::jsonb, 'extras', null)));
select is(
  (select (prefs ->> 'weekly_mileage_goal_m') || '/' || (prefs -> 'run_goals' -> 'phone1' ->> 'distance_m')
     from user_settings where user_id = 'dddddddd-dddd-dddd-dddd-dddddddddd01'),
  '30000/45000', 'a figure already set is kept, and the late goal is a second one');
select merge_my_settings(jsonb_build_object('new_weekly_goal', jsonb_build_object(
  'id', 'old', 'distance_m', 20000, 'moved_id', 'mv3', 'if_taken', 'drop',
  'entry', '{"period": "week", "distance_m": 20000}'::jsonb, 'extras', null)));
select is(
  (select prefs -> 'run_goals' ? 'old' from user_settings where user_id = 'dddddddd-dddd-dddd-dddd-dddddddddd01'),
  false, 'an old copy of the figure is dropped when one is set');
select is(
  (select prefs ->> 'weekly_mileage_goal_m' from user_settings where user_id = 'dddddddd-dddd-dddd-dddd-dddddddddd01'),
  '30000', 'and never replaces it');
select merge_my_settings('{"new_weekly_goal": {"id": "x", "distance_m": -5, "entry": {}}}'::jsonb);
select is(
  (select prefs ->> 'weekly_mileage_goal_m' from user_settings where user_id = 'dddddddd-dddd-dddd-dddd-dddddddddd01'),
  '30000', 'a malformed request changes nothing');

-- 24. anon has no execute grant.
set local role anon;
set local "request.jwt.claims" = '{"role":"anon"}';
select throws_ok(
  $$ select merge_my_settings('{}'::jsonb) $$,
  '42501', null, 'anon cannot execute merge_my_settings');

select * from finish();

rollback;
