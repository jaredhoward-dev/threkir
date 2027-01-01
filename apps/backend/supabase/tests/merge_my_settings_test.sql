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
--   * a change applies in the order it was made, not the order it arrived
--     (20280818100000): for every key, every goal, a removal and a device bag,
--     whoever wrote the newer value, and whatever the device's clock says.

begin;

select plan(116);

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

-- ── In the order they were made (20280818100000) ────────────────────────────

reset role;
-- `p_ago` seconds ago on the server's clock, as a client that knows it sends it.
create function pg_temp.in_order(p_changes jsonb, p_ago numeric, p_id text default gen_random_uuid()::text, p_sent_ago numeric default 0)
returns jsonb language sql as $$
  select merge_my_settings_in_order(p_changes, p_id,
    settings_clock_us() - (p_ago * 1000000)::bigint, settings_clock_us() - (p_sent_ago * 1000000)::bigint, true);
$$;
-- The same from a device that numbers its changes, its clock trusted or not.
create function pg_temp.numbered(p_changes jsonb, p_ago numeric, p_line text, p_n bigint, p_certain boolean default true)
returns jsonb language sql as $$
  select merge_my_settings_in_order(p_changes, p_line || p_n,
    settings_clock_us() - (p_ago * 1000000)::bigint, settings_clock_us(), p_certain, p_line, p_n);
$$;
create function pg_temp.pref(p_key text) returns jsonb language sql as $$
  select prefs -> p_key from user_settings where user_id = auth.uid();
$$;
grant execute on all functions in schema pg_temp to authenticated;
insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values ('dddddddd-dddd-dddd-dddd-dddddddddd03', 'authenticated', 'authenticated', 'order@mms.local', '', now(), now());
set local role authenticated;
set local "request.jwt.claims" = '{"sub":"dddddddd-dddd-dddd-dddd-dddddddddd03","role":"authenticated"}';

select is(
  (pg_temp.in_order('{"privacy_default": "private", "locale": "fr"}', 10)) -> 'prefs',
  '{"privacy_default": "private", "locale": "fr"}'::jsonb, 'a change sent with its time is stored');
select is(
  (pg_temp.in_order('{"privacy_default": "public", "map_style": "dark"}', 60)) -> 'prefs',
  '{"privacy_default": "private", "locale": "fr", "map_style": "dark"}'::jsonb,
  'an older "public" that arrives late leaves "private", and its other key is stored');
select pg_temp.in_order('{"privacy_default": "followers"}', 5);
select is(pg_temp.pref('privacy_default'), '"followers"'::jsonb, 'a newer change replaces an older one');
select pg_temp.in_order('{"locale": null}', 4);
select pg_temp.in_order('{"locale": "de"}', 8);
select is(pg_temp.pref('locale'), null, 'a late change cannot bring back a key removed since');
select pg_temp.in_order('{"never_held": null}', 4);
select pg_temp.in_order('{"never_held": 1}', 8);
select is(pg_temp.pref('never_held'), null, 'nor one whose removal arrived first');

-- Clocks.
select ok(
  abs((pg_temp.in_order('{}', 0) ->> 'clock_us')::bigint - extract(epoch from clock_timestamp()) * 1000000) < 5000000,
  'every answer carries the clock');
select is(
  (pg_temp.in_order('{"theme": "dark"}', 0, 'c', 86400)) ? 'prefs', false,
  'a request sent on a clock a day behind is answered with the clock alone');
select is(
  (pg_temp.in_order('{"theme": "dark"}', -86400, 'c', -86400)) ? 'prefs', false, 'and so is one a day ahead');
select is(
  merge_my_settings_in_order('{"theme": "dark"}', 'c', settings_clock_us(), null) ? 'prefs', false,
  'and one that gives no time of sending');
select is(
  merge_my_settings_in_order('{"theme": "dark"}', 'c', null, settings_clock_us()) ? 'prefs', false,
  'or no time of change');
select is(
  merge_my_settings_in_order('{"theme": "dark"}', 'c', 9223372036854775807, -9223372036854775808) ? 'prefs', false,
  'the largest times are answered, not an error');
