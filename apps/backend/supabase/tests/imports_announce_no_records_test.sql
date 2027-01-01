-- Pins 20280817100300 (issue #1638, decisions § 3690): an import announces
-- no record and no badge, however recent its runs, and a linked Strava account
-- still announces the run it delivers as it happens.

begin;
select plan(21);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
select ('1a000000-0000-0000-0000-0000000000a' || n)::uuid, 'authenticated', 'authenticated',
       'news-' || n || '@imports.local', '', now(), now()
  from generate_series(1, 7) n;
insert into user_profiles (id, display_name)
select ('1a000000-0000-0000-0000-0000000000a' || n)::uuid, 'News ' || n from generate_series(1, 7) n;
select tests.confirm_consent();
delete from notifications;

create function pg_temp.told(p_user int) returns int language sql as $$
  select count(*)::int from public.notifications
   where user_id = ('1a000000-0000-0000-0000-0000000000a' || p_user)::uuid
     and kind in ('personal_record', 'achievement');
$$;
create function pg_temp.add(p_user int, p_source text, p_ago interval, p_secs int, p_meta jsonb default '{}')
returns void language sql as $$
  insert into public.runs (user_id, started_at, duration_s, distance_m, source, metadata)
  values (('1a000000-0000-0000-0000-0000000000a' || p_user)::uuid, now() - p_ago, p_secs, 5000, p_source, p_meta);
$$;

-- An archive, newest first, each run faster than the one before it.
select pg_temp.add(1, 'strava', n * interval '1 day', 2000 - n * 10, '{"imported_from":"strava"}')
  from generate_series(1, 20) n;
select is((select count(*)::int from personal_record_improvements
            where user_id = '1a000000-0000-0000-0000-0000000000a1' and achieved_at > now() - interval '7 days'), 6,
  'each of last week''s runs was the best so far when it arrived');
select is(pg_temp.told(1), 0, 'and none of them is announced, as a record or as a badge');
select is((select best_time_s from personal_records
            where user_id = '1a000000-0000-0000-0000-0000000000a1' and distance = '5k'), 1800,
  'the best of the whole archive is held');
select ok(exists (select 1 from achievements where user_id = '1a000000-0000-0000-0000-0000000000a1'),
  'and the badges are earned');

select pg_temp.add(1, s, interval '2 hours', 1700 - o::int, '{}')
  from unnest(array['garmin', 'healthkit', 'healthconnect']) with ordinality u(s, o);
select pg_temp.add(1, 'app', interval '3 hours', 1600, '{"imported_from":"csv"}');
select is(pg_temp.told(1), 0, 'nor is a file or a health store''s run from today');

select pg_temp.add(1, 'app', interval '1 hour', 1500);
select is((select count(*)::int from notifications where kind = 'personal_record'
            and user_id = '1a000000-0000-0000-0000-0000000000a1'), 1,
  'a record recorded here straight after is announced');

-- A linked account whose first sync has not finished.
insert into integrations (user_id, provider, external_id)
values ('1a000000-0000-0000-0000-0000000000a2', 'strava', '990002');
select pg_temp.add(2, 'strava', n * interval '1 day', 2000 - n * 10, '{"imported_from":"strava"}')
  from generate_series(0, 9) n;
select is(pg_temp.told(2), 0, 'the first sync of a linked account announces nothing');
update integrations set last_sync_at = now() - interval '12 hours'
 where user_id = '1a000000-0000-0000-0000-0000000000a2';
delete from runs where user_id = '1a000000-0000-0000-0000-0000000000a2' and started_at > now() - interval '12 hours';
delete from notifications;

-- Then a run, as it happens.
select pg_temp.add(2, 'strava', interval '1 hour', 1500, '{"imported_from":"strava"}');
select is((select count(*)::int from notifications where kind = 'personal_record'
            and user_id = '1a000000-0000-0000-0000-0000000000a2'), 1,
  'the record it delivers afterwards is announced once');
select pg_temp.add(2, 'strava', interval '6 hours', 1400, '{"imported_from":"strava"}');
select is((select count(*)::int from notifications where kind = 'personal_record'
            and user_id = '1a000000-0000-0000-0000-0000000000a2'), 1,
  'a faster one from before it, added late, is not');
select is((select best_time_s from personal_records
            where user_id = '1a000000-0000-0000-0000-0000000000a2' and distance = '5k'), 1400,
  'though it is the record');
select pg_temp.add(2, 'strava', interval '30 minutes', 1300, '{"imported_from":"strava","restored_at":"2026-12-23T00:00:00Z"}');
select is((select count(*)::int from notifications where kind = 'personal_record'
            and user_id = '1a000000-0000-0000-0000-0000000000a2'), 1,
  'nor is one brought back from a backup');

-- Linked once, not now.
insert into integrations (user_id, provider, external_id, last_sync_at, disconnected_at)
values ('1a000000-0000-0000-0000-0000000000a3', 'strava', '990003', now() - interval '20 days', now() - interval '2 days');
select pg_temp.add(3, 'strava', interval '1 hour', 1500, '{"imported_from":"strava"}');
select is(pg_temp.told(3), 0, 'an archive added after unlinking announces nothing');

-- Recorded here, for someone with nothing else.
select pg_temp.add(4, 'watch', interval '1 hour', 1500);
select cmp_ok(pg_temp.told(4), '>=', 2, 'a first run recorded here announces its record and its badges');

-- Strava's own notice of the activity, whatever the sync is doing.
create function pg_temp.deliver(p_user int, p_activity text, p_ago interval, p_secs int, p_event text default 'create')
returns void language sql as $$
  insert into public.webhook_events (provider, event_id)
  values ('strava', '99000' || p_user || ':' || p_activity || ':' || p_event || ':1790000000');
  insert into public.runs (user_id, started_at, duration_s, distance_m, source, metadata, external_id)
  values (('1a000000-0000-0000-0000-0000000000a' || p_user)::uuid, now() - p_ago, p_secs, 5000, 'strava',
          '{"imported_from":"strava"}', 'strava:' || p_activity);
$$;
insert into integrations (user_id, provider, external_id, last_sync_at) values
  ('1a000000-0000-0000-0000-0000000000a5', 'strava', '990005', now() - interval '30 minutes'),
  ('1a000000-0000-0000-0000-0000000000a6', 'strava', '990006', null),
  ('1a000000-0000-0000-0000-0000000000a7', 'strava', '990007', now() - interval '400 days');
select pg_temp.add(u, 'strava', interval '20 days', 1800, '{"imported_from":"strava"}') from unnest(array[5, 6]) u;
delete from notifications;
select pg_temp.deliver(5, '501', interval '1 hour', 1500);
select is((select count(*)::int from notifications where kind = 'personal_record'
            and user_id = '1a000000-0000-0000-0000-0000000000a5'), 1,
  'a record Strava delivers is announced though a sync ended after the run began');
select pg_temp.deliver(6, '601', interval '2 hours', 1500);
select is((select count(*)::int from notifications where kind = 'personal_record'
            and user_id = '1a000000-0000-0000-0000-0000000000a6'), 1,
  'and though the first sync never ended');
select pg_temp.deliver(6, '6011', interval '90 minutes', 1400, 'update');
select pg_temp.add(6, 'strava', interval '80 minutes', 1300, '{"imported_from":"strava"}');
select is((select count(*)::int from notifications where kind = 'personal_record'
            and user_id = '1a000000-0000-0000-0000-0000000000a6'), 1,
  'an edit''s notice, or none, is no delivery');
select pg_temp.add(7, 'strava', n * interval '1 day', 1500 + n, '{"imported_from":"strava"}')
  from generate_series(30, 1, -1) n;
select is(pg_temp.told(7), 0, 'the history of an account linked again after a year announces nothing');
select is(private.run_is_news('1a000000-0000-0000-0000-0000000000a6', 'strava', '{}', now(), 'strava:60'), false,
  'another activity whose number begins the same is not this one');
update integrations set disconnected_at = now() where user_id = '1a000000-0000-0000-0000-0000000000a5';
select is(private.run_is_news('1a000000-0000-0000-0000-0000000000a5', 'strava', '{}', now(), 'strava:501'), false,
  'nor does a link that has ended deliver');

set local role authenticated;
select throws_ok(
  $$ select private.run_is_news('1a000000-0000-0000-0000-0000000000a1', 'app', '{}', now(), null) $$,
  '42501', null, 'no client can ask it');
reset role;
select is(private.run_is_news('1a000000-0000-0000-0000-0000000000a1', 'app', null, now(), null), true,
  'a run with no details is one recorded here');

select * from finish();
rollback;
