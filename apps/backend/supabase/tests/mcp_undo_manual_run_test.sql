-- Pins 20280625100000 (decisions § 3384): a connected app takes back a run it
-- logged itself, and nothing else.
--
--   1. Recently deleted off for runs: the run goes for good, and a planned
--      workout the matcher ticked with it opens again. A repeat answers as the
--      first call did, and the used request_id logs nothing.
--   2. Refused, and left alone: another app's run, a run the runner typed,
--      another runner's, one logged before the record existed, one the runner
--      changed, tagged with other shoes, linked by hand, or that holds a photo,
--      a comment, kudos, a reaction, a share, a fundraiser or a race result.
--   3. On: the run goes to Recently deleted. Once the runner restores it, it
--      stays.
--   4. 30 a day; a refusal and a repeat spend none.
--   5. Off, or with the session gone, it is refused; no API role but the
--      connector's calls it, and none reads the record.
--   6. The next log clears a record whose run went over 30 days ago.
--
-- and 20280626110000 (decisions § 3387): mcp_undoable_runs names the runs an
-- undo would take back, of all of those above, and none while the undo itself
-- would be refused.
begin;
select plan(51);
select tests.connector_on_newest_page();

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values
  ('7c000000-0000-4000-8000-0000000000a1', 'authenticated', 'authenticated', 'a@mcpundo.local', '', now(), now()),
  ('7c000000-0000-4000-8000-0000000000b2', 'authenticated', 'authenticated', 'b@mcpundo.local', '', now(), now());
select tests.confirm_consent();
insert into auth.sessions (id, user_id, created_at, updated_at) values
  ('7c000000-0000-4000-8000-00000000005a', '7c000000-0000-4000-8000-0000000000a1', now(), now()),
  ('7c000000-0000-4000-8000-00000000005b', '7c000000-0000-4000-8000-0000000000b2', now(), now());
insert into private.feature_flags (name, enabled) values
  ('mcp_training_write', true), ('recently_deleted', true), ('recently_deleted_runs', false)
  on conflict (name) do update set enabled = excluded.enabled;
insert into gear (id, owner_id, kind, name, is_default) values
  ('7c000000-0000-4000-8000-0000000000e1', '7c000000-0000-4000-8000-0000000000a1', 'shoe', 'Daily pair', true),
  ('7c000000-0000-4000-8000-0000000000e2', '7c000000-0000-4000-8000-0000000000a1', 'shoe', 'Race pair', false);
insert into training_plans (id, user_id, name, goal_event, goal_distance_m, start_date, end_date, days_per_week, status)
values ('7c000000-0000-4000-8000-0000000000f0', '7c000000-0000-4000-8000-0000000000a1', 'Plan', 'distance_10k', 10000, '2024-04-01', '2024-04-28', 4, 'active');
insert into plan_weeks (id, plan_id, week_index, phase, target_volume_m)
values ('7c000000-0000-4000-8000-0000000000f1', '7c000000-0000-4000-8000-0000000000f0', 0, 'base', 30000);
insert into plan_workouts (id, week_id, scheduled_date, kind, target_distance_m) values
  ('7c000000-0000-4000-8000-0000000000f2', '7c000000-0000-4000-8000-0000000000f1', '2024-04-01', 'easy', 5000),
  ('7c000000-0000-4000-8000-0000000000f3', '7c000000-0000-4000-8000-0000000000f1', '2024-04-05', 'easy', 5000);

create temporary table ids (k text primary key, v uuid) on commit drop;
grant all on ids to mcp_connector, authenticated;
grant usage on schema extensions to mcp_connector;
create function pg_temp.id(p_k text) returns uuid language sql as $$ select v from ids where k = p_k; $$;
create function pg_temp.act_as(p_user text, p_client text default null) returns void language sql as $$
  select set_config('request.jwt.claims', jsonb_strip_nulls(jsonb_build_object(
    'sub', '7c000000-0000-4000-8000-0000000000' || p_user,
    'role', case when p_client is null then 'authenticated' else 'mcp_connector' end,
    'session_id', '7c000000-0000-4000-8000-00000000005' || left(p_user, 1),
    'client_id', p_client))::text, true);