select is(pg_temp.pref('theme'), null, 'none of them stored anything');
select pg_temp.in_order('{"theme": "dark"}', -86400);
select pg_temp.in_order('{"theme": "light"}', 0);
select is(pg_temp.pref('theme'), '"light"'::jsonb, 'a change dated tomorrow counts as made now, so it locks nothing');

-- Released clients send no time: theirs counts as made when it arrives.
select merge_my_settings('{"theme": "auto"}');
select is(pg_temp.pref('theme'), '"auto"'::jsonb, 'a change without a time applies over one with a time');
select pg_temp.in_order('{"theme": "dark"}', 30);
select is(pg_temp.pref('theme'), '"auto"'::jsonb, 'and a late older one does not replace it');
select pg_temp.in_order('{"theme": "dark"}', 0);
select is(pg_temp.pref('theme'), '"dark"'::jsonb, 'and it locks nobody out');

-- Retries.
select pg_temp.in_order('{"theme": "light"}', 0);
select pg_temp.in_order('{"undo_window": 5}', 20, 'retry');
select pg_temp.in_order('{"undo_window": 9}', 10, 'newer');
select pg_temp.in_order('{"undo_window": 5}', 20, 'retry');
select is(pg_temp.pref('undo_window'), '9'::jsonb, 'a retry does not replace what was changed after it');

-- Goals.
select pg_temp.in_order('{"run_goals": {"a": {"period": "week", "run_count": 1}, "b": {"period": "week", "run_count": 2}}}', 20);
select pg_temp.in_order('{"run_goals": {"a": {"period": "week", "run_count": 9}}}', 10);
select pg_temp.in_order('{"run_goals": {"a": {"period": "week", "run_count": 5}, "b": null}}', 15);
select is(pg_temp.pref('run_goals'), '{"a": {"period": "week", "run_count": 9}}'::jsonb,
  'a late change loses the goal changed since and keeps its say over the other');
select pg_temp.in_order('{"run_goals": {"b": {"period": "week", "run_count": 2}}}', 18);
select is(pg_temp.pref('run_goals') ? 'b', false, 'a removed goal stays removed');
select pg_temp.in_order('{"run_goals": null}', 12);
select is(pg_temp.pref('run_goals'), '{"a": {"period": "week", "run_count": 9}}'::jsonb,
  'clearing every goal leaves one changed after the clear was made');
select pg_temp.in_order('{"run_goals": {"c": {"period": "week", "run_count": 3}}}', 14);
select is(pg_temp.pref('run_goals') ? 'c', false, 'and a goal made before the clear does not come back');
select pg_temp.in_order('{"run_goals": null}', 0);
select is(pg_temp.pref('run_goals'), null, 'a newer clear removes them all');

-- The weekly question.
create function pg_temp.ask(p_id text, p_m integer, p_ago numeric, p_change text) returns jsonb language sql as $$
  select pg_temp.in_order(jsonb_build_object('new_weekly_goal', jsonb_build_object(
    'id', p_id, 'distance_m', p_m, 'moved_id', p_id || 'm', 'if_taken', 'keep',
    'entry', jsonb_build_object('period', 'week', 'distance_m', p_m), 'extras', null)), p_ago, p_change);
$$;
select pg_temp.ask('w1', 30000, 0, 'ask-1');
select pg_temp.ask('w1', 30000, 0, 'ask-1');
select is(pg_temp.pref('weekly_mileage_goal_m'), '30000'::jsonb, 'a new weekly goal fills the figure');
select is(pg_temp.pref('run_goals'), '{}'::jsonb, 'and a retry does not file it a second time');
select pg_temp.in_order('{"weekly_mileage_goal_m": null}', 0);
select pg_temp.ask('w1', 30000, 0, 'ask-1');
select is(pg_temp.pref('weekly_mileage_goal_m'), null, 'nor bring it back once it was removed');
select pg_temp.ask('w2', 41000, 50, 'ask-2');
select is(pg_temp.pref('weekly_mileage_goal_m'), null, 'one made before the figure was cleared does not fill it');
select pg_temp.ask('w3', 42000, 0, 'ask-3');
select pg_temp.in_order('{"run_goals": {"w4": null}}', 0);
select pg_temp.ask('w4', 43000, 50, 'ask-4');
select is(pg_temp.pref('weekly_mileage_goal_m')::text || (pg_temp.pref('run_goals') ? 'w4')::text, '42000false',
  'one whose goal was removed since is dropped');

