-- Pins migration 20280427100000 (issue #1684 P5.5, decisions § 3218): a
-- connected app lists the runner's own saved routes, renames one and links a
-- run to one.
--
--   1. The list holds the caller's own routes, each its id, name and distance
--      and nothing else; bookmarks of other people's are not in it.
--   2. A name that carries a position or mentions heart rate comes back null.
--   3. Both writes are refused at every level but 'edit', which no app has.
--   4. With it, a rename changes the name alone, by the app's own rule, and
--      only on a route nobody else can see.
--   5. A link leaves the run as the app's own link does, visibility included,
--      never moves a run and never deletes a segment time.
--   6. No refusal carries a name or a position.
--   7. Daily cap, switch, consent page, revoked connection, grants.
begin;
select plan(64);
select tests.connector_on_newest_page();

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values
  ('3d180000-0000-4000-8000-0000000000a1', 'authenticated', 'authenticated', 'a@mcproutes.local', '', now(), now()),
  ('3d180000-0000-4000-8000-0000000000b2', 'authenticated', 'authenticated', 'b@mcproutes.local', '', now(), now());
select tests.confirm_consent();

insert into private.feature_flags (name, enabled) values ('mcp_saved_routes', true)
  on conflict (name) do update set enabled = excluded.enabled;
insert into auth.sessions (id, user_id, created_at, updated_at)
values ('3d180000-0000-4000-8000-00000000005a', '3d180000-0000-4000-8000-0000000000a1', now(), now());

insert into clubs (id, owner_id, name, slug)
values ('3d180000-0000-4000-8000-0000000000c1', '3d180000-0000-4000-8000-0000000000a1', 'Routes club', 'mcp-routes-club');

-- Every one starts at 47.3712, 8.5412, and says so in its description and tags.
insert into routes (id, user_id, name, waypoints, distance_m, elevation_m, surface, is_public, followers_only, club_id,
                    official_distance_m, description, tags, slug, created_at)
select ('3d180000-0000-4000-8000-0000000001' || v.n)::uuid, ('3d180000-0000-4000-8000-0000000000' || v.who)::uuid, v.name,
       '[{"lat":47.3712,"lng":8.5412},{"lat":47.3812,"lng":8.5512}]'::jsonb, 5000.44, v.climb, 'trail', v.pub, v.fol,
       v.club::uuid, v.official, 'Starts at 47.3712, 8.5412', array['47.3712,8.5412'], 'at-47-3712-' || v.n,
       timestamptz '2024-01-01' - (v.n::integer || ' days')::interval
  from (values
    ('01', 'a1', 'River loop', 81.6, false, false, null, null),
    ('02', 'a1', 'Hill loop', null, false, false, null, 5000.0),
    ('03', 'a1', 'From 47.3712, 8.5412', 10, false, false, null, null),
    ('04', 'a1', 'Keep HR under 150', 10, false, false, null, null),
    ('05', 'a1', 'Public loop', 10, true, false, null, null),
    ('06', 'a1', 'Followers loop', 10, false, true, null, null),
    ('07', 'a1', 'Club loop', 10, false, false, '3d180000-0000-4000-8000-0000000000c1', null),
    ('08', 'a1', 'Shared loop', 10, false, false, null, null),
    ('09', 'b2', 'Someone else''s loop', 10, true, false, null, null),
    ('10', 'a1', 'Home to 12 Elm Street', 10, false, false, null, null)
  ) as v(n, who, name, climb, pub, fol, club, official);
insert into route_shares (route_id, owner_id, recipient_id)
values ('3d180000-0000-4000-8000-000000000108', '3d180000-0000-4000-8000-0000000000a1', '3d180000-0000-4000-8000-0000000000b2');

insert into runs (id, user_id, started_at, duration_s, distance_m, source, is_public, route_id, metadata)
select ('3d180000-0000-4000-8000-0000000002' || v.n)::uuid, ('3d180000-0000-4000-8000-0000000000' || v.who)::uuid,
       timestamptz '2024-02-01T08:00:00Z' + (v.n::integer || ' days')::interval, 1800, 5000, v.source, v.pub,
       ('3d180000-0000-4000-8000-0000000001' || v.route)::uuid, v.meta::jsonb
  from (values
    ('05', 'a1', 'app', false, null, '{}'),
    ('06', 'a1', 'app', true, null, '{}'),
    ('07', 'a1', 'healthkit', false, null, '{}'),
    ('08', 'a1', 'app', false, null, '{"in_progress": true}'),
    ('09', 'b2', 'app', true, null, '{}'),
    ('10', 'a1', 'app', false, '02', '{}'),
    ('11', 'a1', 'app', false, null, '{}')
  ) as v(n, who, source, pub, route, meta);

create temporary table said (k text primary key, v jsonb) on commit drop;
create temporary table refused (message text) on commit drop;
grant all on said, refused to mcp_connector;

create function pg_temp.act_as(p_who text) returns void language sql as $$
  select set_config('request.jwt.claims', case p_who
    when 'app' then '{"sub":"3d180000-0000-4000-8000-0000000000a1","role":"mcp_connector","session_id":"3d180000-0000-4000-8000-00000000005a","client_id":"c1"}'
    when 'revoked' then '{"sub":"3d180000-0000-4000-8000-0000000000a1","role":"mcp_connector","session_id":"3d180000-0000-4000-8000-0000000000ff","client_id":"c1"}'
    when 'a' then '{"sub":"3d180000-0000-4000-8000-0000000000a1","role":"authenticated"}'
  end, true);
$$;
create function pg_temp.route(p_n text) returns uuid language sql as $$ select ('3d180000-0000-4000-8000-0000000001' || p_n)::uuid $$;
create function pg_temp.run(p_n text) returns uuid language sql as $$ select ('3d180000-0000-4000-8000-0000000002' || p_n)::uuid $$;
create function pg_temp.rename(p_n text, p_name text) returns jsonb language sql as $$
  select mcp_rename_saved_route(jsonb_build_object('runner_agreed', true, 'route_id', pg_temp.route(p_n), 'name', p_name));
$$;
create function pg_temp.link(p_run text, p_route text, p_linked boolean default true) returns jsonb language sql as $$
  select mcp_link_run_to_route(jsonb_build_object(
    'runner_agreed', true, 'run_id', pg_temp.run(p_run), 'route_id', pg_temp.route(p_route), 'linked', p_linked));
$$;
-- The refusal's code and message, the message kept for section 6.
create function pg_temp.refusal(p_sql text) returns text language plpgsql as $$
begin
  execute p_sql;
  return 'not refused';
exception when others then
  insert into refused values (sqlerrm);
  return sqlstate || ' ' || sqlerrm;
end;
$$;
grant usage on schema extensions to mcp_connector;

-- ── 1. The list ──
insert into saved_routes (user_id, route_id) values ('3d180000-0000-4000-8000-0000000000a1', pg_temp.route('09'));
select pg_temp.act_as('app');
set local role mcp_connector;
insert into said select 'list', mcp_list_saved_routes();
reset role;

select is((select array_agg(r ->> 'route_id' order by o) from said, jsonb_array_elements(v -> 'routes') with ordinality as x(r, o) where k = 'list'),
  array(select pg_temp.route(n)::text from unnest(array['01', '02', '03', '04', '05', '06', '07', '08', '10']) n),
  'every route the runner owns, newest first, and nobody else''s');
select is((select v - 'routes' from said where k = 'list'), '{"truncated": false}', 'the reply says nothing else, bookmarks included');
select is((select array_agg(distinct f order by f) from said, jsonb_array_elements(v -> 'routes') r, jsonb_object_keys(r) f where k = 'list'),
  array['distance_m', 'name', 'route_id'], 'a route is its id, name and distance, and no other field');
select is((select v -> 'routes' -> 0 from said where k = 'list'),
  jsonb_build_object('route_id', pg_temp.route('01'), 'name', 'River loop', 'distance_m', 5000), 'the distance is in whole metres');
select unalike((select v::text from said where k = 'list'), '%47%', 'and no part of where it starts');

-- ── 2. Names ──
select is((select array_agg(r -> 'name' order by o) from said, jsonb_array_elements(v -> 'routes') with ordinality as x(r, o)
            where k = 'list' and o in (3, 4, 9)),
  array['null', 'null', '"Home to 12 Elm Street"']::jsonb[],
  'coordinates and heart rate in a name are held back; a street is part of the name the runner shares');
select is(array(select t from unnest(array[
    '47.3712, 8.5412', '47.37 -8.54', '47,3712', 'N 47.37 E 8.54', 'N47.37E8.54', '47°22''16"N 8°32''28"E', '47 22.272N 8 32.472E', '47º22',
    '4７.３７１２', '٤٧.٣٧١٢', '47.37/-8.54', 'lat 47.4', 'N51 30.444 W0 7.668', 'S 33 51.5, E 151 12.6', '5130.444N 00007.668W', '8FVC9G8F+6X', 'TQ 30080 80475', '30U 699316 5710164',
    '///filled.count.soap', 'filled.count.soap', 'https://maps.app.goo.gl/x', 'maps.app.goo.gl/x', 'geo:47,8']) t
    where not private.mcp_text_has_position(t)), '{}'::text[], 'each way of writing a position is seen');
select is(array(select t from unnest(array[
    'River loop', '10.5 km hills', 'Half marathon 21.0975', 'Lauf 23.12.2026', '42.195 km', '10,000 steps', '5.0/10.0 option', '180° turnaround',
    'Tempo 20°C', 'Loop 3 + 4', 'St. James Park', 'No. 10 Downing St', 'Route 66 long 12', 'Race 2026-12-23', '3.1 or 6.2', 'Runs 5 10 east 5 10', '1000.5 north']) t
    where private.mcp_text_has_position(t)), array['Half marathon 21.0975'], 'and ordinary names are not, but for a distance to four decimals');

-- ── 3. The level ──
set local role mcp_connector;
select is(pg_temp.refusal($$ select pg_temp.rename('01', 'New name') $$),
  'MCPF1 The runner has not allowed this app to make this kind of change. Only they can change that, in Threkir under Settings, Integrations, Connected apps.',
  'an app the runner has not let edit may not rename a route');
select is(pg_temp.refusal($$ select pg_temp.link('05', '01') $$),
  'MCPF1 The runner has not allowed this app to make this kind of change. Only they can change that, in Threkir under Settings, Integrations, Connected apps.',
  'or link a run');
reset role;
create or replace function private.mcp_app_level() returns text language sql stable security definer set search_path = '' as $$ select 'read'::text $$;
set local role mcp_connector;
select matches(pg_temp.refusal($$ select pg_temp.rename('01', 'New name') $$), '^MCPF1 ', 'an app that may only read cannot either');
select lives_ok($$ select mcp_list_saved_routes() $$, 'though it can list');
reset role;
select is((select count(*) from rate_limits where bucket = 'mcp_saved_route_write_day'), 0::bigint, 'and a refusal spends nothing');

-- What the runner's choice of 'edit' answers (decisions § 3216).
create or replace function private.mcp_app_level() returns text language sql stable security definer set search_path = '' as $$ select 'edit'::text $$;

-- ── 4. Rename ──
create temporary table route_before on commit drop as select * from routes where id = pg_temp.route('01');
set local role mcp_connector;
insert into said select 'renamed', pg_temp.rename('01', E'  Canal loop \n');
reset role;
select is((select v - 'route' from said where k = 'renamed'),
  jsonb_build_object('changed', true, 'undo', jsonb_build_object('route_id', pg_temp.route('01'), 'name', 'River loop')),
  'a rename answers what puts the old name back');
select is((select v -> 'route' ->> 'name' from said where k = 'renamed'), 'Canal loop', 'and the new name, trimmed');
select is((select to_jsonb(r) - 'updated_at' from routes r where id = pg_temp.route('01')),
  (select to_jsonb(b) - 'updated_at' || '{"name": "Canal loop"}' from route_before b), 'nothing else on the route changes');
set local role mcp_connector;
select is(pg_temp.rename('01', 'Canal loop') - 'route', '{"changed": false, "undo": null}'::jsonb, 'the same name again changes nothing');
select is(mcp_rename_saved_route((select v -> 'undo' || '{"runner_agreed": true}' from said where k = 'renamed')) -> 'route' ->> 'name',
  'River loop', 'a rename''s undo is a call that works');
select is(pg_temp.rename('01', repeat('x', 120)) -> 'changed', 'true', '120 characters fit');
select matches(pg_temp.refusal($$ select pg_temp.rename('01', repeat('x', 121)) $$), '^MCPV1 name is required', '121 do not');
select matches(pg_temp.refusal($$ select pg_temp.rename('01', '   ') $$), '^MCPV1 name is required', 'a blank name is refused');
select matches(pg_temp.refusal($$ select pg_temp.rename('01', E'Two\nlines') $$), '^MCPV1 name is required', 'and one on two lines');
select matches(pg_temp.refusal($$ select pg_temp.rename('01', 'From 47.3712, 8.5412') $$), '^MCPV1 .*cannot hold coordinates', 'and coordinates');
select matches(pg_temp.refusal($$ select pg_temp.rename('01', 'Keep HR under 150') $$), '^MCPV1 .*heart rate', 'and heart rate');
select is(pg_temp.refusal($$ select pg_temp.rename('05', 'New name') $$),
  'MCPV1 Other people can see this route, so its name can only be changed in Threkir.', 'a public route keeps its name');
select matches(pg_temp.refusal($$ select pg_temp.rename('06', 'New name') $$), '^MCPV1 Other people', 'so does one followers see');
select matches(pg_temp.refusal($$ select pg_temp.rename('07', 'New name') $$), '^MCPV1 Other people', 'one that belongs to a club');
select matches(pg_temp.refusal($$ select pg_temp.rename('08', 'New name') $$), '^MCPV1 Other people', 'and one shared with a person');
select matches(pg_temp.refusal($$ select pg_temp.rename('03', 'New name') $$), '^MCPV1 This route''s name is not shared',
  'a name the app was not shown is not overwritten');
select matches(pg_temp.refusal($$ select pg_temp.rename('09', 'New name') $$), '^MCPV1 No saved route', 'another runner''s route is not there');
select matches(pg_temp.refusal($$ select mcp_rename_saved_route(jsonb_build_object('route_id', pg_temp.route('01'), 'name', 'New')) $$),
  '^MCPV1 Show the runner', 'without the runner''s yes nothing is renamed');
select matches(pg_temp.refusal($$ select mcp_rename_saved_route(jsonb_build_object('runner_agreed', true, 'route_id', pg_temp.route('01'), 'name', 'New', 'is_public', true)) $$),
  '^MCPV1 This change takes only', 'and no other field is taken');
select matches(pg_temp.refusal($$ select mcp_rename_saved_route('{"runner_agreed": true, "route_id": "x", "name": "New"}') $$), '^MCPV1 route_id is required', 'or a bad id');
select matches(pg_temp.refusal($$ select mcp_rename_saved_route(null) $$), '^MCPV1 The change must be', 'or nothing');
reset role;
select is((select array_agg(name order by id) from routes where id in (pg_temp.route('05'), pg_temp.route('06'), pg_temp.route('07'), pg_temp.route('08'), pg_temp.route('09'))),
  array['Public loop', 'Followers loop', 'Club loop', 'Shared loop', 'Someone else''s loop'], 'every name others see is as it was');

-- ── 5. Link ──
-- 06 through the connector and 11, once made public too, as the app writes it.
update runs set is_public = true where id = pg_temp.run('11');
create temporary table run_before on commit drop as select * from runs where id in (pg_temp.run('06'), pg_temp.run('11'));
select pg_temp.act_as('a');
set local role authenticated;
update runs set route_id = pg_temp.route('02') where id = pg_temp.run('11');
reset role;
select pg_temp.act_as('app');
set local role mcp_connector;
insert into said select 'linked', pg_temp.link('06', '02');
reset role;
select is((select v - 'route' from said where k = 'linked'),
  jsonb_build_object('changed', true, 'linked', true, 'run_id', pg_temp.run('06'),
    'undo', jsonb_build_object('run_id', pg_temp.run('06'), 'route_id', pg_temp.route('02'), 'linked', false)),
  'a link answers what takes it off');
select is((select array_agg(f order by f) from said, jsonb_object_keys(v -> 'route') f where k = 'linked'),
  array['distance_m', 'name', 'route_id'], 'and the route as the list shows it, with no run count');
select is(
  (select array_agg(c order by c) from runs r, run_before b, jsonb_each(to_jsonb(r)) n(c, x)
    where r.id = pg_temp.run('06') and b.id = r.id and x is distinct from to_jsonb(b) -> c and c <> 'updated_at'),
  (select array_agg(c order by c) from runs r, run_before b, jsonb_each(to_jsonb(r)) n(c, x)
    where r.id = pg_temp.run('11') and b.id = r.id and x is distinct from to_jsonb(b) -> c and c <> 'updated_at'),
  'it changes the run''s same columns as the app''s own link');
select is((select row(is_public, followers_only)::text from runs where id = pg_temp.run('06')), '(t,f)', 'a public run stays public');
select is((select row(is_public, followers_only)::text from routes where id = pg_temp.route('02')), '(f,f)', 'on a route that stays private');
set local role mcp_connector;
select is(pg_temp.link('05', '05') -> 'changed', 'true', 'a private run links to a public route');
reset role;
select is((select is_public from runs where id = pg_temp.run('05')), false, 'and stays private');
select is((select run_count from routes where id = pg_temp.route('05')), 0, 'so the count others see does not move');
set local role mcp_connector;
select is(pg_temp.link('06', '02') - 'route' - 'run_id' - 'linked', '{"changed": false, "undo": null}'::jsonb, 'the same link again changes nothing');
select matches(pg_temp.refusal($$ select pg_temp.link('06', '01') $$), '^MCPV1 That run is already linked to another route', 'a linked run is not moved');
select matches(pg_temp.refusal($$ select pg_temp.link('06', '01', false) $$), '^MCPV1 That run is already linked to another route', 'nor is another route''s link taken off');
select matches(pg_temp.refusal($$ select pg_temp.link('07', '01') $$), '^MCPV1 No finished run', 'an Apple Health run is not there');
select matches(pg_temp.refusal($$ select pg_temp.link('08', '01') $$), '^MCPV1 No finished run', 'nor one still being recorded');
select matches(pg_temp.refusal($$ select pg_temp.link('09', '01') $$), '^MCPV1 No finished run', 'nor another runner''s');
select matches(pg_temp.refusal($$ select pg_temp.link('05', '09') $$), '^MCPV1 No saved route', 'a bookmarked route is not one to link to');
select matches(pg_temp.refusal($$ select mcp_link_run_to_route(jsonb_build_object('runner_agreed', true, 'run_id', pg_temp.run('05'), 'route_id', pg_temp.route('05'), 'linked', 'no')) $$),
  '^MCPV1 linked is true', 'linked is a yes or a no');
select is(mcp_link_run_to_route((select v -> 'undo' || '{"runner_agreed": true}' from said where k = 'linked')) -> 'changed', 'true', 'a link''s undo is a call that works');
reset role;
select is((select route_id from runs where id = pg_temp.run('06')), null, 'and the run has no route again');
insert into segments (id, route_id, name, start_distance_m, end_distance_m)
values ('3d180000-0000-4000-8000-000000000301', pg_temp.route('02'), 'Climb', 0, 500);
insert into segment_efforts (segment_id, run_id, user_id, time_seconds, started_at)
values ('3d180000-0000-4000-8000-000000000301', pg_temp.run('10'), '3d180000-0000-4000-8000-0000000000a1', 90, now());
set local role mcp_connector;
select matches(pg_temp.refusal($$ select pg_temp.link('10', '02', false) $$), '^MCPV1 That run holds segment times', 'a run with a segment time keeps its link');
reset role;
select is((select count(*) from segment_efforts where run_id = pg_temp.run('10')), 1::bigint, 'and its time');

-- ── 6. What the refusals said ──
select ok((select count(*) from refused) > 25, 'the refusals above were kept');
select is((select count(*) from refused where message ~ '47|8\.54|loop|Elm|HR'), 0::bigint, 'and none carries a route''s name or where it is');
select is((select count(*) from said where v::text ~ '47\.|8\.54|waypoint|geom|start_point|slug|description|tags|climb|elevation|surface|official|runs_linked|bookmark'), 0::bigint, 'nor does any reply');

-- ── 7. Cap, switch, page, connection, grants ──
update rate_limits set count = 30
 where user_id = '3d180000-0000-4000-8000-0000000000a1' and bucket = 'mcp_saved_route_write_day';
set local role mcp_connector;
select matches(pg_temp.refusal($$ select pg_temp.rename('01', 'One more') $$), '^MCPL1 ', 'the 31st change of a day is refused');
reset role;
update private.feature_flags set enabled = false where name = 'mcp_saved_routes';
set local role mcp_connector;
select is(array[pg_temp.refusal('select mcp_list_saved_routes()'), pg_temp.refusal($$ select pg_temp.rename('01', 'One more') $$), pg_temp.refusal($$ select pg_temp.link('05', '01') $$)],
  array_fill('MCPF1 Saved routes are not switched on for connected apps.'::text, array[3]), 'the switch off refuses all three');
reset role;
update private.feature_flags set enabled = true where name = 'mcp_saved_routes';
create or replace function private.mcp_consent_page() returns integer language sql stable security definer set search_path = '' as $$ select 2 $$;
set local role mcp_connector;
select is(array(select left(pg_temp.refusal(q), 22) from unnest(array['select mcp_list_saved_routes()', $$ select pg_temp.rename('01', 'One more') $$, $$ select pg_temp.link('05', '01') $$]) q),
  array_fill('MCPF1 The Threkir page'::text, array[3]), 'so does a consent page that did not list saved routes');
reset role;
select pg_temp.act_as('revoked');
set local role mcp_connector;
select is(array(select left(pg_temp.refusal(q), 37) from unnest(array['select mcp_list_saved_routes()', $$ select pg_temp.rename('01', 'One more') $$, $$ select pg_temp.link('05', '01') $$]) q),
  array_fill('MCPF1 Access to Threkir was revoked o'::text, array[3]), 'and a revoked connection');
reset role;
select is(
  array(select distinct r from unnest(array['anon', 'authenticated', 'mcp_connector', 'service_role']) r,
               unnest(array['public.mcp_list_saved_routes()', 'public.mcp_rename_saved_route(jsonb)', 'public.mcp_link_run_to_route(jsonb)']) f
         where has_function_privilege(r, f, 'execute') order by 1),
  array['mcp_connector', 'service_role'], 'only the connector and the service role may call them');
select ok(not has_table_privilege('mcp_connector', 'public.routes', 'select')
          and not exists (select 1 from information_schema.column_privileges where grantee = 'mcp_connector' and table_name = 'routes'),
  'and the connector reads no column of routes itself');

select * from finish();
rollback;
