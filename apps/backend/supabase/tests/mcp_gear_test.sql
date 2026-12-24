-- Pins migration 20280412100000 (decisions § 3198): a connected app lists the
-- runner's shoes and bikes, adds one, retires one and tags a run with one.
--
--   1. mcp_list_gear returns the runner's own items, notes never, another
--      runner's never. A run from another service is left out of the distance
--      and the count, and the item says only that some runs are not included.
--   2. mcp_add_gear inserts one item for the caller, never as the default; a
--      repeated request_id answers the first reply and adds nothing.
--   3. mcp_tag_run_gear moves the item's distance exactly as the app's view
--      does when no run from another service is tagged, a repeat changes
--      nothing, and the undo puts it back.
--   4. Ownership is the database's: another runner's run or item, and a run
--      from another service, are refused.
--   5. mcp_retire_gear sets and clears retired_at, keeps the distance, and a
--      retired item is not put on a run; taking one off answers no undo.
--   6. Each rule is refused under MCPV1: no runner yes, an unknown field, a
--      bad kind, name, date or target; 10 items a run; 100 items held.
--   7. Changes stop at 30 a UTC day.
--   8. mcp_gear off refuses all four; mcp_gear_edit off refuses retire and
--      tag and leaves list and add; a revoked session refuses; neither
--      `authenticated` nor `anon` can call any of them, and the connector
--      role still cannot touch the tables.
--   9. An app approved on consent page 2, which named no shoe or bike, is
--      refused all four with both switches on (decisions § 3189).
begin;
select plan(67);
-- What each consent page opens in general is mcp_consent_page_test.sql's subject.
select tests.connector_on_newest_page();
-- Which level refuses each write is mcp_app_levels_test.sql's subject.
create or replace function private.mcp_app_level() returns text
  language sql stable security definer set search_path = '' as $$ select 'edit'::text $$;

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values
  ('41200000-0000-4000-8000-0000000000a1', 'authenticated', 'authenticated', 'a@mcpgear.local', '', now(), now()),
  ('41200000-0000-4000-8000-0000000000b2', 'authenticated', 'authenticated', 'b@mcpgear.local', '', now(), now());

select tests.confirm_consent();

insert into private.feature_flags (name, enabled) values ('mcp_gear', true), ('mcp_gear_edit', true)
  on conflict (name) do update set enabled = true;

insert into auth.sessions (id, user_id, created_at, updated_at)
values ('41200000-0000-4000-8000-00000000005a', '41200000-0000-4000-8000-0000000000a1', now(), now());

insert into runs (id, user_id, started_at, distance_m, duration_s, source) values
  ('41200000-0000-4000-8000-000000000001', '41200000-0000-4000-8000-0000000000a1', now() - interval '1 day', 5000, 1500, 'app'),
  ('41200000-0000-4000-8000-000000000002', '41200000-0000-4000-8000-0000000000a1', now() - interval '2 days', 7500, 2400, 'app'),
  ('41200000-0000-4000-8000-000000000003', '41200000-0000-4000-8000-0000000000a1', now() - interval '3 days', 10000, 3000, 'strava'),
  ('41200000-0000-4000-8000-000000000004', '41200000-0000-4000-8000-0000000000b2', now() - interval '1 day', 6000, 1800, 'app');

insert into gear (id, owner_id, kind, name, notes, target_distance_m) values
  ('41200000-0000-4000-8000-0000000000e1', '41200000-0000-4000-8000-0000000000a1', 'shoe', 'Old pair', 'left heel worn', 9000),
  ('41200000-0000-4000-8000-0000000000e2', '41200000-0000-4000-8000-0000000000b2', 'bike', 'B bike', null, null);
insert into run_gear (run_id, gear_id) values
  ('41200000-0000-4000-8000-000000000003', '41200000-0000-4000-8000-0000000000e1')
  on conflict do nothing;

create temporary table mcpgear (k text primary key, v jsonb) on commit drop;
grant all on mcpgear to mcp_connector;
grant usage on schema extensions to mcp_connector;

set local role mcp_connector;
set local "request.jwt.claims" = '{"sub":"41200000-0000-4000-8000-0000000000a1","role":"mcp_connector","session_id":"41200000-0000-4000-8000-00000000005a","client_id":"c1"}';