$$;
-- `p_day` in April 2024 keeps the runs apart.
create function pg_temp.log(p_k text, p_day integer) returns uuid language sql as $$
  select id from mcp_log_manual_run(jsonb_build_object('request_id', 'undo-run-' || p_k, 'distance_m', 5000, 'duration_s', 1500,
    'started_at', '2024-04-' || lpad(p_day::text, 2, '0') || 'T12:00:00Z'));
$$;
-- The keys of `ids` whose run the calling app is told it can take back.
create function pg_temp.undoable() returns text[] language sql as $$
  select coalesce(array_agg(i.k order by i.k), '{}')
    from mcp_undoable_runs(array(select v from ids)) u join ids i on i.v = u.run_id;
$$;
create function pg_temp.spent() returns integer language sql security definer as $$
  select coalesce(sum(count), 0)::integer from public.rate_limits
   where user_id = '7c000000-0000-4000-8000-0000000000a1' and bucket = 'mcp_manual_run_undo_day';
$$;

-- ── 1. For good ──
select pg_temp.act_as('a1', 'c1');
set local role mcp_connector;
insert into ids select 'gone', pg_temp.log('gone', 1);
reset role;
select is((select completed_run_id from plan_workouts where id = '7c000000-0000-4000-8000-0000000000f2'), pg_temp.id('gone'),
  'the matcher ticks the day''s planned workout with the logged run');
set local role mcp_connector;
select results_eq($$ select id, started_at, restorable_until, repeated from mcp_undo_manual_run(pg_temp.id('gone')) $$,
  $$ values (pg_temp.id('gone'), '2024-04-01T12:00:00Z'::timestamptz, null::timestamptz, false) $$,
  'the app that logged it takes it back, for good while runs have no Recently deleted');
reset role;
select is((select count(*)::int from runs where id = pg_temp.id('gone')), 0, 'the run is gone');
select is((select count(*)::int from deleted_items where user_id = '7c000000-0000-4000-8000-0000000000a1'), 0, 'and not in the trash');
select is((select completed_run_id from plan_workouts where id = '7c000000-0000-4000-8000-0000000000f2'), null, 'the planned workout is open again');
select is((select count(*)::int from run_deletions where run_id = pg_temp.id('gone')), 1, 'and phones are told to drop their copy');
select is(pg_temp.spent(), 1, 'it spent one of the day''s undos');
set local role mcp_connector;
select results_eq($$ select id, started_at, restorable_until, repeated from mcp_undo_manual_run(pg_temp.id('gone')) $$,
  $$ values (pg_temp.id('gone'), '2024-04-01T12:00:00Z'::timestamptz, null::timestamptz, true) $$, 'a repeat answers as the first did');
select throws_ok($$ select pg_temp.log('gone', 1) $$, 'MCPV1',
  'That request_id already logged a run, which was deleted since, so nothing was saved. Send a new request_id only if the runner wants it logged again.',
  'a late retry of the log does not bring it back');
select is(pg_temp.spent(), 1, 'neither spends an undo');

-- ── 2. Refused ──
insert into ids select k, pg_temp.log(k, d) from (values
  ('linked', 5), ('other-app', 6), ('edited', 7), ('public', 8), ('shoes', 9), ('photo', 10), ('comment', 11), ('kudos', 12),
  ('reaction', 13), ('share', 14), ('fundraiser', 15), ('result', 16), ('unknown', 17), ('deleted', 19)) v(k, d);
