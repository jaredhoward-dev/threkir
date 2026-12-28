-- The data export reads what the private schema holds about the subject, theirs
-- only and without a token, a hash or a request id; and an account's deletion
-- takes all of it (migration 20280725300000, decisions § 3518).

begin;

select plan(21);

create function pg_temp.u(p text) returns uuid language sql immutable as $$
  select ('35180000-0000-4000-8000-' || lpad(p, 12, '0'))::uuid;
$$;

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values
  (pg_temp.u('a1'), 'authenticated', 'authenticated', 'subject@privateexport.local', '', now(), now()),
  (pg_temp.u('a2'), 'authenticated', 'authenticated', 'other@privateexport.local', '', now(), now());
insert into user_profiles (id, display_name) values
  (pg_temp.u('a1'), 'Subject'), (pg_temp.u('a2'), 'Other')
on conflict (id) do update set display_name = excluded.display_name;
select tests.confirm_consent();
update user_profiles set health_data_consent_at = now()
 where id in (pg_temp.u('a1'), pg_temp.u('a2'));

insert into runs (id, user_id, started_at, distance_m, duration_s, source, activity_type, metadata) values
  (pg_temp.u('b1'), pg_temp.u('a1'), '2028-05-01 09:00+00', 5000, 1800, 'app', 'run', '{}'),
  (pg_temp.u('b2'), pg_temp.u('a2'), '2028-05-01 09:00+00', 5000, 1800, 'app', 'run', '{}');
insert into training_plans (id, user_id, name, goal_event, goal_distance_m, start_date, end_date, status) values
  (pg_temp.u('c1'), pg_temp.u('a1'), 'Drafted', 'distance_5k', 5000, '2028-04-01', '2028-05-01', 'completed'),
  (pg_temp.u('c2'), pg_temp.u('a2'), 'Drafted', 'distance_5k', 5000, '2028-04-01', '2028-05-01', 'completed');
insert into gym_workouts (id, user_id, started_at, duration_s, is_public) values
  (pg_temp.u('d1'), pg_temp.u('a1'), '2028-05-02 06:00+00', 3600, false);
insert into gym_routines (id, author_id, title) values (pg_temp.u('d2'), pg_temp.u('a1'), 'Leg day');
insert into session_plans (id, author_id, title, discipline, equipment, is_public) values
  (pg_temp.u('d3'), pg_temp.u('a1'), 'Flow', 'Vinyasa', 'Mat', false);
insert into body_metrics (id, user_id, recorded_at, weight_kg) values
  (pg_temp.u('d4'), pg_temp.u('a1'), '2028-05-02 06:00+00', 70);
insert into challenges (id, creator_id, title, metric, scope, goal_value, starts_at, ends_at, is_public) values
  (pg_temp.u('e1'), pg_temp.u('a2'), 'Fifty', 'distance', 'individual', 50000,
   now() - interval '1 day', now() + interval '29 days', true);
insert into challenge_participants (challenge_id, user_id) values
  (pg_temp.u('e1'), pg_temp.u('a1')), (pg_temp.u('e1'), pg_temp.u('a2'));

insert into private.withheld_run_hr (run_id, user_id, hr, hr_series_url, withheld_at) values
  (pg_temp.u('b1'), pg_temp.u('a1'), '{"avg_bpm": 141}', 'a/b.hr.json.gz', '2028-05-03 00:00+00'),
  (pg_temp.u('b2'), pg_temp.u('a2'), '{"avg_bpm": 99}', null, '2028-05-03 00:00+00');
insert into private.followed_strava_activities (user_id, activity_id, name, distance_m) values
  (pg_temp.u('a1'), 11, 'Morning run', 5000.5), (pg_temp.u('a2'), 12, 'Not theirs', 1);
insert into private.former_strava_links (user_id, athlete_id, read_all) values
  (pg_temp.u('a1'), 21, true), (pg_temp.u('a2'), 22, false);