-- ── 1. Read ──
insert into mcpgear values ('list', mcp_list_gear());
select is((select jsonb_array_length(v) from mcpgear where k = 'list'), 1, 'only the caller''s items are listed');
select is((select (v -> 0 -> 'total_distance_m', v -> 0 -> 'run_count', v -> 0 -> 'some_runs_not_included')::text from mcpgear where k = 'list'),
  '(0,0,true)', 'a tagged run from another service is not counted, and the item says some runs are left out');
select unalike((select v::text from mcpgear where k = 'list'), '%10000%', 'its distance is nowhere in the reply');
select is((select array_agg(key order by key) from mcpgear, jsonb_object_keys(v -> 0) key where k = 'list'),
  array['brand', 'details_withheld', 'gear_id', 'is_default', 'kind', 'model', 'name', 'purchased_at', 'retired', 'retired_at',
        'run_count', 'some_runs_not_included', 'target_distance_m', 'total_distance_m'],
  'an item carries these fields and no notes');

-- ── 2. Add ──
insert into mcpgear values ('add', mcp_add_gear(
  '{"request_id":"req-gear-0001","runner_agreed":true,"kind":"shoe","name":" Road pair ","brand":"Acme","purchased_at":"2025-01-10","target_distance_m":800000}'));
select is((select v -> 'gear' ->> 'name' from mcpgear where k = 'add'), 'Road pair', 'the item is stored trimmed');
select is((select (v -> 'gear' -> 'total_distance_m', v -> 'gear' -> 'run_count', v -> 'gear' -> 'is_default', v -> 'repeated')::text
             from mcpgear where k = 'add'), '(0,0,false,false)', 'a new item has no runs and is not the default');
select is(
  mcp_add_gear('{"request_id":"req-gear-0001","runner_agreed":true,"kind":"shoe","name":" Road pair ","brand":"Acme","purchased_at":"2025-01-10","target_distance_m":800000}')
    - 'repeated',
  (select v - 'repeated' from mcpgear where k = 'add'), 'a repeated request_id answers the first reply');
select throws_ok($$ select mcp_add_gear('{"request_id":"req-gear-0001","runner_agreed":true,"kind":"bike","name":"Other"}') $$,
  'MCPV1', null, 'the same request_id for another item is refused');

reset role;
select is((select count(*)::int from gear where owner_id = '41200000-0000-4000-8000-0000000000a1'), 2, 'the repeat added no row');
select is((select (owner_id, is_default, notes is null)::text from gear where name = 'Road pair'),
  '(41200000-0000-4000-8000-0000000000a1,f,t)', 'the row is the caller''s, not the default, with no notes');
insert into mcpgear select 'id', to_jsonb(id) from gear where name = 'Road pair';
set local role mcp_connector;

-- ── 3. Tag: the mileage follows ──
insert into mcpgear select 'tag1', mcp_tag_run_gear(jsonb_build_object(
  'runner_agreed', true, 'run_id', '41200000-0000-4000-8000-000000000001', 'gear_id', v)) from mcpgear where k = 'id';
insert into mcpgear select 'tag2', mcp_tag_run_gear(jsonb_build_object(
  'runner_agreed', true, 'run_id', '41200000-0000-4000-8000-000000000002', 'gear_id', v, 'tagged', true)) from mcpgear where k = 'id';
select is((select (v -> 'changed', v -> 'gear' -> 'total_distance_m', v -> 'gear' -> 'run_count')::text from mcpgear where k = 'tag2'),
  '(true,12500,2)', 'two tagged runs: the distance is their sum');
reset role;
select is((select (total_distance_m, run_count)::text from gear_with_distance where name = 'Road pair'), '(12500,2)',
  'with no run from another service tagged, the app''s own view shows the same figure');
select is((select v -> 'gear' -> 'some_runs_not_included' from mcpgear where k = 'tag2'), 'false'::jsonb, 'and nothing is said to be left out');
set local role mcp_connector;
select is((select mcp_tag_run_gear(jsonb_build_object(
  'runner_agreed', true, 'run_id', '41200000-0000-4000-8000-000000000002', 'gear_id', v)) -> 'changed' from mcpgear where k = 'id'),
  'false'::jsonb, 'tagging a tagged run changes nothing');