-- A run of the last week, which the default shoes are tagged on as it is saved.
insert into ids select 'fine', id from mcp_log_manual_run(jsonb_build_object('request_id', 'undo-run-fine', 'distance_m', 5000, 'duration_s', 1500,
  'started_at', to_char((now() - interval '2 days') at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"')));
reset role;
insert into runs (id, user_id, started_at, duration_s, distance_m, source, metadata, external_id) values
  ('7c000000-0000-4000-8000-000000000001', '7c000000-0000-4000-8000-0000000000a1', '2024-03-01T07:00:00Z', 1500, 5000, 'app', '{"manual_entry":true}', null);
insert into ids values ('typed', '7c000000-0000-4000-8000-000000000001');
-- The runner's own link: no mark from the matcher.
delete from private.plan_workout_auto_links where workout_id = '7c000000-0000-4000-8000-0000000000f3';
update runs set metadata = metadata || '{"title":"Lunch run"}' where id = pg_temp.id('edited');
update runs set is_public = true where id = pg_temp.id('public');
insert into run_gear (run_id, gear_id) values (pg_temp.id('shoes'), '7c000000-0000-4000-8000-0000000000e2');
insert into run_photos (run_id, owner_id, storage_path)
values (pg_temp.id('photo'), '7c000000-0000-4000-8000-0000000000a1', '7c000000-0000-4000-8000-0000000000a1/' || pg_temp.id('photo') || '/1.jpg');
insert into run_comments (run_id, author_id, body) values (pg_temp.id('comment'), '7c000000-0000-4000-8000-0000000000a1', 'Good one');
insert into run_kudos (run_id, user_id) values (pg_temp.id('kudos'), '7c000000-0000-4000-8000-0000000000b2');
insert into run_reactions (run_id, user_id, reaction) values (pg_temp.id('reaction'), '7c000000-0000-4000-8000-0000000000b2', 'fire');
insert into run_shares (run_id, owner_id, recipient_id)
values (pg_temp.id('share'), '7c000000-0000-4000-8000-0000000000a1', '7c000000-0000-4000-8000-0000000000b2');
insert into instructor_payout_accounts (user_id, stripe_connect_account_id, charges_enabled)
values ('7c000000-0000-4000-8000-0000000000a1', 'acct_mcpundo', true);
insert into fundraisers (owner_user_id, run_id, charity_name, title, goal_cents)
values ('7c000000-0000-4000-8000-0000000000a1', pg_temp.id('fundraiser'), 'Trees', 'For trees', 10000);
insert into clubs (id, owner_id, name, slug) values ('7c000000-0000-4000-8000-0000000000d1', '7c000000-0000-4000-8000-0000000000b2', 'Club', 'mcpundo-club');
insert into events (id, club_id, title, starts_at, author_id)
values ('7c000000-0000-4000-8000-0000000000d2', '7c000000-0000-4000-8000-0000000000d1', 'Race', '2024-04-16T12:00:00Z', '7c000000-0000-4000-8000-0000000000b2');
insert into event_results (event_id, instance_start, user_id, run_id, duration_s, distance_m)
values ('7c000000-0000-4000-8000-0000000000d2', '2024-04-16T12:00:00Z', '7c000000-0000-4000-8000-0000000000a1', pg_temp.id('result'), 1500, 5000);
delete from private.mcp_logged_runs where run_id = pg_temp.id('unknown');
delete from runs where id = pg_temp.id('deleted');

select pg_temp.act_as('a1', 'c2');
set local role mcp_connector;
insert into ids select 'by-c2', pg_temp.log('by-c2', 18);
select is(pg_temp.undoable(), array['by-c2'], 'another connected app is told of the run it logged, and of none this one did');
select throws_ok($$ select mcp_undo_manual_run(pg_temp.id('other-app')) $$, 'MCPN1',
  'This app logged no run with that id, and it can take back only a run it logged itself with log_manual_run. You can ask the runner to approve deleting it with request_run_delete, or correcting it with request_run_edit, if those tools are offered; otherwise they can do it in Threkir.',
  'another connected app is refused, and told what it can ask for');
reset role;
select pg_temp.act_as('b2', 'c1');
set local role mcp_connector;
select throws_ok($$ select mcp_undo_manual_run(pg_temp.id('fine')) $$, 'MCPN1', null, 'the same app on another runner''s account is refused');
reset role;
select pg_temp.act_as('a1', 'c1');
set local role mcp_connector;
select is(pg_temp.undoable(), array['fine', 'other-app'],
  'of every run here, this app is told it can take back only the two it logged that nothing happened to');
select throws_ok($$ select mcp_undo_manual_run(pg_temp.id('typed')) $$, 'MCPN1', null, 'a run the runner typed is not its to remove');
select throws_ok($$ select mcp_undo_manual_run(pg_temp.id('unknown')) $$, 'MCPN1', null, 'nor one with no record of who logged it');
select throws_ok($$ select mcp_undo_manual_run(null) $$, 'MCPN1', null, 'nor no run at all');
select throws_ok($$ select mcp_undo_manual_run(pg_temp.id('deleted')) $$, 'MCPN1',
  'That run is not in Threkir any more: it was deleted there, so there is nothing to undo.', 'a run the runner deleted is said to be gone');
select throws_ok($$ select mcp_undo_manual_run(pg_temp.id('edited')) $$, 'MCPP1', null, 'a run with a title since is left alone');
select throws_ok($$ select mcp_undo_manual_run(pg_temp.id('public')) $$, 'MCPP1', null, 'and one made public');
select throws_ok($$ select mcp_undo_manual_run(pg_temp.id('shoes')) $$, 'MCPP1', null, 'and one in other shoes');
select throws_ok($$ select mcp_undo_manual_run(pg_temp.id('linked')) $$, 'MCPP1',
  'The runner linked this run to a planned workout themselves, so it stays. You can ask the runner to approve deleting it with request_run_delete, or correcting it with request_run_edit, if those tools are offered; otherwise they can do it in Threkir.',
  'and one linked to a planned workout by hand');
select throws_ok(format('select mcp_undo_manual_run(%L)', pg_temp.id(k)), 'MCPP1', null, 'and one with a ' || k)
  from unnest(array['photo', 'comment', 'kudos', 'reaction', 'share', 'fundraiser', 'result']) k;
reset role;
select is((select count(*)::int from runs where user_id = '7c000000-0000-4000-8000-0000000000a1'), 16, 'and every one of them is still there');
select is(pg_temp.spent(), 1, 'a refusal spends no undo');

-- ── 3. Recently deleted ──
select is((select gear_id from run_gear where run_id = pg_temp.id('fine')), '7c000000-0000-4000-8000-0000000000e1'::uuid,
  'the default shoes went on a recent run as it was saved, which is no change by the runner');
update private.feature_flags set enabled = true where name = 'recently_deleted_runs';
set local role mcp_connector;
select is((select restorable_until from mcp_undo_manual_run(pg_temp.id('fine'))), now() + interval '28 days', 'on, the reply says until when it can be restored');
select is((select row(restorable_until, repeated)::text from mcp_undo_manual_run(pg_temp.id('fine'))), row(now() + interval '28 days', true)::text,
  'and a repeat says the same');
reset role;
select is((select count(*)::int from runs where id = pg_temp.id('fine')), 0, 'the run has left the history');
select pg_temp.act_as('a1');
set local role authenticated;
select is(restore_deleted_item('run', pg_temp.id('fine')), 'restored', 'the runner restores it');
reset role;
select pg_temp.act_as('a1', 'c1');
set local role mcp_connector;
select throws_ok($$ select mcp_undo_manual_run(pg_temp.id('fine')) $$, 'MCPP1', null, 'and then it stays, whatever the app repeats');
insert into ids select 'kept', pg_temp.log('kept', 22);
reset role;
select pg_temp.act_as('a1');
set local role authenticated;
select is(move_to_trash('run', pg_temp.id('kept')), 'moved', 'the runner deletes a run the app logged and never touched');
select is(restore_deleted_item('run', pg_temp.id('kept')), 'restored', 'and restores it');
reset role;
select pg_temp.act_as('a1', 'c1');
set local role mcp_connector;
select throws_ok($$ select mcp_undo_manual_run(pg_temp.id('kept')) $$, 'MCPP1',
  'The runner restored this run from Recently deleted, so it stays. You can ask the runner to approve deleting it with request_run_delete, or correcting it with request_run_edit, if those tools are offered; otherwise they can do it in Threkir.',
  'so the app''s undo is refused');
reset role;
select is((select count(*)::int from runs where id = pg_temp.id('kept')), 1, 'and the run stays');
set local role mcp_connector;

-- ── 4. The day's limit ──
insert into ids select 'limit', pg_temp.log('limit', 20);
select is(pg_temp.undoable(), array['limit', 'other-app'], 'a run undone, or restored by the runner, is no longer one it can take back');
reset role;
update rate_limits set count = 30 where user_id = '7c000000-0000-4000-8000-0000000000a1' and bucket = 'mcp_manual_run_undo_day';
set local role mcp_connector;
select throws_like($$ select mcp_undo_manual_run(pg_temp.id('limit')) $$, 'Connected apps can take back at most 30 runs a day; try again in %', 'the 31st undo of a day is refused');
reset role;
select is((select count(*)::int from runs where id = pg_temp.id('limit')), 1, 'and its run stays');

-- ── 6. The record is cleared ──
update private.mcp_logged_runs set removed_at = now() - interval '31 days' where run_id = pg_temp.id('gone');
update private.mcp_logged_runs set created_at = now() - interval '31 days' where run_id = pg_temp.id('limit');
set local role mcp_connector;
insert into ids select 'late', pg_temp.log('late', 21);
reset role;
select is((select array_agg(run_id = pg_temp.id('limit')) from private.mcp_logged_runs where run_id in (pg_temp.id('gone'), pg_temp.id('limit'))),
  array[true], 'the next log clears the record of a run gone over 30 days, and keeps one whose run is there');

-- ── 5. Who may ──
create temporary table told (k text primary key, v text[]) on commit drop;
grant all on told to mcp_connector;
set local role mcp_connector;
insert into told select 'on', pg_temp.undoable();
reset role;
update private.feature_flags set enabled = false where name = 'mcp_training_write';
set local role mcp_connector;
insert into told select 'switched off', pg_temp.undoable();
reset role;
update private.feature_flags set enabled = true where name = 'mcp_training_write';
create or replace function private.mcp_consent_page() returns integer language sql stable security definer set search_path = '' as $$
  select coalesce(nullif(current_setting('pgtap.page', true), '')::integer, private.mcp_newest_consent_page());
$$;
create or replace function private.mcp_app_level() returns text language sql stable security definer set search_path = '' as $$
  select coalesce(nullif(current_setting('pgtap.level', true), ''), 'add');
$$;
select set_config('pgtap.page', '3', true);
set local role mcp_connector;
insert into told select 'approved on page 3', pg_temp.undoable();
reset role;
select set_config('pgtap.page', '', true), set_config('pgtap.level', 'read', true);
set local role mcp_connector;
insert into told select 'only reads', pg_temp.undoable();
reset role;
select set_config('pgtap.level', '', true);
set local role mcp_connector;
insert into told select 'allowed again', pg_temp.undoable();
reset role;
update private.feature_flags set enabled = false where name = 'mcp_training_write';
set local role mcp_connector;
select throws_ok($$ select mcp_undo_manual_run(pg_temp.id('late')) $$, 'MCPF1', null, 'with the switch off it is refused');
reset role;
update private.feature_flags set enabled = true where name = 'mcp_training_write';
delete from auth.sessions where id = '7c000000-0000-4000-8000-00000000005a';
set local role mcp_connector;
select throws_ok($$ select mcp_undo_manual_run(pg_temp.id('late')) $$, 'MCPF1', null, 'and once the app was disconnected');
insert into told select 'disconnected', pg_temp.undoable();
reset role;
select is((select jsonb_object_agg(k, v) from told), '{"on": ["late", "limit", "other-app"], "switched off": [],
    "approved on page 3": [], "only reads": [], "allowed again": ["late", "limit", "other-app"], "disconnected": []}'::jsonb,
  'and what it can take back is told only while an undo would be let through');
select ok(has_function_privilege('mcp_connector', 'public.mcp_undo_manual_run(uuid)', 'execute')
      and not has_function_privilege('anon', 'public.mcp_undo_manual_run(uuid)', 'execute')
      and not has_function_privilege('authenticated', 'public.mcp_undo_manual_run(uuid)', 'execute')
      and has_function_privilege('mcp_connector', 'public.mcp_undoable_runs(uuid[])', 'execute')
      and not has_function_privilege('anon', 'public.mcp_undoable_runs(uuid[])', 'execute')
      and not has_function_privilege('authenticated', 'public.mcp_undoable_runs(uuid[])', 'execute'), 'only the connector''s role calls them');
select ok(not has_table_privilege('mcp_connector', 'private.mcp_logged_runs', 'select, insert, update, delete')
      and not has_table_privilege('authenticated', 'private.mcp_logged_runs', 'select, insert, update, delete')
      and (select relrowsecurity from pg_class where oid = 'private.mcp_logged_runs'::regclass), 'and the record is out of reach');
select ok(private.mcp_first_page_listing('manual_run_undo') = private.mcp_newest_consent_page()
      and private.mcp_first_page_listing('training_write') = 2, 'the newest consent page is the first that listed it, and logging a run keeps its own');

select * from finish();
rollback;