-- The device bag.
select merge_my_device_settings_in_order('dev-o', '{"theme": "dark", "run_goals": {"x": null}}', 'web', 'c',
  settings_clock_us() - 10000000, settings_clock_us());
select merge_my_device_settings_in_order('dev-o', '{"theme": "light", "map_style": "dark"}', 'web', 'c2',
  settings_clock_us() - 20000000, settings_clock_us());
select is((select prefs from user_device_settings where user_id = auth.uid() and device_id = 'dev-o'),
  '{"theme": "dark", "map_style": "dark", "run_goals": {"x": null}}'::jsonb,
  'a device bag keeps the newer value too, and has no goal rules');
select is(pg_temp.pref('theme'), '"light"'::jsonb, 'apart from the universal one');
select merge_my_device_settings('dev-o', '{"theme": "auto"}', 'web');
select is((select prefs ->> 'theme' from user_device_settings where user_id = auth.uid() and device_id = 'dev-o'),
  'auto', 'a released client still writes it');
select is(merge_my_device_settings_in_order('dev-o', '{"theme": "x"}', 'web', 'c', 1, 1) ? 'prefs', false,
  'a wrong clock stores nothing there either');
select throws_ok(
  $$ select merge_my_settings_in_order('[1]', 'c', settings_clock_us(), settings_clock_us()) $$,
  '22023', null, 'a non-object delta is refused in order too');

-- Every other writer of the bag.
update user_settings set prefs = prefs || '{"preferred_unit": "mi"}' where user_id = auth.uid();
select pg_temp.in_order('{"preferred_unit": "km"}', 30);
select is(pg_temp.pref('preferred_unit'), '"mi"'::jsonb, 'a value written straight to the row is timed as well');
update user_settings set prefs = prefs - 'preferred_unit' where user_id = auth.uid();
select pg_temp.in_order('{"preferred_unit": "km"}', 30);
select is(pg_temp.pref('preferred_unit'), null, 'and so is a removal');

reset role;
select set_config('app.consent_write', 'on', true);
insert into user_profiles (id, health_data_consent_at) values ('dddddddd-dddd-dddd-dddd-dddddddddd03', now())
  on conflict (id) do update set health_data_consent_at = now();
set local role authenticated;
select pg_temp.in_order('{"body_weight_kg": 70}', 0);
select withdraw_health_data_consent();
reset role;
select set_config('app.consent_write', 'on', true);
update user_profiles set health_data_consent_at = now() where id = 'dddddddd-dddd-dddd-dddd-dddddddddd03';
set local role authenticated;
select pg_temp.in_order('{"body_weight_kg": 71, "cycle_length_days": 30}', 20);
select is(pg_temp.pref('body_weight_kg')::text, null, 'a weight from before a withdrawal is not stored after it');
select is(pg_temp.pref('cycle_length_days')::text, null, 'nor a gated value the bag never held');

-- A device's own changes apply in the order it made them, whatever its clock.
select pg_temp.numbered('{"strava_auto_share": true}', -3600, 'phone', 1, false);
select pg_temp.numbered('{"strava_auto_share": false}', 20, 'phone', 2);
select is(pg_temp.pref('strava_auto_share'), 'false'::jsonb,
  'a change made after the clock was put right beats one made while it ran fast');
select is((pg_temp.numbered('{"strava_auto_share": true}', -3600, 'phone', 1, false)) -> 'not_applied',
  '["strava_auto_share"]'::jsonb, 'and a retry of the first is refused, and said so');