select is((select (mcp_tag_run_gear((select v -> 'undo' from mcpgear where k = 'tag2') || '{"runner_agreed":true}')
                    -> 'gear' -> 'total_distance_m')), '5000'::jsonb, 'the undo takes the run off and the distance follows');
select is(jsonb_array_length(mcp_tag_run_gear(
  '{"runner_agreed":true,"run_id":"41200000-0000-4000-8000-000000000001","gear_id":"41200000-0000-4000-8000-0000000000e1"}')
    -> 'run_gear_ids'), 2, 'a second item on the run leaves the first in place');
select is((select (g ->> 'total_distance_m', g ->> 'run_count', g ->> 'some_runs_not_included')::text
             from mcpgear, jsonb_array_elements(mcp_list_gear()) g where k = 'id' and g ->> 'name' = 'Old pair'),
  '(5000,1,true)', 'an item with both kinds of run counts only the ones a connected app can read');
reset role;
select is((select (total_distance_m, run_count)::text from gear_with_distance where name = 'Old pair'), '(15000,2)',
  'while the app counts both');
set local role mcp_connector;

-- ── 4. Ownership ──
select throws_ok($$ select mcp_tag_run_gear('{"runner_agreed":true,"run_id":"41200000-0000-4000-8000-000000000004","gear_id":"41200000-0000-4000-8000-0000000000e1"}') $$,
  'MCPV1', null, 'another runner''s run is refused');
select throws_ok($$ select mcp_tag_run_gear('{"runner_agreed":true,"run_id":"41200000-0000-4000-8000-000000000001","gear_id":"41200000-0000-4000-8000-0000000000e2"}') $$,
  'MCPV1', null, 'another runner''s item is refused');
select throws_ok($$ select mcp_tag_run_gear('{"runner_agreed":true,"run_id":"41200000-0000-4000-8000-000000000003","gear_id":"41200000-0000-4000-8000-0000000000e1","tagged":false}') $$,
  'MCPV1', null, 'a run from another service is refused, to take a tag off as well');
select throws_ok($$ select mcp_retire_gear('{"runner_agreed":true,"gear_id":"41200000-0000-4000-8000-0000000000e2"}') $$,
  'MCPV1', null, 'another runner''s item cannot be retired');
reset role;
select is((select (count(*) filter (where gear_id = '41200000-0000-4000-8000-0000000000e2'),
                   count(*) filter (where run_id = '41200000-0000-4000-8000-000000000004'),
                   count(*) filter (where run_id = '41200000-0000-4000-8000-000000000003'))::text from run_gear),
  '(0,0,1)', 'none of the refusals wrote or removed a tag');
select is((select retired_at from gear where id = '41200000-0000-4000-8000-0000000000e2'), null, 'the other runner''s item is untouched');
set local role mcp_connector;

-- ── 5. Retire ──
insert into mcpgear select 'retire', mcp_retire_gear(jsonb_build_object('runner_agreed', true, 'gear_id', v)) from mcpgear where k = 'id';
select is((select (v -> 'changed', v -> 'gear' -> 'retired', v -> 'gear' -> 'total_distance_m', v -> 'undo' -> 'retired')::text
             from mcpgear where k = 'retire'), '(true,true,5000,false)', 'retiring keeps the distance and names the undo');
select is((select mcp_retire_gear(jsonb_build_object('runner_agreed', true, 'gear_id', v)) -> 'changed' from mcpgear where k = 'id'),
  'false'::jsonb, 'retiring a retired item changes nothing');
select throws_ok(
  format($$ select mcp_tag_run_gear('{"runner_agreed":true,"run_id":"41200000-0000-4000-8000-000000000002","gear_id":%s}') $$,
         (select v::text from mcpgear where k = 'id')),
  'MCPV1', null, 'a retired item is not put on a run');
select is((select mcp_retire_gear((select v -> 'undo' from mcpgear where k = 'retire') || '{"runner_agreed":true}') -> 'gear' -> 'retired_at'),
  'null'::jsonb, 'the undo brings it back');

