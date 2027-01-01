-- Pins migration 20280718100000 (decisions § 3489): latest_race_pings answers
-- what `distinct on (user_id) ... order by user_id, at desc` answers, reading
-- one ping per runner, a page at a time, under the caller's own row policy.
--
--   1.    The same rows as the DISTINCT ON it replaces, every column.
--   2.    No other date's pings and no other race's.
--   3.    By user id, so a page ends on the runner the next one starts after.
--   4-6.  Two pages of two and one make the whole field, then nothing.
--   7-8.  The two-argument call an older page makes, and a null limit.
--   9.    A limit past the server's row cap still answers.
--   10.   One ping read per runner, not one per ping of the race.
--   11.   A race nobody has pinged is empty.
--   12.   A coarse last-seen position is the runner's newest, still flagged.
--   13-16. The row policy: a signed-out reader sees a public club's race and
--          not a private club's; a member of the private club sees it; a
--          signed-in stranger does not.
--   17.   A later page checks the row policy on its own runners, not on every
--         ping of the runners before it (migration 20280821100100).

begin;
select plan(17);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
select ('e3489000-0000-0000-0000-00000000000' || n)::uuid, 'authenticated', 'authenticated',
       'latest-pings-' || n || '@evt.local', '', now(), now()
  from generate_series(1, 5) n;

-- c1 public, c2 private; user 1 owns both and user 2 belongs to the private one.
insert into clubs (id, owner_id, name, slug, is_public)
values ('e3489000-0000-0000-0000-0000000000c1', 'e3489000-0000-0000-0000-000000000001',
        'Latest Pings Public', 'latest-pings-public', true),
       ('e3489000-0000-0000-0000-0000000000c2', 'e3489000-0000-0000-0000-000000000001',
        'Latest Pings Private', 'latest-pings-private', false);

insert into club_members (club_id, user_id, role, status)
values ('e3489000-0000-0000-0000-0000000000c2',
        'e3489000-0000-0000-0000-000000000002', 'member', 'active')
on conflict do nothing;

insert into events (id, club_id, title, starts_at, author_id, is_public)
values ('e3489000-0000-0000-0000-0000000000e1', 'e3489000-0000-0000-0000-0000000000c1',
        'Latest Pings Race', '2026-07-04 10:00:00+00', 'e3489000-0000-0000-0000-000000000001', true),
       ('e3489000-0000-0000-0000-0000000000e2', 'e3489000-0000-0000-0000-0000000000c2',
        'Latest Pings Private Race', '2026-07-04 10:00:00+00', 'e3489000-0000-0000-0000-000000000001', true);

insert into race_sessions (event_id, instance_start, status, started_at)
values ('e3489000-0000-0000-0000-0000000000e1', '2026-07-04 10:00:00+00', 'running', now() - interval '1 hour'),
       ('e3489000-0000-0000-0000-0000000000e1', '2026-07-11 10:00:00+00', 'running', now() - interval '1 hour'),
       ('e3489000-0000-0000-0000-0000000000e2', '2026-07-04 10:00:00+00', 'running', now() - interval '1 hour');

-- Runners 1-3 with 200 pings each, written newest first so that neither the
-- insert order nor the id says which is newest.
insert into race_pings (event_id, instance_start, user_id, at, lat, lng, distance_m, elapsed_s)
select 'e3489000-0000-0000-0000-0000000000e1', '2026-07-04 10:00:00+00',
       ('e3489000-0000-0000-0000-00000000000' || u)::uuid,
       now() - make_interval(secs => 10 * k), 51.5 + k * 0.0001, -0.1, 10000 * u - k, 3600 - 10 * k
  from generate_series(1, 200) k, generate_series(1, 3) u
 order by k, u;

insert into race_pings (event_id, instance_start, user_id, at, lat, lng, distance_m, elapsed_s)
values
  ('e3489000-0000-0000-0000-0000000000e1', '2026-07-11 10:00:00+00',
   'e3489000-0000-0000-0000-000000000004', now(), 51.5, -0.1, 77, 60),
  ('e3489000-0000-0000-0000-0000000000e2', '2026-07-04 10:00:00+00',
   'e3489000-0000-0000-0000-000000000002', now(), 51.5, -0.1, 88, 60);

create temp table reads (what text primary key, n bigint);
grant all on reads to anon, authenticated;

-- The walk's plan on a table this small is otherwise the planner's choice; the
-- count is about how many pings the walk needs, so it is held to the index.
set local enable_seqscan = off;
set local enable_bitmapscan = off;
set local enable_sort = off;

create function pg_temp.pings_read() returns bigint language sql volatile as $$
  select seq_tup_read + coalesce(idx_tup_fetch, 0)
    from pg_stat_xact_all_tables
   where schemaname = 'public' and relname = 'race_pings'
$$;

insert into reads select 'before', pg_temp.pings_read();
create temp table board as
  select * from latest_race_pings('e3489000-0000-0000-0000-0000000000e1', '2026-07-04 10:00:00+00');
insert into reads select 'after', pg_temp.pings_read();

reset enable_seqscan;
reset enable_bitmapscan;
reset enable_sort;

select set_eq(
  $$select * from board$$,
  $$select distinct on (user_id) * from race_pings
     where event_id = 'e3489000-0000-0000-0000-0000000000e1'
       and instance_start = '2026-07-04 10:00:00+00'
     order by user_id, at desc$$,
  'the walk answers what the DISTINCT ON answered, every column'
);