insert into run_deletions (user_id, run_id) values
  (pg_temp.u('a1'), pg_temp.u('b3')), (pg_temp.u('a2'), pg_temp.u('b4'));
insert into private.deleted_strava_runs (user_id, run_id, activity_id) values
  (pg_temp.u('a1'), pg_temp.u('b3'), 31), (pg_temp.u('a2'), pg_temp.u('b4'), 32);
insert into private.mcp_logged_runs (run_id, user_id, client_id, request_id, content_hash, started_at) values
  (pg_temp.u('b1'), pg_temp.u('a1'), 'app-1', 'request-secret', 'hash', now()),
  (pg_temp.u('b2'), pg_temp.u('a2'), 'app-1', 'request-secret', 'hash', now());
insert into private.mcp_gym_workout_requests
  (user_id, request_id, payload_hash, workout_id, content_hash, client_id, created_at) values
  (pg_temp.u('a1'), 'request-1', 'hash', pg_temp.u('d1'), 'hash', 'app-1', '2028-05-02 07:00+00'),
  (pg_temp.u('a1'), 'request-2', 'hash', pg_temp.u('d1'), 'hash', 'app-2', '2028-05-02 08:00+00'),
  (pg_temp.u('a1'), 'request-3', 'hash', null, 'hash', 'app-1', '2028-05-02 09:00+00');
insert into private.mcp_gym_routine_requests (user_id, request_id, payload_hash, routine_id, content_hash) values
  (pg_temp.u('a1'), 'request-1', 'hash', pg_temp.u('d2'), 'hash');
insert into private.mcp_session_plan_requests (user_id, request_id, payload_hash, plan_id) values
  (pg_temp.u('a1'), 'request-1', 'hash', pg_temp.u('d3'));
insert into private.mcp_body_weight_requests (user_id, client_id, request_id, body_metric_id) values
  (pg_temp.u('a1'), 'app-1', 'request-1', pg_temp.u('d4'));
insert into private.app_drafted_plans (plan_id) values (pg_temp.u('c1')), (pg_temp.u('c2'));
insert into private.mcp_food_deletions (entry_id, user_id, entry, product_ref) values
  (pg_temp.u('f1'), pg_temp.u('a1'), '{"name": "Porridge"}', 'off:1'),
  (pg_temp.u('f2'), pg_temp.u('a2'), '{"name": "Toast"}', null);
insert into private.signup_sources (user_id, source, medium, referrer_host) values
  (pg_temp.u('a1'), 'instagram', 'bio', 'l.instagram.com'), (pg_temp.u('a2'), 'direct', null, null);
insert into private.share_ref_codes (user_id, code) values
  (pg_temp.u('a1'), 'zz35180001'), (pg_temp.u('a2'), 'zz35180002');
insert into private.share_link_daily (kind, entity_id, day, owner_id, visits, ref_visits, bot_visits, signups) values
  ('profile', pg_temp.u('a1'), '2028-05-01', pg_temp.u('a1'), 7, 5, 2, 1),
  ('profile', pg_temp.u('a2'), '2028-05-01', pg_temp.u('a2'), 9, 9, 9, 9);
insert into private.signup_share_counted (user_id) values (pg_temp.u('a1')), (pg_temp.u('a2'));
insert into private.challenge_share_joins (challenge_id, user_id) values
  (pg_temp.u('e1'), pg_temp.u('a1')), (pg_temp.u('e1'), pg_temp.u('a2'));
insert into private.plan_share_starts (plan_id) values (pg_temp.u('c1')), (pg_temp.u('c2'));
insert into private.live_overlay_tokens (user_id, token, delay_s, show_map) values
  (pg_temp.u('a1'), 'overlay-secret-1', 120, true), (pg_temp.u('a2'), 'overlay-secret-2', 0, false);
insert into private.policy_notices (key) values ('export_probe');
insert into private.policy_notice_deliveries (notice_key, user_id) values
  ('export_probe', pg_temp.u('a1')), ('export_probe', pg_temp.u('a2'));