select is(pg_temp.pref('strava_auto_share'), 'false'::jsonb, 'leaving the second');
select pg_temp.numbered('{"locale": "fr"}', 0, 'phone', 3);
select pg_temp.numbered('{"locale": "de"}', 20, 'phone', 4);
select is(pg_temp.pref('locale'), '"de"'::jsonb, 'for any setting');
select pg_temp.numbered('{"locale": "es"}', 10, 'phone2', 9);
select is(pg_temp.pref('locale'), '"de"'::jsonb, 'another device''s number says nothing');

-- A device put back to an earlier state counts again from there.
select pg_temp.numbered('{"map_style": "dark"}', 60, 'restored', 50);
select is((pg_temp.numbered('{"map_style": "light"}', 0, 'restored', 7)) - 'prefs' - 'clock_us',
  '{"not_applied": ["map_style"], "line_n": 50}'::jsonb,
  'a number the device has passed is refused, and the answer says how far it had counted');
select is((pg_temp.numbered('{"map_style": "light"}', 0, 'renamed', 7)) -> 'not_applied', '[]'::jsonb,
  'under a new line its change is taken');
select is(pg_temp.pref('map_style'), '"light"'::jsonb, 'and stored');
select is((pg_temp.numbered('{"map_style": "dark"}', 30, 'renamed2', 6)) -> 'not_applied', '["map_style"]'::jsonb,
  'while one made earlier than what is held is still refused');

-- A time that cannot be trusted takes the narrower audience.
select merge_my_settings('{"privacy_default": "public", "discoverable_in_search": true, "strava_auto_share": true,
  "privacy_zones": [{"lat": 1, "lng": 0, "radius_m": 200}, {"lat": 2, "lng": 0, "radius_m": 200}]}');
