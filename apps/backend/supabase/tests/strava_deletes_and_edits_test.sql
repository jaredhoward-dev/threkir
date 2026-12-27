-- Pins 20280628140200 to 20280628140400 and 20280629140100 (decisions § 3412,
-- § 3425): what a deletion or
-- an edit on Strava does to the run imported from it.
--
--   1. Only a run the server imported is followed; the runner's archive and a
--      run recorded here are not.
--   2. An edit is taken field by field, and only where the run still says what
--      Strava said. A crop waits for its track, and is taken once.
--   3. A deletion asks before it acts, puts the run in Recently deleted for
--      about two days, tells the runner once, and erases it then, restored or
--      not. A run whose fundraiser took money stays.
--   4. With a switch off it is remembered, and acted on once it is on.
--   5. A run restored from Recently deleted is followed, without taking the
--      runner's own title for Strava's.
--   6. A deletion no worker has taken up is queued again.
begin;
select plan(79);

create function pg_temp.u(p text) returns uuid language sql immutable as
$$ select ('5f000000-0000-4000-8000-' || lpad(p, 12, '0'))::uuid $$;
create function pg_temp.become(p_user uuid) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', case when p_user is null then '' else json_build_object('sub', p_user, 'role', 'authenticated')::text end, true);
end $$;
create function pg_temp.told(p_user uuid) returns integer language sql as
$$ select count(*)::integer from notifications where user_id = p_user and kind = 'strava_run_removed' $$;
create function pg_temp.edit(p_id bigint, p_name text, p_type text default 'run', p_distance numeric default 5000,
                             p_duration numeric default 1500, p_stored boolean default false) returns text language sql as
$$ select take_strava_edit(pg_temp.u('a1'), p_id, p_name, p_type, 'Run', '2028-06-01T07:00:00Z', p_distance, p_duration, 20, 150,
                           p_stored, case when p_stored then pg_temp.u('a1') || '/' || pg_temp.u(p_id::text) || '.json.gz' end, '{"fastest_5k_s": 1400}') $$;

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
select pg_temp.u(k), 'authenticated', 'authenticated', k || '@stravaedits.local', '', now(), now() from unnest(array['a1', 'b2']) k;
select tests.confirm_consent();
insert into private.feature_flags (name, enabled) values ('strava_deletes', true), ('recently_deleted', true), ('recently_deleted_runs', true)
  on conflict (name) do update set enabled = true;

insert into runs (id, user_id, started_at, duration_s, distance_m, source, external_id, activity_type, is_public, metadata)
select pg_temp.u(n::text), pg_temp.u('a1'), '2028-06-01T07:00:00Z', 1500, 5000, 'strava', 'strava:' || n, 'run', true,
       '{"title": "Morning Run", "imported_at": "2028-06-01T08:00:00Z", "import_provenance": "recorded"}'
  from generate_series(1, 6) n;
insert into runs (id, user_id, started_at, duration_s, distance_m, source, external_id, metadata) values
  (pg_temp.u('8'), pg_temp.u('a1'), '2028-06-02T07:00:00Z', 1500, 5000, 'app', 'strava:8', '{"import_provenance": "recorded"}');
select pg_temp.become(pg_temp.u('a1'));
insert into runs (id, user_id, started_at, duration_s, distance_m, source, external_id, metadata) values
  (pg_temp.u('7'), pg_temp.u('a1'), '2028-06-03T07:00:00Z', 1500, 5000, 'strava', 'strava:7', '{"import_provenance": "recorded"}');
select pg_temp.become(null);