select lives_ok($$ select mcp_retire_gear('{"runner_agreed":true,"gear_id":"41200000-0000-4000-8000-0000000000e1"}') $$,
  'an item still on a run can be retired');
insert into mcpgear values ('untag', mcp_tag_run_gear(
  '{"runner_agreed":true,"run_id":"41200000-0000-4000-8000-000000000001","gear_id":"41200000-0000-4000-8000-0000000000e1","tagged":false}'));
select is((select (v -> 'changed', v -> 'undo', v ->> 'undo_note' like '%bring it back with retire_gear%')::text from mcpgear where k = 'untag'),
  '(true,null,t)', 'taking a retired item off a run answers no undo, and says how to put it back');
select throws_ok($$ select mcp_tag_run_gear('{"runner_agreed":true,"run_id":"41200000-0000-4000-8000-000000000001","gear_id":"41200000-0000-4000-8000-0000000000e1","tagged":true}') $$,
  'MCPV1', null, 'because putting it straight back is refused');
select is((select mcp_tag_run_gear((select v -> 'undo' from mcpgear where k = 'tag1') || '{"runner_agreed":true}') -> 'undo_note'),
  'null'::jsonb, 'an item in use that is taken off answers an undo and no note');
select lives_ok($$ select mcp_retire_gear('{"runner_agreed":true,"gear_id":"41200000-0000-4000-8000-0000000000e1","retired":false}') $$,
  'and the retired item comes back');

-- ── 6. Refusals ──
select throws_ok($$ select mcp_add_gear('{"request_id":"req-gear-0002","kind":"shoe","name":"X"}') $$,
  'MCPV1', null, 'no runner yes');
select throws_ok($$ select mcp_add_gear('{"request_id":"req-gear-0003","runner_agreed":true,"kind":"shoe","name":"X","is_default":true}') $$,
  'MCPV1', 'This change has no field "is_default".', 'a field outside the list is refused by name');
select throws_ok($$ select mcp_add_gear('{"request_id":"req-gear-0004","runner_agreed":true,"kind":"shoe","name":"X","owner_id":"41200000-0000-4000-8000-0000000000b2"}') $$,
  'MCPV1', 'This change has no field "owner_id".', 'the owner cannot be named');
select throws_ok($$ select mcp_add_gear('{"request_id":"req-gear-0005","runner_agreed":true,"kind":"skates","name":"X"}') $$,
  'MCPV1', null, 'a kind the app does not have');
select throws_ok($$ select mcp_add_gear('{"request_id":"req-gear-0006","runner_agreed":true,"kind":"shoe","name":"  "}') $$,
  'MCPV1', null, 'a blank name');
select throws_ok($$ select mcp_add_gear('{"request_id":"req-gear-0007","runner_agreed":true,"kind":"shoe","name":"X","purchased_at":"2027-02-30"}') $$,
  'MCPV1', null, 'a date that does not exist');
select throws_ok($$ select mcp_add_gear('{"request_id":"req-gear-0008","runner_agreed":true,"kind":"shoe","name":"X","target_distance_m":5}') $$,
  'MCPV1', null, 'a target under a kilometre');
select throws_ok($$ select mcp_retire_gear('{"runner_agreed":true,"gear_id":"41200000-0000-4000-8000-0000000000e1","delete":true}') $$,
  'MCPV1', 'This change has no field "delete".', 'retire takes nothing but the item and the state');
select throws_ok(
  format($$ select mcp_add_gear('{"request_id":"req-gear-0010","runner_agreed":true,"kind":"shoe","name":"X","purchased_at":"%s"}') $$,
         ((now() at time zone 'utc')::date + 3)::text),
  'MCPV1', 'purchased_at is a past date.', 'a date still to come');
select throws_ok($$ select mcp_add_gear('{"request_id":"req-gear-0011","runner_agreed":true,"kind":"shoe","name":"X","purchased_at":"1969-12-31"}') $$,
  'MCPV1', 'purchased_at is a past date.', 'a date before 1970');

reset role;
insert into gear (id, owner_id, kind, name)
  select ('41200000-0000-4000-8000-0000000100' || lpad(n::text, 2, '0'))::uuid, '41200000-0000-4000-8000-0000000000a1', 'shoe', 'Pair ' || n
    from generate_series(1, 10) n;