select is((pg_temp.numbered('{"privacy_default": "private", "discoverable_in_search": false, "strava_auto_share": null,
    "privacy_zones": [{"lat": 2, "lng": 0, "radius_m": 200}, {"lat": 3, "lng": 0, "radius_m": 200}]}', 1000000000, 'slow', 1, false)) -> 'not_applied',
  '["privacy_zones"]'::jsonb, 'a "private" from a clock far behind is applied; a zone list joined with the one held is named');
select is(pg_temp.pref('privacy_default')::text || pg_temp.pref('discoverable_in_search')::text
    || coalesce(pg_temp.pref('strava_auto_share')::text, '-') || pg_temp.pref('privacy_zones')::text,
  '"private"false-[{"lat": 1, "lng": 0, "radius_m": 200}, {"lat": 2, "lng": 0, "radius_m": 200}, {"lat": 3, "lng": 0, "radius_m": 200}]', 'every narrower value is stored and no zone is lost');
select is((pg_temp.numbered('{"privacy_default": "public", "discoverable_in_search": true}', -60, 'fast', 1, false)) -> 'not_applied',
  '["privacy_default", "discoverable_in_search"]'::jsonb, 'a wider one from a clock running fast is refused and named');
select is(pg_temp.pref('privacy_default'), '"private"'::jsonb, 'and is not stored');
select is((pg_temp.numbered('{"privacy_default": "public"}', -60, 'fast', 2, true)) ->> 'not_applied',
  '["privacy_default"]', 'a time well ahead of the clock is not trusted whatever the client says');
select pg_temp.numbered('{"privacy_default": "followers"}', 0, 'fast', 3);
select is(pg_temp.pref('privacy_default'), '"followers"'::jsonb, 'and the runner can still widen it with a time that is known');

-- A narrowed result still holds what another device chose, whichever change of
-- this one comes next.
create function pg_temp.zones() returns text language sql as $$
  select string_agg(z ->> 'lat', ',' order by z ->> 'lat') from jsonb_array_elements(pg_temp.pref('privacy_zones')) z;
$$;
select merge_my_settings('{"privacy_default": "public", "privacy_zones": [{"lat": 1, "lng": 0, "radius_m": 200}]}');
select pg_temp.numbered('{"privacy_zones": [{"lat": 2, "lng": 0, "radius_m": 200}]}', 10, 'A', 5, false);
select is((pg_temp.numbered('{"privacy_zones": [{"lat": 2, "lng": 0, "radius_m": 200}]}', 10, 'A', 5, false)) -> 'not_applied',
  '["privacy_zones"]'::jsonb, 'an uncertain change sent again is answered as the first time');
select is(pg_temp.zones(), '1,2', 'and the other device''s zone is still there');
select pg_temp.numbered('{"privacy_zones": [{"lat": 2, "lng": 0, "radius_m": 200}]}', 10, 'A', 5, true);
select is(pg_temp.zones(), '1,2', 'also when its time is known by then');
select pg_temp.numbered('{"privacy_zones": [{"lat": 3, "lng": 0, "radius_m": 200}]}', 9, 'A', 6, false);
select is(pg_temp.zones(), '1,2,3', 'a second uncertain change narrows again');
select pg_temp.numbered('{"privacy_zones": []}', 3600, 'A', 7);
select is(pg_temp.zones(), '1,2,3', 'one known to be older than the other device''s does not remove it');
select pg_temp.numbered('{"privacy_zones": [{"lat": 4, "lng": 0, "radius_m": 200}]}', 0, 'A', 8);
select is(pg_temp.zones(), '4', 'a later one whose time is known replaces them all');
select pg_temp.numbered('{"privacy_default": "private"}', 10, 'A', 9, false);
select is((pg_temp.numbered('{"privacy_default": "public"}', 9, 'A', 10, false)) -> 'not_applied', '["privacy_default"]'::jsonb,
  'an uncertain "public" after an uncertain "private" is refused');
select is(pg_temp.pref('privacy_default'), '"private"'::jsonb, 'and stays private');
select pg_temp.numbered('{"privacy_default": "public"}', 0, 'A', 11);
select is(pg_temp.pref('privacy_default'), '"public"'::jsonb, 'until the runner widens it at a known time');
select pg_temp.numbered('{"privacy_default": "private"}', 0, 'A', 12);
select pg_temp.numbered('{"privacy_default": "followers"}', 20, 'A', 13, false);
select is(pg_temp.pref('privacy_default'), '"followers"'::jsonb,
  'over its own change at a known time a device''s next one applies, sure of its time or not');
select merge_my_settings('{"privacy_zones": []}');
select pg_temp.numbered('{"privacy_zones": [{"lat": 4, "lng": 0, "radius_m": 200}]}', 0, 'A', 8, false);
select is(pg_temp.zones(), null, 'a zone another device has removed since does not come back with a late retry');
select pg_temp.numbered('{"privacy_zones": [{"lat": 5, "lng": 0, "radius_m": 200}]}', 0, 'A', 14, false);
select merge_my_settings('{"privacy_zones": []}');
select pg_temp.numbered('{"privacy_zones": [{"lat": 5, "lng": 0, "radius_m": 200}]}', 0, 'A', 14, false);
select is(pg_temp.zones(), null, 'nor with a retry of an uncertain one');

-- Zones sent with the list they were edited from: only what was done to them
-- is applied, in any order and however old the copy was.
create function pg_temp.zs(variadic p_lats int[]) returns jsonb language sql as $$
  select coalesce(jsonb_agg(jsonb_build_object('lat', l, 'lng', 0, 'radius_m', 200)), '[]') from unnest(p_lats) l where l > 0;
$$;
create function pg_temp.edit(p_from jsonb, p_to jsonb, p_ago numeric, p_line text, p_n bigint, p_certain boolean default true,
  p_id text default null) returns jsonb language sql as $$
  select merge_my_settings_in_order(jsonb_build_object('privacy_zones', p_to, 'privacy_zones_from', p_from),
    coalesce(p_id, p_line || p_n), settings_clock_us() - (p_ago * 1000000)::bigint, settings_clock_us(), p_certain, p_line, p_n);
$$;
select merge_my_settings(jsonb_build_object('privacy_zones', pg_temp.zs(1)));
select pg_temp.edit(pg_temp.zs(1), pg_temp.zs(1, 7), 0, 'zB', 1);
select is(pg_temp.edit(pg_temp.zs(1), pg_temp.zs(1, 8), 0, 'zA', 1) -> 'not_applied', '[]'::jsonb,
  'a zone added to an old copy of the list is stored');
select is(pg_temp.zones(), '1,7,8', 'and erases no zone added elsewhere meanwhile');
select is(pg_temp.pref('privacy_zones_from'), null, 'the list it was edited from is not stored');
select pg_temp.edit(pg_temp.zs(1, 7), pg_temp.zs(7), 3600, 'zA', 2);
select is(pg_temp.zones(), '7,8', 'a removal made an hour ago removes its zone and no other');
select is(pg_temp.edit(pg_temp.zs(7), pg_temp.zs(9), 50, 'zC', 1, false) -> 'not_applied', '[]'::jsonb,
  'and so does one whose time is a guess');
select is(pg_temp.zones(), '8,9', 'with the zone it added');
select pg_temp.edit(pg_temp.zs(7, 8), pg_temp.zs(8, 6), 0, 'zB', 2);
select is(pg_temp.zones(), '6,8,9', 'a zone edited here and removed there is kept as edited');
select pg_temp.edit(pg_temp.zs(8, 9), pg_temp.zs(8, 9, 5), 0, 'zB', 3);
select pg_temp.edit(pg_temp.zs(5, 8), pg_temp.zs(8), 0, 'zA', 3);
select is(pg_temp.edit(pg_temp.zs(8, 9), pg_temp.zs(8, 9, 5), 0, 'zB', 3) -> 'not_applied', '["privacy_zones"]'::jsonb,
  'an edit sent again after its zone was removed is answered, and says so');
select is(pg_temp.zones(), '6,8,9', 'and does not bring it back');
select pg_temp.edit('[{"lat": 6, "lng": 0, "radius_m": 200.0}, {"lat": 8, "lng": 0, "radius_m": 200}, {"lat": 9, "lng": 0, "radius_m": 200}]',
  'null', 0, 'zA', 4);
select is(pg_temp.pref('privacy_zones'), '[]'::jsonb, 'every zone it knew can be cleared');
select pg_temp.edit('[]', '[{"lat": 3, "lng": 0}, {"lat": 4, "lng": 0, "radius_m": 50}]', 0, 'zA', 5);
select pg_temp.edit('[{"lat": 3, "lng": 0, "radius_m": 100}, {"lat": 4, "lng": 0, "radius_m": 100}]', '[]', 0, 'zA', 6);
select is(pg_temp.zones(), null, 'a zone stored under the smallest radius is the one shown at it');
select throws_ok(
  $$ select pg_temp.edit('[]', '[{"lat": "x", "lng": 0}]', 0, 'zA', 7) $$, '22023', null, 'a malformed zone is still refused');
select pg_temp.edit('[]', pg_temp.zs(2), 0, 'zA', 8);
select merge_my_settings(jsonb_build_object('privacy_zones', pg_temp.zs(3)));
select is(pg_temp.zones(), '3', 'a released client still replaces the whole list');

-- A change at an uncertain time does not refuse what may be newer.
reset role;
delete from private.settings_change_times where user_id = 'dddddddd-dddd-dddd-dddd-dddddddddd03';
set local role authenticated;
select pg_temp.numbered('{"privacy_default": "public", "body_weight_kg": 70}', 1000, 'uB', 1);
select pg_temp.numbered('{"privacy_default": "followers", "body_weight_kg": 71}', 0, 'uB', 2, false);
select is((pg_temp.numbered('{"privacy_default": "private", "body_weight_kg": null}', 300, 'uC', 1)) -> 'not_applied', '[]'::jsonb,
  '"private" and a removed weight made before it arrived are not refused');
select is(pg_temp.pref('privacy_default')::text || coalesce(pg_temp.pref('body_weight_kg')::text, '-'), '"private"-', 'and are stored');
select is((pg_temp.numbered('{"privacy_default": "public"}', 200, 'uD', 1)) -> 'not_applied', '["privacy_default"]'::jsonb,
  'a wider one is');
select pg_temp.numbered('{"privacy_default": "followers"}', 0, 'uB', 3);
select is(pg_temp.pref('privacy_default'), '"followers"'::jsonb, 'and a widening at a known time follows it');
select pg_temp.numbered('{"strava_auto_share": true}', 100, 'uB', 4);
select pg_temp.numbered('{"strava_auto_share": true}', 0, 'uB', 5, false);
select is((pg_temp.numbered('{"strava_auto_share": false}', 300, 'uC', 2)) -> 'not_applied', '["strava_auto_share"]'::jsonb,
  'one older than the earliest it can have been made is refused');

-- What was not applied is named.
select pg_temp.in_order('{"said": 1, "same": 1}', 5);
select is((pg_temp.in_order('{"said": 2, "same": 1, "other": 3}', 50)) -> 'not_applied', '["said"]'::jsonb,
  'a key that lost is named, one that already holds the value and one applied are not');
select pg_temp.in_order('{"run_goals": {"n": {"period": "week", "run_count": 1}}}', 5);
select is((pg_temp.in_order('{"run_goals": {"n": {"period": "week", "run_count": 2}}}', 50)) -> 'not_applied',
  '["run_goals"]'::jsonb, 'and so is a goal that lost');

-- A weekly goal made offline while the other figure was cleared elsewhere.
create temp table made_at as select settings_clock_us() as us;
select merge_my_settings('{"weekly_mileage_goal_m": 30000}');
select merge_my_settings('{"weekly_mileage_goal_m": null}');
select is((pg_temp.ask('w9', 50000, (select (settings_clock_us() - us) / 1000000.0 from made_at), 'ask-9')) -> 'not_applied', '[]'::jsonb, 'it is kept');
select is(coalesce(pg_temp.pref('weekly_mileage_goal_m')::text, '-') || (pg_temp.pref('run_goals') -> 'w9' ->> 'distance_m'),
  '-50000', 'under its own id, with the cleared figure left cleared');

select count(pg_temp.in_order('{"undo_window": 5}', 0)) from generate_series(1, 60);

-- Out of reach, and gone with the account.
select throws_ok($$ select * from private.settings_change_times $$, '42501', null, 'a runner cannot read the times');
select throws_ok(
  $$ select private.merge_settings_in_order('dddddddd-dddd-dddd-dddd-dddddddddd01', null, '{}', null, null, null, null, null, null, null) $$,
  '42501', null, 'nor merge into another account');
reset role;
select is(
  (select count(*) from jsonb_object_keys(private.settings_times_with('{}',
     (select array_agg('k' || i) from generate_series(1, 1500) i), 1))),
  1000::bigint, 'the times kept are bounded');
delete from user_device_settings where user_id = 'dddddddd-dddd-dddd-dddd-dddddddddd03' and device_id = 'dev-o';
select is((select count(*) from private.settings_change_times t, jsonb_object_keys(t.times) k
  where t.user_id = 'dddddddd-dddd-dddd-dddd-dddddddddd03' and t.bag = 'universal' and k like 'answered/%'),
  50::bigint, 'only the newest answered changes are remembered');
select is(
  (select string_agg(bag, ',') from private.settings_change_times where user_id = 'dddddddd-dddd-dddd-dddd-dddddddddd03'),
  'universal', 'removing a device removes its times');
delete from auth.users where id = 'dddddddd-dddd-dddd-dddd-dddddddddd03';
select is(
  (select count(*) from private.settings_change_times where user_id = 'dddddddd-dddd-dddd-dddd-dddddddddd03'),
  0::bigint, 'deleting the account removes them all');

-- anon has no execute grant.
set local role anon;
set local "request.jwt.claims" = '{"role":"anon"}';
select throws_ok(
  $$ select merge_my_settings('{}'::jsonb) $$,
  '42501', null, 'anon cannot execute merge_my_settings');
select throws_ok(
  $$ select merge_my_settings_in_order('{}'::jsonb, 'c', 1, 1) $$,
  '42501', null, 'nor merge_my_settings_in_order');

select * from finish();

rollback;