select results_eq(
  $$select distance_m from board order by distance_m$$,
  $$values (9999::double precision), (19999), (29999)$$,
  'each runner''s newest ping, and nothing from another date'
);

select results_eq(
  $$select user_id from latest_race_pings('e3489000-0000-0000-0000-0000000000e1', '2026-07-04 10:00:00+00')$$,
  $$values ('e3489000-0000-0000-0000-000000000001'::uuid),
           ('e3489000-0000-0000-0000-000000000002'),
           ('e3489000-0000-0000-0000-000000000003')$$,
  'runners come by user id'
);

select results_eq(
  $$select user_id from latest_race_pings('e3489000-0000-0000-0000-0000000000e1', '2026-07-04 10:00:00+00',
      p_limit => 2)$$,
  $$values ('e3489000-0000-0000-0000-000000000001'::uuid),
           ('e3489000-0000-0000-0000-000000000002')$$,
  'the first page stops at its limit'
);

select results_eq(
  $$select user_id, distance_m from latest_race_pings('e3489000-0000-0000-0000-0000000000e1',
      '2026-07-04 10:00:00+00', 'e3489000-0000-0000-0000-000000000002', 2)$$,
  $$values ('e3489000-0000-0000-0000-000000000003'::uuid, 29999::double precision)$$,
  'the next page starts after the last runner of the one before'
);

select is_empty(
  $$select 1 from latest_race_pings('e3489000-0000-0000-0000-0000000000e1', '2026-07-04 10:00:00+00',
      'e3489000-0000-0000-0000-000000000003')$$,
  'nothing follows the last runner'
);

select is(
  (select count(*)::int from latest_race_pings(
     p_event_id => 'e3489000-0000-0000-0000-0000000000e1',
     p_instance_start => '2026-07-04 10:00:00+00')),
  3, 'a page from before this release names two arguments and is answered'
);

select is(
  (select count(*)::int from latest_race_pings(
     'e3489000-0000-0000-0000-0000000000e1', '2026-07-04 10:00:00+00', null, null)),
  3, 'a null limit is the default one'
);

select is(
  (select count(*)::int from latest_race_pings(
     'e3489000-0000-0000-0000-0000000000e1', '2026-07-04 10:00:00+00', null, 100000)),
  3, 'a limit past the row cap still answers'
);

select cmp_ok(
  (select a.n - b.n from reads a, reads b where a.what = 'after' and b.what = 'before'),
  '<=', 12::bigint,
  'three runners with 200 pings each cost a few reads, not 600'
);

select is_empty(
  $$select 1 from latest_race_pings('e3489000-0000-0000-0000-0000000000e1', '2026-07-18 10:00:00+00')$$,
  'a race nobody has pinged is empty'
);

insert into user_settings (user_id, prefs)
values ('e3489000-0000-0000-0000-000000000003',
        '{"privacy_zones":[{"lat":47.37,"lng":8.54,"radius_m":150}]}')
on conflict (user_id) do update set prefs = excluded.prefs;
insert into race_pings (event_id, instance_start, user_id, at, lat, lng, distance_m)
values ('e3489000-0000-0000-0000-0000000000e1', '2026-07-04 10:00:00+00',
        'e3489000-0000-0000-0000-000000000003', now() + interval '1 second',
        47.370001, 8.540001, 30000);

select results_eq(
  $$select lat, lng, coarse from latest_race_pings('e3489000-0000-0000-0000-0000000000e1',
      '2026-07-04 10:00:00+00', 'e3489000-0000-0000-0000-000000000002')$$,
  $$values (47.37::double precision, 8.54::double precision, true)$$,
  'a runner stopped in their privacy zone is shown at the coarse position'
);

set local role anon;
set local "request.jwt.claims" = '{"role":"anon"}';
select is(
  (select count(*)::int from latest_race_pings(
     'e3489000-0000-0000-0000-0000000000e1', '2026-07-04 10:00:00+00')),
  3, 'a signed-out reader sees a public club''s race'
);
select is(
  (select count(*)::int from latest_race_pings(
     'e3489000-0000-0000-0000-0000000000e2', '2026-07-04 10:00:00+00')),
  0, 'and nothing of a private club''s'
);

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"e3489000-0000-0000-0000-000000000002","role":"authenticated"}';
select is(
  (select count(*)::int from latest_race_pings(
     'e3489000-0000-0000-0000-0000000000e2', '2026-07-04 10:00:00+00')),
  1, 'a member of the private club sees its race'
);

set local "request.jwt.claims" = '{"sub":"e3489000-0000-0000-0000-000000000005","role":"authenticated"}';
select is(
  (select count(*)::int from latest_race_pings(
     'e3489000-0000-0000-0000-0000000000e2', '2026-07-04 10:00:00+00')),
  0, 'a signed-in stranger does not'
);

set local role anon;
set local "request.jwt.claims" = '{"role":"anon"}';
set local enable_seqscan = off;
set local enable_bitmapscan = off;
create function pg_temp.policy_checks() returns bigint language sql volatile as
  $$select coalesce(idx_scan, 0) from pg_stat_xact_all_tables where relid = 'public.race_sessions'::regclass$$;
select set_config('test.before', pg_temp.policy_checks()::text, true);
select count(*) from latest_race_pings('e3489000-0000-0000-0000-0000000000e1',
  '2026-07-04 10:00:00+00', 'e3489000-0000-0000-0000-000000000002');
select cmp_ok(
  pg_temp.policy_checks() - current_setting('test.before')::bigint, '<=', 12::bigint,
  'the page after the second runner does not check the 400 pings before it'
);

reset role;
select * from finish();
rollback;