insert into run_gear (run_id, gear_id)
  select '41200000-0000-4000-8000-000000000002', ('41200000-0000-4000-8000-0000000100' || lpad(n::text, 2, '0'))::uuid
    from generate_series(1, 10) n;
set local role mcp_connector;
select throws_ok(
  format($$ select mcp_tag_run_gear('{"runner_agreed":true,"run_id":"41200000-0000-4000-8000-000000000002","gear_id":%s}') $$,
         (select v::text from mcpgear where k = 'id')),
  'MCPV1', 'A run carries at most 10 shoes and bikes.', 'an eleventh item on one run');
select lives_ok($$ select mcp_tag_run_gear('{"runner_agreed":true,"run_id":"41200000-0000-4000-8000-000000000002","gear_id":"41200000-0000-4000-8000-000000010001","tagged":false}') $$,
  'a full run can still have one taken off');

reset role;
insert into gear (owner_id, kind, name)
  select '41200000-0000-4000-8000-0000000000a1', 'bike', 'Bike ' || n
    from generate_series(1, 100 - (select count(*)::int from gear where owner_id = '41200000-0000-4000-8000-0000000000a1')) n;
set local role mcp_connector;
select throws_ok($$ select mcp_add_gear('{"request_id":"req-gear-0012","runner_agreed":true,"kind":"shoe","name":"One too many"}') $$,
  'MCPV1', 'A runner can hold at most 100 shoes and bikes; they can delete one in Threkir first.', 'a 101st item');
reset role;
delete from gear where owner_id = '41200000-0000-4000-8000-0000000000a1' and name = 'Bike 1';
set local role mcp_connector;
select is(mcp_add_gear('{"request_id":"req-gear-0013","runner_agreed":true,"kind":"shoe","name":"The hundredth"}') -> 'gear' ->> 'name',
  'The hundredth', 'with 99 held, one more is added');

-- ── 7. The daily cap ──
reset role;
delete from rate_limits where user_id = '41200000-0000-4000-8000-0000000000a1';
set local role mcp_connector;
select lives_ok($$ select mcp_retire_gear('{"runner_agreed":true,"gear_id":"41200000-0000-4000-8000-0000000000e1","retired":false}')
                     from generate_series(1, 30) $$, '30 changes in a day go through');
select throws_ok($$ select mcp_retire_gear('{"runner_agreed":true,"gear_id":"41200000-0000-4000-8000-0000000000e1","retired":false}') $$,
  'MCPL1', null, 'the 31st is refused');

-- ── 8. Switch, session, grants ──
reset role;
delete from rate_limits where user_id = '41200000-0000-4000-8000-0000000000a1';
update private.feature_flags set enabled = false where name = 'mcp_gear';
set local role mcp_connector;
select throws_ok($$ select mcp_list_gear() $$, 'MCPF1', 'Shoes and bikes are not switched on for connected apps.',
  'with the switch off the read is refused');
select throws_ok($$ select mcp_add_gear('{"request_id":"req-gear-0009","runner_agreed":true,"kind":"shoe","name":"X"}') $$,
  'MCPF1', null, 'and the add');
select throws_ok($$ select mcp_retire_gear('{"runner_agreed":true,"gear_id":"41200000-0000-4000-8000-0000000000e1"}') $$,
  'MCPF1', null, 'and the retire');
select throws_ok($$ select mcp_tag_run_gear('{"runner_agreed":true,"run_id":"41200000-0000-4000-8000-000000000001","gear_id":"41200000-0000-4000-8000-0000000000e1"}') $$,
  'MCPF1', null, 'and the tag');
select throws_ok($$ select id from gear $$, '42501', null, 'the connector role holds no grant on the table itself');

reset role;
update private.feature_flags set enabled = (name = 'mcp_gear') where name in ('mcp_gear', 'mcp_gear_edit');
set local role mcp_connector;
select throws_ok($$ select mcp_retire_gear('{"runner_agreed":true,"gear_id":"41200000-0000-4000-8000-0000000000e1"}') $$,
  'MCPF1', 'Retiring a shoe or a bike, and setting which one a run used, are not switched on for connected apps.',
  'with only the edit switch off, retire is refused');
