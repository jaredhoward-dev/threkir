-- A long history imported from every provider reaches nobody and counts once
-- (issue #1638). The cells are pinned one run at a time by
-- imports_quiet_private_once_test.sql and its siblings; this file writes the
-- flood: 160 runs over four years, one statement a run as web and the Strava
-- sync write them and in batches through save_imported_runs as the files and
-- the phone do, for a runner with followers, a phone that takes pushes, a
-- safety contact and a default shoe. Then the same import again.

begin;
select plan(20);

set local timezone = 'UTC';

insert into auth.users (id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at)
select ('1e000000-0000-0000-0000-0000000000a' || n)::uuid, 'authenticated', 'authenticated',
       'flood-' || n || '@imports.local', '', now(), now(), now()
  from generate_series(1, 4) n;
insert into user_profiles (id, display_name)
select ('1e000000-0000-0000-0000-0000000000a' || n)::uuid, 'Flood ' || n from generate_series(1, 4) n;
select tests.confirm_consent();
insert into user_follows (follower_id, followee_id)
select ('1e000000-0000-0000-0000-0000000000a' || n)::uuid, '1e000000-0000-0000-0000-0000000000a1'
  from generate_series(2, 4) n;
insert into device_tokens (user_id, token, platform)
select ('1e000000-0000-0000-0000-0000000000a' || n)::uuid, 'flood-token-' || n, 'android'
  from generate_series(1, 4) n;
insert into gear (owner_id, kind, name, is_default)
values ('1e000000-0000-0000-0000-0000000000a1', 'shoe', 'Flood pair', true);
insert into safety_contacts (owner_id, contact_email)
values ('1e000000-0000-0000-0000-0000000000a1', 'flood-contact@imports.local');
update safety_contacts set confirmed_at = now()
 where owner_id = '1e000000-0000-0000-0000-0000000000a1';
delete from notifications;
delete from jobs;

-- Run n: provider by turn, nine days apart, the newest eight days old. Each
-- is a little faster than the one before it in the file, so bests and badge
-- tiers are climbed one run at a time.
create function pg_temp.history(p_from int, p_to int)
returns table (id uuid, started_at timestamptz, source text, external_id text, distance_m int, duration_s int, track_url text)
language sql as $$
  select ('1e000000-0000-0000-0000-' || lpad(n::text, 12, '0'))::uuid,
         now() - interval '8 days' - (160 - n) * interval '9 days',
         (array['strava', 'garmin', 'healthkit', 'healthconnect'])[1 + n % 4],
         (array['strava', 'garmin', 'healthkit', 'healthconnect'])[1 + n % 4] || ':7000' || n,
         (array[5000, 10000, 21098, 42195])[1 + (n / 4) % 4],
         (array[1800, 3800, 8200, 17000])[1 + (n / 4) % 4] - n,
         '1e000000-0000-0000-0000-0000000000a1/1e000000-0000-0000-0000-' || lpad(n::text, 12, '0') || '.json.gz'
    from generate_series(p_from, p_to) n;
$$;
grant execute on function pg_temp.history(int, int) to authenticated;

create function pg_temp.import_all() returns int language plpgsql as $$
declare r record; v_saved int := 0; v_batch int; v_n int;
begin
  for r in select * from pg_temp.history(1, 80) loop
    insert into public.runs (id, user_id, started_at, source, external_id, distance_m, duration_s, track_url, metadata)
    values (r.id, '1e000000-0000-0000-0000-0000000000a1', r.started_at, r.source, r.external_id,
            r.distance_m, r.duration_s, r.track_url, jsonb_build_object('imported_from', r.source))
    on conflict do nothing;
    get diagnostics v_n = row_count;
    v_saved := v_saved + v_n;
  end loop;
  for v_batch in 0 .. 1 loop
    select v_saved + count(*) into v_saved
      from public.save_imported_runs(
        (select jsonb_agg(jsonb_build_object('run', jsonb_build_object(
                  'id', h.id, 'user_id', '1e000000-0000-0000-0000-0000000000a1', 'started_at', h.started_at,
                  'source', h.source, 'external_id', h.external_id, 'distance_m', h.distance_m,
                  'duration_s', h.duration_s, 'track_url', h.track_url, 'metadata', '{}'::jsonb)))
           from pg_temp.history(81 + v_batch * 40, 120 + v_batch * 40) h), 180) s
     where s.outcome = 'saved';
  end loop;
  return v_saved;
end;
$$;

create function pg_temp.counted() returns jsonb language sql as $$
  select jsonb_build_object(
    'runs', (select count(*) from public.runs where user_id = '1e000000-0000-0000-0000-0000000000a1'),
    'metres', (select sum(distance_m) from public.runs where user_id = '1e000000-0000-0000-0000-0000000000a1'),
    'activities', (select count(*) from public.activities where user_id = '1e000000-0000-0000-0000-0000000000a1'),
    'records', (select jsonb_object_agg(distance, best_time_s) from public.personal_records
                 where user_id = '1e000000-0000-0000-0000-0000000000a1'),
    'badges', (select count(*) from public.achievements where user_id = '1e000000-0000-0000-0000-0000000000a1'),
    'jobs', (select count(*) from public.jobs));
$$;

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"1e000000-0000-0000-0000-0000000000a1","role":"authenticated"}';
select is(pg_temp.import_all(), 160, 'every run of the history is saved');
select is((select count(*)::int from runs where user_id = '1e000000-0000-0000-0000-0000000000a1'
            and (is_public or followers_only or safety_audience)), 0,
  'none of them is shown to anyone: the import named no visibility');