-- ── 1. Which runs are followed ──
select is(follows_strava_activity(pg_temp.u('a1'), 1), true, 'a run the link imported is followed');
select is(follows_strava_activity(pg_temp.u('a1'), 7), false, 'a run from the runner''s own archive is not');
select is(follows_strava_activity(pg_temp.u('a1'), 8), false, 'nor one recorded here that Strava also has');
select is(follows_strava_activity(pg_temp.u('b2'), 1), false, 'nor for another athlete');
select is(remove_run_deleted_on_strava(pg_temp.u('a1'), 7, now(), true), 'not_followed', 'an archive run is not removed, even confirmed');
select is(remove_run_deleted_on_strava(pg_temp.u('a1'), 8, now(), true), 'not_followed', 'nor one recorded here');
select is(remove_run_deleted_on_strava(pg_temp.u('b2'), 1, now(), true), 'not_followed', 'nor another athlete''s');
select is(pg_temp.edit(7, 'Renamed'), 'gone', 'and an archive run takes no edit');

-- ── 2. Edits ──
select is(pg_temp.edit(1, 'Tempo'), 'done', 'a new name is taken at once');
select is((select metadata ->> 'title' from runs where id = pg_temp.u('1')), 'Tempo', 'and the run carries it');
update runs set metadata = metadata || '{"title": "Mine"}' where id = pg_temp.u('1');
select is(pg_temp.edit(1, 'Tempo two'), 'done', 'a name the runner changed here is not an error');
select is((select metadata ->> 'title' from runs where id = pg_temp.u('1')), 'Mine', 'and the runner''s name stays');
select is(pg_temp.edit(1, 'Tempo', 'walk'), 'done', 'a new type is taken beside it');
select is((select activity_type from runs where id = pg_temp.u('1')), 'walk', 'and the run changes to it');
select is(pg_temp.edit(1, 'Tempo', null), 'done', 'a type that is no longer a run here is left alone');
select is((select activity_type from runs where id = pg_temp.u('1')), 'walk', 'and the run keeps the one it had');

select is(pg_temp.edit(2, 'Morning Run', 'run', 4000, 1200), 'track_changed', 'a crop asks for its track');
select is((select distance_m::integer from runs where id = pg_temp.u('2')), 5000, 'and changes nothing until it is stored');
select is(pg_temp.edit(2, 'Morning Run', 'run', 4000, 1200), 'track_changed', 'so a second attempt asks again');
select is(pg_temp.edit(2, 'Morning Run', 'run', 4000, 1200, true), 'done', 'once stored the figures are taken');
select results_eq($$ select distance_m::integer, duration_s::integer, fastest_5k_s::integer, fastest_10k_s::integer, track_url is not null from runs where id = pg_temp.u('2') $$,
  $$ values (4000, 1200, 1400, null::integer, true) $$, 'with the bests of the new track');
select is(pg_temp.edit(2, 'Morning Run', 'run', 4000, 1200), 'done', 'and the same event again asks for nothing');
update runs set distance_m = 5100 where id = pg_temp.u('3');
select is(pg_temp.edit(3, 'Morning Run', 'run', 4000, 1200), 'done', 'a distance the runner changed here is left alone');
select is((select distance_m::integer from runs where id = pg_temp.u('3')), 5100, 'and the runner''s distance stays');

-- ── 3. Deletions ──
select is(remove_run_deleted_on_strava(pg_temp.u('a1'), 1, now(), false), 'ask_strava', 'a deletion is asked about first');
select isnt_empty($$ select 1 from runs where id = pg_temp.u('1') $$, 'and nothing happens on the asking');
select is(remove_run_deleted_on_strava(pg_temp.u('a1'), 1, now(), true), 'removed', 'a confirmed one removes the run');
select is_empty($$ select 1 from runs where id = pg_temp.u('1') $$, 'it is off the account');
select is(pg_temp.told(pg_temp.u('a1')), 1, 'the runner is told');
select is(remove_run_deleted_on_strava(pg_temp.u('a1'), 1, now(), true), 'already_known', 'the same event again changes nothing');
select is(pg_temp.told(pg_temp.u('a1')), 1, 'and says nothing');
select is(pg_temp.edit(1, 'Late'), 'gone', 'an edit arriving after it finds no run');
select pg_temp.become(pg_temp.u('a1'));
select ok((select expires_at between now() + interval '45 hours' and now() + interval '47 hours' from list_deleted_items() where item_id = pg_temp.u('1')),
  'Recently deleted shows the two days it has');