select is(
  (select jsonb_agg(to_jsonb(x)) from export_withheld_run_hr(pg_temp.u('a1')) x),
  jsonb_build_array(jsonb_build_object('run_id', pg_temp.u('b1'), 'hr', '{"avg_bpm": 141}'::jsonb,
    'hr_series_url', 'a/b.hr.json.gz', 'withheld_at', '2028-05-03 00:00+00'::timestamptz)),
  'heart rate held out of their runs, theirs only');
select is(
  (select array_agg(format('%s %s %s', activity_id, name, distance_m)) from export_followed_strava_activities(pg_temp.u('a1'))),
  array['11 Morning run 5000.5'], 'what Strava last said about their runs');
select is(
  (select array_agg(format('%s %s', athlete_id, read_all)) from export_former_strava_links(pg_temp.u('a1'))),
  array['21 t'], 'the Strava athletes they were linked to before');
select is(
  (select array_agg(format('%s %s', run_id, activity_id)) from export_deleted_strava_runs(pg_temp.u('a1'))),
  array[pg_temp.u('b3')::text || ' 31'], 'the Strava activity of a run they deleted');
select is(
  (select array_agg(format('%s %s %s', kind, item_id, coalesce(client_id, '-')) order by kind)
     from export_connected_app_entries(pg_temp.u('a1'))),
  array[
    'body_weight ' || pg_temp.u('d4')::text || ' app-1',
    'gym_routine ' || pg_temp.u('d2')::text || ' -',
    'gym_workout ' || pg_temp.u('d1')::text || ' app-1',
    'run ' || pg_temp.u('b1')::text || ' app-1',
    'session_plan ' || pg_temp.u('d3')::text || ' -',
    'training_plan ' || pg_temp.u('c1')::text || ' -'],
  'each thing an app wrote once, a repeated request and a deleted item adding none');
select is(
  (select array_agg(format('%s %s %s', entry_id, entry->>'name', product_ref))
     from export_connected_app_food_deletions(pg_temp.u('a1'))),
  array[pg_temp.u('f1')::text || ' Porridge off:1'], 'food an app deleted, while it is still held');
select is(
  (select array_agg(format('%s %s %s', source, medium, referrer_host)) from export_signup_source(pg_temp.u('a1'))),
  array['instagram bio l.instagram.com'], 'where their account came from');
select is(
  (select array_agg(code) from export_share_link_code(pg_temp.u('a1'))),
  array['zz35180001'], 'the code in the links they share');
select is(
  (select array_agg(format('%s %s %s %s %s %s', kind, day, visits, ref_visits, bot_visits, signups))
     from export_share_link_visits(pg_temp.u('a1'))),
  array['profile 2028-05-01 7 5 2 1'], 'the counts on their own links');
select is(
  (select array_agg(format('%s %s', kind, item_id) order by kind) from export_share_link_arrivals(pg_temp.u('a1'))),
  array['challenge ' || pg_temp.u('e1'), 'plan ' || pg_temp.u('c1'), 'sign_up ' || pg_temp.u('a1')],
  'what they did after following a share link');
select is(
  (select array_agg(format('%s %s %s', delay_s, show_map, show_heart_rate)) from export_live_overlay_settings(pg_temp.u('a1'))),
  array['120 t f'], 'their overlay''s settings');
select ok(
  (select to_jsonb(x)::text not like '%overlay-secret%' from export_live_overlay_settings(pg_temp.u('a1')) x),
  'without the token that opens their live position');

create temporary table export_functions as
  select p.oid as fn, pg_get_function_result(p.oid) as result
    from pg_proc p
   where p.pronamespace = 'public'::regnamespace
     and p.proname in (
       'export_withheld_run_hr', 'export_followed_strava_activities', 'export_former_strava_links',
       'export_deleted_strava_runs', 'export_connected_app_entries',
       'export_connected_app_food_deletions', 'export_signup_source', 'export_share_link_code',
       'export_share_link_visits', 'export_share_link_arrivals', 'export_live_overlay_settings');