set local "request.jwt.claims" = '{"sub":"1e000000-0000-0000-0000-0000000000a2","role":"authenticated"}';
select is((select count(*)::int from runs where user_id = '1e000000-0000-0000-0000-0000000000a1'), 0,
  'a follower reads none of them');
reset role;
set local "request.jwt.claims" = '';

select is((select count(*)::int from notifications), 0, 'nobody is told anything, in any kind of notice');
select is((select count(*)::int from jobs
            where kind not in ('map_match', 'segment_match', 'run_climb', 'run_motion')), 0,
  'no push, email or text is queued');
select is((select count(*)::int from jobs where lane <> 2), 0,
  'and the work on the tracks waits behind everyone else''s');
select is((select count(*)::int from (
             select 1 from jobs group by kind, payload ->> 'run_id' having count(*) > 1) d), 0,
  'each kind of it is queued once a run');
select is((select count(*)::int from run_gear), (select count(*)::int from run_gear rg
            join runs r on r.id = rg.run_id where r.user_id <> '1e000000-0000-0000-0000-0000000000a1'),
  'no run takes today''s shoe');
select is((select count(*)::int from activities where user_id = '1e000000-0000-0000-0000-0000000000a1'), 160,
  'the history lists each run once');
select ok((select count(*) from achievements where user_id = '1e000000-0000-0000-0000-0000000000a1') > 5,
  'badges were earned on the way, so the silence above is not an empty one');
select ok((select count(*) from personal_record_improvements
            where user_id = '1e000000-0000-0000-0000-0000000000a1') > 20,
  'and records fell run after run');
select is((select count(*)::int from personal_records where user_id = '1e000000-0000-0000-0000-0000000000a1'), 4,
  'of which one a distance is held');

create temporary table first_pass as select pg_temp.counted() as c;
set local role authenticated;
set local "request.jwt.claims" = '{"sub":"1e000000-0000-0000-0000-0000000000a1","role":"authenticated"}';
select is(pg_temp.import_all(), 0, 'the same import again saves nothing');
reset role;
set local "request.jwt.claims" = '';
select is(pg_temp.counted(), (select c from first_pass), 'and moves no figure');
select is((select count(*)::int from notifications), 0, 'and is as quiet');

-- The worker's own writes over those runs: a best inside a long run.
update runs set fastest_5k_s = 900
 where user_id = '1e000000-0000-0000-0000-0000000000a1' and distance_m > 20000;
select is((select count(*)::int from notifications), 0,
  'a faster best found later inside old runs is not announced either');
select is((select best_time_s from personal_records
            where user_id = '1e000000-0000-0000-0000-0000000000a1' and distance = '5k'), 900,
  'though it is counted');

-- A runner whose default is public: the sync sends it with each run.
insert into runs (user_id, started_at, source, external_id, distance_m, duration_s, is_public, metadata)
select '1e000000-0000-0000-0000-0000000000a1', now() - n * interval '11 days' - interval '8 days', 'strava',
       'strava:8000' || n, 5000, 1700, true, '{"imported_from":"strava"}'
  from generate_series(1, 30) n;
select is((select count(*)::int from notifications), 0, 'thirty old public runs tell no follower');
select is((select count(*)::int from jobs
            where kind not in ('map_match', 'segment_match', 'run_climb', 'run_motion')), 0,
  'and push nothing');

-- One recorded here, so the counts above could have been anything but nought.
insert into runs (user_id, started_at, source, distance_m, duration_s, is_public, metadata)
values ('1e000000-0000-0000-0000-0000000000a1', now() - interval '1 hour', 'app', 5000, 1700, true, '{}');
select is((select count(*)::int from notifications where kind = 'run_completed'), 3,
  'a run recorded here today still tells each follower');

select * from finish();
rollback;
