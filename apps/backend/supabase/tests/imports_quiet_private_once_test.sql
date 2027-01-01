-- Pins 20280422170000 and 20280817100300 (issue #1638, decisions § 3209, § 3690): an import of old runs
-- earns badges without announcing them, a run brought back from a backup counts
-- as an import, and what an import must not do that was right already.

begin;
select plan(22);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values
  ('1c000000-0000-0000-0000-0000000000a1', 'authenticated', 'authenticated', 'importer@quiet.local', '', now(), now()),
  ('1c000000-0000-0000-0000-0000000000a2', 'authenticated', 'authenticated', 'follower@quiet.local', '', now(), now()),
  ('1c000000-0000-0000-0000-0000000000a3', 'authenticated', 'authenticated', 'mixed@quiet.local', '', now(), now());
insert into user_profiles (id, display_name) values
  ('1c000000-0000-0000-0000-0000000000a1', 'Importer'),
  ('1c000000-0000-0000-0000-0000000000a2', 'Follower'),
  ('1c000000-0000-0000-0000-0000000000a3', 'Mixed');
select tests.confirm_consent();
insert into user_follows (follower_id, followee_id)
values ('1c000000-0000-0000-0000-0000000000a2', '1c000000-0000-0000-0000-0000000000a1');
insert into gear (id, owner_id, kind, name, is_default)
values ('1c000000-0000-0000-0000-0000000000b1', '1c000000-0000-0000-0000-0000000000a1', 'shoe', 'Today''s pair', true);
insert into safety_contacts (owner_id, contact_email)
values ('1c000000-0000-0000-0000-0000000000a1', 'contact@quiet.local');
update safety_contacts set confirmed_at = now()
 where owner_id = '1c000000-0000-0000-0000-0000000000a1';
delete from notifications;
delete from jobs;

create or replace function pg_temp.notices(p_user uuid, p_kind text)
returns int language sql as $$
  select count(*)::int from notifications where user_id = p_user and kind = p_kind
$$;

-- A history arriving one run per statement, each longer than the last. No
-- visibility is sent, as the phone's importers send none.
insert into runs (id, user_id, started_at, duration_s, distance_m, source, external_id, metadata)
values ('1c000000-0000-0000-0000-00000000f001', '1c000000-0000-0000-0000-0000000000a1',
        now() - interval '900 days', 1500, 5000, 'strava', 'strava:9001', '{"imported_from":"strava"}');
create temp table after_first as
  select count(*)::int as n from achievements where user_id = '1c000000-0000-0000-0000-0000000000a1';
insert into runs (id, user_id, started_at, duration_s, distance_m, source, external_id, metadata)
values ('1c000000-0000-0000-0000-00000000f002', '1c000000-0000-0000-0000-0000000000a1',
        now() - interval '800 days', 14400, 42500, 'garmin', 'garmin:9002', '{"imported_from":"garmin"}');
insert into runs (id, user_id, started_at, duration_s, distance_m, source, external_id, metadata)
values ('1c000000-0000-0000-0000-00000000f003', '1c000000-0000-0000-0000-0000000000a1',
        now() - interval '700 days', 40000, 101000, 'app', null, '{"imported_from":"csv"}');

select cmp_ok((select count(*)::int from achievements where user_id = '1c000000-0000-0000-0000-0000000000a1'),
  '>', (select n from after_first), 'each longer imported run climbs further tiers');
select is(pg_temp.notices('1c000000-0000-0000-0000-0000000000a1', 'achievement'), 0,
  'and none of those badges is announced');
select is(pg_temp.notices('1c000000-0000-0000-0000-0000000000a1', 'personal_record'), 0,
  'nor is any old personal record');
select is((select count(*)::int from runs
            where user_id = '1c000000-0000-0000-0000-0000000000a1' and (is_public or followers_only)), 0,
  'a run that arrives with no visibility is private');
select throws_ok(
  $$insert into runs (user_id, started_at, duration_s, distance_m, source, external_id)
    values ('1c000000-0000-0000-0000-0000000000a1', now() - interval '900 days', 1500, 5000, 'strava', 'strava:9001')$$,
  '23505', null, 'the same activity cannot be stored twice');

-- An old import the runner's default made public.
insert into runs (id, user_id, started_at, duration_s, distance_m, source, is_public, metadata)
values ('1c000000-0000-0000-0000-00000000f004', '1c000000-0000-0000-0000-0000000000a1',
        now() - interval '30 days', 1500, 5000, 'strava', true, '{"imported_from":"strava"}');
select is(pg_temp.notices('1c000000-0000-0000-0000-0000000000a2', 'run_completed'), 0,
  'an old public import tells no follower');

-- This morning's activity, synced from Strava as a run like any other.
insert into runs (id, user_id, started_at, duration_s, distance_m, source, is_public, metadata)
values ('1c000000-0000-0000-0000-00000000f005', '1c000000-0000-0000-0000-0000000000a1',
        now() - interval '3 hours', 1500, 5000, 'strava', true, '{"imported_from":"strava"}');
select is(pg_temp.notices('1c000000-0000-0000-0000-0000000000a2', 'run_completed'), 1,
  'today''s public Strava activity tells a follower once');

-- A run recorded here, then brought back from a backup the same day.
delete from notifications;
delete from jobs;
insert into runs (id, user_id, started_at, duration_s, distance_m, source, is_public, metadata)
values ('1c000000-0000-0000-0000-00000000f006', '1c000000-0000-0000-0000-0000000000a1',
        now() - interval '6 hours', 1500, 5100, 'app', true,
        jsonb_build_object('restored_at', now()));
select is(pg_temp.notices('1c000000-0000-0000-0000-0000000000a2', 'run_completed'), 0,
  'a run brought back today is not announced to followers');
select is((select count(*)::int from jobs where kind = 'safety_email'), 0,
  'nor to safety contacts');
select is((select count(*)::int from run_gear where run_id = '1c000000-0000-0000-0000-00000000f006'), 0,
  'and takes no default shoe');
select ok((select is_public from runs where id = '1c000000-0000-0000-0000-00000000f006'),
  'it comes back with the visibility it had');

-- The same run without the stamp is a run recorded here.
insert into runs (id, user_id, started_at, duration_s, distance_m, source, is_public, metadata)
values ('1c000000-0000-0000-0000-00000000f007', '1c000000-0000-0000-0000-0000000000a1',
        now() - interval '1 hour', 1500, 5100, 'app', true, '{}');
select is(pg_temp.notices('1c000000-0000-0000-0000-0000000000a2', 'run_completed'), 1,
  'a run recorded here still tells followers');
select is((select count(*)::int from jobs where kind = 'safety_email' and payload ->> 'template' = 'finish'), 1,
  'and safety contacts');
select is((select count(*)::int from run_gear where run_id = '1c000000-0000-0000-0000-00000000f007'), 1,
  'and takes the default shoe');

-- Restored history waits behind everyone's ordinary work.
select ok(private.run_is_import('app', '{"restored_at":"2026-12-23T00:00:00Z"}'), 'a restored run is an import');
select ok(private.run_is_import('watch', '{"imported_from":"csv"}'), 'so is one from a file');
select ok(not private.run_is_import('app', '{"title":"restored_at"}'), 'a title that says so is not');
select ok(not private.run_is_import('app', null), 'nor is a run with no details');

-- Quiet covers the import's own statement and no later one.
delete from notifications;
insert into runs (id, user_id, started_at, duration_s, distance_m, source, metadata)
values ('1c000000-0000-0000-0000-00000000f101', '1c000000-0000-0000-0000-0000000000a3',
        now() - interval '400 days', 1500, 5000, 'strava', '{"imported_from":"strava"}');
select is(pg_temp.notices('1c000000-0000-0000-0000-0000000000a3', 'achievement'), 0,
  'an old import on its own announces nothing');
insert into runs (id, user_id, started_at, duration_s, distance_m, source, metadata)
values ('1c000000-0000-0000-0000-00000000f102', '1c000000-0000-0000-0000-0000000000a3',
        now() - interval '2 hours', 14400, 42500, 'app', '{}');
select cmp_ok(pg_temp.notices('1c000000-0000-0000-0000-0000000000a3', 'achievement'), '>', 0,
  'a marathon recorded here straight after still announces its badges');

delete from notifications;
insert into runs (id, user_id, started_at, duration_s, distance_m, source, metadata) values
  ('1c000000-0000-0000-0000-00000000f103', '1c000000-0000-0000-0000-0000000000a3',
   now() - interval '300 days', 1500, 5000, 'strava', '{"imported_from":"strava"}'),
  ('1c000000-0000-0000-0000-00000000f104', '1c000000-0000-0000-0000-0000000000a3',
   now() - interval '10 days', 40000, 101000, 'app', '{}');
select cmp_ok(pg_temp.notices('1c000000-0000-0000-0000-0000000000a3', 'achievement'), '>', 0,
  'a run recorded here and synced late keeps its badges'' announcement beside an import');

delete from notifications;
delete from achievements where user_id = '1c000000-0000-0000-0000-0000000000a3';
insert into integrations (user_id, provider, external_id, last_sync_at)
values ('1c000000-0000-0000-0000-0000000000a3', 'strava', '990001', now() - interval '20 days');
insert into webhook_events (provider, event_id) values ('strava', '990001:105:create:1790000000');
insert into runs (id, user_id, started_at, duration_s, distance_m, source, metadata, external_id)
values ('1c000000-0000-0000-0000-00000000f105', '1c000000-0000-0000-0000-0000000000a3',
        now() - interval '3 hours', 1500, 5000, 'strava', '{"imported_from":"strava"}', 'strava:105');
select cmp_ok(pg_temp.notices('1c000000-0000-0000-0000-0000000000a3', 'achievement'), '>', 0,
  'nor is a run a linked Strava account delivers today silenced');

select * from finish();
rollback;