select throws_ok($$ select mcp_tag_run_gear('{"runner_agreed":true,"run_id":"41200000-0000-4000-8000-000000000001","gear_id":"41200000-0000-4000-8000-0000000000e1"}') $$,
  'MCPF1', null, 'and tag');
select lives_ok($$ select mcp_list_gear() $$, 'while the list still answers');
reset role;
select is((select (retired_at is null, (select count(*) from run_gear where gear_id = g.id and run_id = '41200000-0000-4000-8000-000000000001'))::text
             from gear g where id = '41200000-0000-4000-8000-0000000000e1'), '(t,0)', 'and neither refusal changed the item');
update private.feature_flags set enabled = (name = 'mcp_gear_edit') where name in ('mcp_gear', 'mcp_gear_edit');
set local role mcp_connector;
select throws_ok($$ select mcp_retire_gear('{"runner_agreed":true,"gear_id":"41200000-0000-4000-8000-0000000000e1"}') $$,
  'MCPF1', 'Shoes and bikes are not switched on for connected apps.', 'the edit switch alone opens nothing');

-- ── 9. The consent page ──
reset role;
create or replace function private.mcp_consent_page() returns integer
  language sql stable security definer set search_path = '' as 'select 2';
update private.feature_flags set enabled = true where name in ('mcp_gear', 'mcp_gear_edit');
set local role mcp_connector;
select throws_ok($$ select mcp_list_gear() $$, 'MCPF1',
  'The Threkir page the runner approved this app on did not list this. They can connect the app again and choose Allow on the Threkir page that opens.',
  'an app approved on page 2 cannot list shoes and bikes, and is told what to do');
select throws_ok($$ select mcp_add_gear('{"request_id":"req-gear-0010","runner_agreed":true,"kind":"shoe","name":"X"}') $$,
  'MCPF1', 'The Threkir page the runner approved this app on did not list this. They can connect the app again and choose Allow on the Threkir page that opens.', 'nor add one');
select throws_ok($$ select mcp_retire_gear('{"runner_agreed":true,"gear_id":"41200000-0000-4000-8000-0000000000e1"}') $$,
  'MCPF1', 'The Threkir page the runner approved this app on did not list this. They can connect the app again and choose Allow on the Threkir page that opens.', 'nor retire one');
select throws_ok($$ select mcp_tag_run_gear('{"runner_agreed":true,"run_id":"41200000-0000-4000-8000-000000000001","gear_id":"41200000-0000-4000-8000-0000000000e1"}') $$,
  'MCPF1', 'The Threkir page the runner approved this app on did not list this. They can connect the app again and choose Allow on the Threkir page that opens.', 'nor tag a run');
reset role;
select tests.connector_on_newest_page();
set local role mcp_connector;
select lives_ok($$ select mcp_list_gear() $$, 'approved on the newest page, it can');

reset role;
update private.feature_flags set enabled = true where name in ('mcp_gear', 'mcp_gear_edit');
delete from auth.sessions where id = '41200000-0000-4000-8000-00000000005a';
set local role mcp_connector;
select throws_ok($$ select mcp_list_gear() $$, 'MCPF1', null, 'a revoked session reads nothing');

reset role;
savepoint strava_shoe;
update gear set name = 'Strava shoe', brand = 'Acme', model = 'Fast', retired_at = current_date, strava_gear_id = 'g77'
 where id = '41200000-0000-4000-8000-0000000000e1';
select is((select concat_ws(',', v ->> 'name', v ->> 'brand', v ->> 'model', v ->> 'retired_at', v ->> 'retired', v ->> 'details_withheld')
             from private.mcp_gear_item('41200000-0000-4000-8000-0000000000e1') v),
  'true,true', 'a shoe linked to Strava shows that it is retired, and none of what Strava called it');
rollback to savepoint strava_shoe;

select ok(
  not exists (
    select 1 from unnest(array['public.mcp_list_gear()', 'public.mcp_add_gear(jsonb)', 'public.mcp_retire_gear(jsonb)',
                               'public.mcp_tag_run_gear(jsonb)']) f, unnest(array['authenticated', 'anon']) r
     where has_function_privilege(r, f, 'execute')),
  'authenticated and anon cannot call any of the four');

select * from finish();
rollback;