select is((select gone_on_strava from run_deletions where run_id = pg_temp.u('1')), true, 'the record of the deletion says Strava was why');
select isnt(restore_deleted_item('run', pg_temp.u('1')), null, 'it can be restored meanwhile');
select is_empty($$ select 1 from run_deletions where run_id = pg_temp.u('1') $$, 'and a restore clears that');
select pg_temp.become(null);
select is((select is_public or followers_only from runs where id = pg_temp.u('1')), false, 'to the runner alone');
select private.sweep_strava_deletions();
select isnt_empty($$ select 1 from runs where id = pg_temp.u('1') $$, 'the sweep leaves it its time');
update private.followed_strava_activities set erase_after = now() - interval '1 minute' where activity_id = 1 and user_id = pg_temp.u('a1');
select private.sweep_strava_deletions();
select is_empty($$ select 1 from runs where id = pg_temp.u('1') union all select 1 from deleted_items where item_id = pg_temp.u('1') $$,
  'and erases it after, restored or not');
select is((select gone_on_strava from run_deletions where run_id = pg_temp.u('1')), true, 'which the record says too');
select pg_temp.become(pg_temp.u('a1'));
insert into runs (id, user_id, started_at, duration_s, distance_m, source, external_id, metadata) values
  (pg_temp.u('1'), pg_temp.u('a1'), '2028-06-01T07:00:00Z', 1500, 5000, 'strava', 'strava:1', '{"title": "Kept on a phone"}');
select is_empty($$ select 1 from runs where id = pg_temp.u('1') $$, 'a phone that kept a copy cannot save it again');
insert into runs (id, user_id, started_at, duration_s, distance_m, source, external_id, metadata) values
  (pg_temp.u('91'), pg_temp.u('a1'), '2028-06-01T07:00:00Z', 1500, 5000, 'strava', 'strava:1', '{"title": "From my archive"}');
select isnt_empty($$ select 1 from runs where id = pg_temp.u('91') $$, 'the runner''s own archive still brings the activity in');
select pg_temp.become(null);

insert into runs (id, user_id, started_at, duration_s, distance_m, source, external_id, activity_type, is_public, metadata)
select pg_temp.u(n::text), pg_temp.u('a1'), '2028-06-01T07:00:00Z', 1500, 5000, 'strava', 'strava:' || n, 'run', true,
       '{"title": "Evening Run", "imported_at": "2028-06-01T08:00:00Z", "import_provenance": "recorded"}'
  from generate_series(9, 10) n;