select is((select count(*)::int from export_functions), 11, 'all eleven functions exist, one of each');
select ok(
  (select bool_and(not has_function_privilege('anon', fn, 'EXECUTE')
               and not has_function_privilege('authenticated', fn, 'EXECUTE')) from export_functions),
  'none is executable by anon or authenticated');
select ok(
  (select bool_and(has_function_privilege('service_role', fn, 'EXECUTE')) from export_functions),
  'the export workers may call each');
select ok(
  (select bool_and(result !~* '(token|hash|request_id)') from export_functions),
  'none returns a token, a hash or a request id');

-- ── Account deletion ──

-- The names of the private tables with a row that holds this id in any uuid column.
create function pg_temp.private_tables_naming(p_id uuid) returns text[]
language plpgsql as $$
declare
  v_table record;
  v_hit boolean;
  v_out text[] := '{}';
begin
  for v_table in
    select c.oid::regclass as rel, c.relname::text as name,
           string_agg(format('t.%I = $1', a.attname), ' or ') as cond
      from pg_class c
      join pg_attribute a on a.attrelid = c.oid and a.attnum > 0 and not a.attisdropped
     where c.relnamespace = 'private'::regnamespace and c.relkind = 'r'
       and a.atttypid = 'uuid'::regtype
     group by c.oid, c.relname
     order by c.relname
  loop
    execute format('select exists (select 1 from %s t where %s)', v_table.rel, v_table.cond)
      into v_hit using p_id;
    if v_hit then v_out := v_out || v_table.name; end if;
  end loop;
  return v_out;
end;
$$;

select ok(
  pg_temp.private_tables_naming(pg_temp.u('a1')) @> array[
    'challenge_share_joins', 'deleted_strava_runs', 'followed_strava_activities', 'former_strava_links', 'live_overlay_tokens',
    'mcp_body_weight_requests', 'mcp_food_deletions', 'mcp_gym_routine_requests',
    'mcp_gym_workout_requests', 'mcp_logged_runs', 'mcp_session_plan_requests',
    'policy_notice_deliveries', 'share_link_daily', 'share_ref_codes',
    'signup_share_counted', 'signup_sources', 'withheld_run_hr'],
  'before the deletion the subject is named in each table the export reads by user');

select is(
  (select coalesce(string_agg(format('%s.%s', c.relname, a.attname), ', ' order by c.relname), '')
     from pg_class c
     join pg_attribute a on a.attrelid = c.oid and a.attnum > 0 and not a.attisdropped
    where c.relnamespace = 'private'::regnamespace and c.relkind = 'r'
      and a.attname in ('user_id', 'owner_id', 'requester_id', 'target_id')
      and a.atttypid = 'uuid'::regtype
      and c.relname <> 'official_catalogue_items'
      and not exists (
        select 1 from pg_constraint k
         where k.conrelid = c.oid and k.contype = 'f'
           and k.confdeltype = 'c' and a.attnum = any (k.conkey))),
  '', 'every private table that names a person goes with their account by a cascade');

-- Rows written and unlinked in one transaction, which only a test does, trip
-- their own foreign keys in the cascade, so what they point at goes first.
delete from training_plans where user_id = pg_temp.u('a1');
delete from gym_workouts where user_id = pg_temp.u('a1');
delete from gym_routines where author_id = pg_temp.u('a1');
delete from session_plans where author_id = pg_temp.u('a1');
delete from body_metrics where user_id = pg_temp.u('a1');
delete from auth.users where id = pg_temp.u('a1');

select is(pg_temp.private_tables_naming(pg_temp.u('a1')), '{}'::text[],
  'after it no private table names them');
select is(
  (select array_agg(code) from export_share_link_code(pg_temp.u('a2'))),
  array['zz35180002'], 'and another account keeps its own');
select is(
  (select count(*)::int from private.plan_share_starts where plan_id in (pg_temp.u('c1'), pg_temp.u('c2'))),
  1, 'a row held through a plan goes with the plan');

select * from finish();
rollback;