select pg_temp.become(pg_temp.u('a1'));
select move_to_trash('run', pg_temp.u('9'));
select is((select gone_on_strava from list_deleted_items() where item_id = pg_temp.u('9')), false, 'a run deleted here is not said to be gone on Strava');
select pg_temp.become(null);
select is(remove_run_deleted_on_strava(pg_temp.u('a1'), 9, now(), true), 'already_deleted', 'a run already in Recently deleted stays there');
select is((select content #>> '{runs,0,is_public}' from deleted_items where item_id = pg_temp.u('9')), 'false', 'to come back to the runner alone');
select pg_temp.become(pg_temp.u('a1'));
select is((select gone_on_strava from list_deleted_items() where item_id = pg_temp.u('9')), true, 'and Recently deleted can say a restore does not keep it');
select is((select gone_on_strava from run_deletions where run_id = pg_temp.u('9')), true, 'as a phone''s Keep is told');
select isnt(restore_deleted_item('run', pg_temp.u('9')), null, 'it can be restored for the time left');
select is_empty($$ select 1 from run_deletions where run_id = pg_temp.u('9') $$, 'which clears the record');
select move_to_trash('run', pg_temp.u('9'));
select results_eq($$ select l.gone_on_strava, g.gone_on_strava from list_deleted_items() l join run_deletions g on g.run_id = l.item_id where l.item_id = pg_temp.u('9') $$,
  $$ values (true, true) $$, 'and deleted here again, both still say it is gone on Strava');

-- ── Restored with nothing held about it, as before 20280628140200 ──
select move_to_trash('run', pg_temp.u('10'));
select pg_temp.become(null);
update deleted_items set content = jsonb_set(content, '{runs,0,metadata,title}', '"Mine"') where item_id = pg_temp.u('10');
delete from private.followed_strava_activities where activity_id = 10 and user_id = pg_temp.u('a1');
select pg_temp.become(pg_temp.u('a1'));
select isnt(restore_deleted_item('run', pg_temp.u('10')), null, 'a run nothing is held about can be restored');
select pg_temp.become(null);
select results_eq($$ select name, activity_type, distance_m from private.followed_strava_activities where activity_id = 10 and user_id = pg_temp.u('a1') $$,
  $$ values (null::text, null::text, null::numeric) $$, 'and is followed with nothing taken for Strava''s own');
select is(pg_temp.edit(10, 'Theirs'), 'done', 'so an edit on Strava is not an error');
select is((select metadata ->> 'title' from runs where id = pg_temp.u('10')), 'Mine', 'and the title the runner gave it stays');

select remove_run_deleted_on_strava(pg_temp.u('a1'), 4, now() - interval '5 days', true);
select ok((select erase_after > now() + interval '11 hours' from private.followed_strava_activities where activity_id = 4 and user_id = pg_temp.u('a1')),
  'an event that came days late still leaves half a day');

insert into instructor_payout_accounts (user_id, stripe_connect_account_id, charges_enabled) values (pg_temp.u('a1'), 'acct_test_strava_edits', true);
insert into fundraisers (id, owner_user_id, run_id, charity_name, title, goal_cents) values
  (pg_temp.u('31'), pg_temp.u('a1'), pg_temp.u('5'), 'Red Cross', 'Run for relief', 50000);
insert into donations (fundraiser_id, owner_user_id, amount_cents, currency, status) values (pg_temp.u('31'), pg_temp.u('a1'), 500, 'usd', 'paid');
select is(remove_run_deleted_on_strava(pg_temp.u('a1'), 5, now(), true), 'kept', 'a run whose fundraiser took money is kept');
select isnt_empty($$ select 1 from runs where id = pg_temp.u('5') $$, 'and is still there');
select private.sweep_strava_deletions();
select isnt_empty($$ select 1 from runs where id = pg_temp.u('5') $$, 'after the sweep too');

-- ── 4. The switch ──
update private.feature_flags set enabled = false where name = 'strava_deletes';
select is(remove_run_deleted_on_strava(pg_temp.u('a1'), 6, now(), true), 'waiting', 'with the switch off a deletion is remembered');
select private.sweep_strava_deletions();
select isnt_empty($$ select 1 from runs where id = pg_temp.u('6') $$, 'and the run stays');
update private.feature_flags set enabled = true where name = 'strava_deletes';
select private.sweep_strava_deletions();
select is_empty($$ select 1 from runs where id = pg_temp.u('6') $$, 'until it is on');

delete from runs where id = pg_temp.u('3');
select is((select gone_on_strava from run_deletions where run_id = pg_temp.u('3')), false, 'a run the runner deleted here is not marked');
select pg_temp.become(pg_temp.u('a1'));
insert into runs (id, user_id, started_at, duration_s, distance_m, source, external_id, metadata) values
  (pg_temp.u('3'), pg_temp.u('a1'), '2028-06-01T07:00:00Z', 1500, 5000, 'strava', 'strava:3', '{"title": "Kept"}');
select isnt_empty($$ select 1 from runs where id = pg_temp.u('3') $$, 'and a phone may keep that one');
select pg_temp.become(null);

-- ── 6. A deletion no worker has taken up ──
insert into integrations (user_id, provider, external_id) values (pg_temp.u('a1'), 'strava', '777');
create function pg_temp.queued() returns integer language sql as
$$ select count(*)::integer from jobs where kind = 'strava_event' and payload ->> 'owner_id' = '777' and payload ->> 'aspect_type' = 'delete' and status = 'queued' $$;
select report_strava_deletion(778, 2, 1800000000);
select is_empty($$ select 1 from private.reported_strava_deletions where athlete_id = 778 $$, 'a deletion for nobody linked here leaves nothing');
select report_strava_deletion(777, 2, 1800000000);
select report_strava_deletion(777, 2, 1800000000);
select private.sweep_strava_deletions();
select is(pg_temp.queued(), 0, 'a fresh report is left to the job the webhook queued');
update private.reported_strava_deletions set reported_at = now() - interval '2 hours' where athlete_id = 777;
select private.sweep_strava_deletions();
select private.sweep_strava_deletions();
select is(pg_temp.queued(), 1, 'one nobody took up is queued again, once at a time');
select is((select (payload ->> 'object_id')::bigint from jobs where kind = 'strava_event' and payload ->> 'owner_id' = '777'), 2::bigint, 'for the same activity');
update jobs set status = 'done' where kind = 'strava_event' and payload ->> 'owner_id' = '777';
select private.sweep_strava_deletions();
select is(pg_temp.queued(), 1, 'and again when a worker that knows nothing of deletions ended it');
select is(remove_run_deleted_on_strava(pg_temp.u('a1'), 2, now(), false), 'ask_strava', 'a worker that takes it up');
select is_empty($$ select 1 from private.reported_strava_deletions where athlete_id = 777 $$, 'ends the report');
select report_strava_deletion(777, 2, 1800000000);
update private.reported_strava_deletions set reported_at = now() - interval '31 days' where athlete_id = 777;
select private.sweep_strava_deletions();
select is_empty($$ select 1 from private.reported_strava_deletions where athlete_id = 777 $$, 'and none is held past 30 days');
update integrations set disconnected_at = now(), disconnected_reason = 'user_initiated' where user_id = pg_temp.u('a1') and provider = 'strava';
select report_strava_deletion(777, 2, 1800000000);
update private.reported_strava_deletions set reported_at = now() - interval '2 hours' where athlete_id = 777;
update jobs set status = 'done' where kind = 'strava_event' and payload ->> 'owner_id' = '777';
select private.sweep_strava_deletions();
select is(pg_temp.queued(), 1, 'one for a link that has ended is recorded and queued again too');
select is(remove_run_deleted_on_strava(pg_temp.u('a1'), 2, now(), false), 'ask_strava', 'its run is still followed');
select is_empty($$ select 1 from private.reported_strava_deletions where athlete_id = 777 $$, 'and taking it up ends that report');

-- ── What is held goes with the run ──
delete from runs where id = pg_temp.u('3');
select private.forget_gone_strava_activities();
select is_empty($$ select 1 from private.followed_strava_activities where activity_id = 3 and user_id = pg_temp.u('a1') $$, 'a run deleted for good takes its row');
select isnt_empty($$ select 1 from private.followed_strava_activities where activity_id = 2 and user_id = pg_temp.u('a1') $$, 'a run still here keeps it');
select has_index('private', 'followed_strava_activities', 'followed_strava_activities_deleted', 'the sweep reads an index');

select pg_temp.become(pg_temp.u('a1'));
set local role authenticated;
select throws_ok($$ select remove_run_deleted_on_strava(pg_temp.u('a1'), 2, now(), true) $$, '42501', null, 'a runner cannot call it');
select throws_ok($$ select report_strava_deletion(777, 2, 1800000000) $$, '42501', null, 'nor report a deletion');
reset role;

select * from finish();
rollback;
