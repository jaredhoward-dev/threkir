-- Pins migrations 20280726700000 to 20280726700200 (decisions § 3544): a race
-- ping carries the time the server took it, and race_board_changes answers with
-- the runners who have one since the reader last asked.
--
--   1.    The index a read of changes walks.
--   2-3.  The server's time replaces whatever the client sent, and a client that
--         sends none gets it too.
--   4-5.  No time to go on from, or one over two minutes old: pings is null, not
--         empty, and as_of is there to go on from.
--   6.    Only the runners with a ping since then.
--   7.    One row per runner, the newest by the runner's clock, whichever came last.
--   8.    A late ping on its own comes with its own old time.
--   9.    A ping from before the column is never new.
--   10.   Nothing new is an empty list.
--   11.   No other date's pings.
--   12.   The columns the board draws, and no heart rate.
--   13.   A runner stopped in their privacy zone comes at the coarse position.
--   14-17. The row policy: signed out, a public club's race and not a private
--          club's; a member of the private club; a signed-in stranger.

begin;
select plan(17);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
select ('e3544000-0000-0000-0000-00000000000' || n)::uuid, 'authenticated', 'authenticated',
       'board-changes-' || n || '@evt.local', '', now(), now()
  from generate_series(1, 5) n;

-- c1 public, c2 private; user 1 owns both and user 2 belongs to the private one.
insert into clubs (id, owner_id, name, slug, is_public)
values ('e3544000-0000-0000-0000-0000000000c1', 'e3544000-0000-0000-0000-000000000001',
        'Board Changes Public', 'board-changes-public', true),
       ('e3544000-0000-0000-0000-0000000000c2', 'e3544000-0000-0000-0000-000000000001',
        'Board Changes Private', 'board-changes-private', false);

insert into club_members (club_id, user_id, role, status)
values ('e3544000-0000-0000-0000-0000000000c2',
        'e3544000-0000-0000-0000-000000000002', 'member', 'active')
on conflict do nothing;

insert into events (id, club_id, title, starts_at, author_id, is_public)
values ('e3544000-0000-0000-0000-0000000000e1', 'e3544000-0000-0000-0000-0000000000c1',
        'Board Changes Race', '2026-07-04 10:00:00+00', 'e3544000-0000-0000-0000-000000000001', true),
       ('e3544000-0000-0000-0000-0000000000e2', 'e3544000-0000-0000-0000-0000000000c2',
        'Board Changes Private Race', '2026-07-04 10:00:00+00', 'e3544000-0000-0000-0000-000000000001', true);

insert into race_sessions (event_id, instance_start, status, started_at)
values ('e3544000-0000-0000-0000-0000000000e1', '2026-07-04 10:00:00+00', 'running', now() - interval '1 hour'),
       ('e3544000-0000-0000-0000-0000000000e1', '2026-07-11 10:00:00+00', 'running', now() - interval '1 hour'),
       ('e3544000-0000-0000-0000-0000000000e2', '2026-07-04 10:00:00+00', 'running', now() - interval '1 hour');

select is(
  (select indexdef from pg_indexes
    where schemaname = 'public' and indexname = 'race_pings_by_race_received'),
  'CREATE INDEX race_pings_by_race_received ON public.race_pings USING btree (event_id, instance_start, received_at)',
  'pings can be found by when they were received'
);

-- ── The stamp ──
set local role authenticated;
set local "request.jwt.claims" = '{"sub":"e3544000-0000-0000-0000-000000000001","role":"authenticated"}';
insert into race_pings (event_id, instance_start, user_id, at, lat, lng, distance_m, received_at)
values ('e3544000-0000-0000-0000-0000000000e1', '2026-07-04 10:00:00+00',
        'e3544000-0000-0000-0000-000000000001', now() - interval '1 minute', 51.5, -0.1, 1000,
        '2099-01-01 00:00:00+00');
insert into race_pings (event_id, instance_start, user_id, at, lat, lng, distance_m)
values ('e3544000-0000-0000-0000-0000000000e1', '2026-07-04 10:00:00+00',
        'e3544000-0000-0000-0000-000000000001', now() - interval '50 seconds', 51.5, -0.1, 1010);
reset role;

select ok(
  (select received_at between now() and clock_timestamp() from race_pings
    where user_id = 'e3544000-0000-0000-0000-000000000001' and distance_m = 1000),
  'a client cannot say when its ping was received'
);
select ok(
  (select received_at between now() and clock_timestamp() from race_pings
    where user_id = 'e3544000-0000-0000-0000-000000000001' and distance_m = 1010),
  'a client that sends no time gets the server''s'
);

-- ── What is new ──
-- Runners 2 and 3 were last heard a minute ago, runner 4 before the column.
insert into race_pings (event_id, instance_start, user_id, at, lat, lng, distance_m, bpm)
select 'e3544000-0000-0000-0000-0000000000e1', '2026-07-04 10:00:00+00',
       ('e3544000-0000-0000-0000-00000000000' || u)::uuid,
       now() - interval '1 minute', 51.5, -0.1, 1000 * u, 150
  from generate_series(2, 4) u;
insert into race_pings (event_id, instance_start, user_id, at, lat, lng, distance_m)
values ('e3544000-0000-0000-0000-0000000000e1', '2026-07-11 10:00:00+00',
        'e3544000-0000-0000-0000-000000000005', now(), 51.5, -0.1, 77);
update race_pings
   set received_at = case when user_id = 'e3544000-0000-0000-0000-000000000004' then null
                          else now() - interval '1 minute' end
 where event_id = 'e3544000-0000-0000-0000-0000000000e1'
   and instance_start = '2026-07-04 10:00:00+00';

create function pg_temp.changes(p_since timestamptz, p_event text default 'e1')
returns table(who text, distance_m float8, at timestamptz, lat float8, coarse boolean)
language sql as $$
  select right(r->>'user_id', 1), (r->>'distance_m')::float8, (r->>'at')::timestamptz,
         (r->>'lat')::float8, (r->>'coarse')::boolean
    from json_array_elements(race_board_changes(
           ('e3544000-0000-0000-0000-0000000000' || p_event)::uuid,
           '2026-07-04 10:00:00+00', p_since)->'pings') r
$$;

select results_eq(
  $$select a->>'pings', (a->>'as_of')::timestamptz
      from race_board_changes('e3544000-0000-0000-0000-0000000000e1', '2026-07-04 10:00:00+00') a$$,
  $$values (null::text, now())$$,
  'with no time to go on from there is only the time to start from'
);
select results_eq(
  $$select a->>'pings', (a->>'as_of')::timestamptz
      from race_board_changes('e3544000-0000-0000-0000-0000000000e1', '2026-07-04 10:00:00+00',
             now() - interval '121 seconds') a$$,
  $$values (null::text, now())$$,
  'a time over two minutes old is not gone on from, and does not look like no news'
);

-- Runner 2's newer ping arrives first and a late one after it; runner 3 has
-- only a late one.
insert into race_pings (event_id, instance_start, user_id, at, lat, lng, distance_m)
values ('e3544000-0000-0000-0000-0000000000e1', '2026-07-04 10:00:00+00',
        'e3544000-0000-0000-0000-000000000002', now(), 51.5, -0.1, 2100);
insert into race_pings (event_id, instance_start, user_id, at, lat, lng, distance_m)
values ('e3544000-0000-0000-0000-0000000000e1', '2026-07-04 10:00:00+00',
        'e3544000-0000-0000-0000-000000000002', now() - interval '5 minutes', 51.5, -0.1, 1900),
       ('e3544000-0000-0000-0000-0000000000e1', '2026-07-04 10:00:00+00',
        'e3544000-0000-0000-0000-000000000003', now() - interval '5 minutes', 51.5, -0.1, 2900);

select results_eq(
  $$select who from pg_temp.changes(now() - interval '10 seconds') order by who$$,
  $$values ('2'), ('3')$$,
  'only the runners with a ping received since then'
);
select results_eq(
  $$select distance_m from pg_temp.changes(now() - interval '10 seconds') where who = '2'$$,
  $$values (2100::float8)$$,
  'a late ping does not stand in for the newer one'
);
select results_eq(
  $$select distance_m, at from pg_temp.changes(now() - interval '10 seconds') where who = '3'$$,
  $$values (2900::float8, now() - interval '5 minutes')$$,
  'a late ping on its own keeps the time it was made'
);
select results_eq(
  $$select who from pg_temp.changes(now() - interval '110 seconds') order by who$$,
  $$values ('1'), ('2'), ('3')$$,
  'a ping from before the column is never new'
);
select is(
  race_board_changes('e3544000-0000-0000-0000-0000000000e1', '2026-07-04 10:00:00+00',
    clock_timestamp() + interval '1 minute')->>'pings',
  '[]', 'nothing new is an empty list'
);
select is(
  json_array_length(race_board_changes('e3544000-0000-0000-0000-0000000000e1',
    '2026-07-11 10:00:00+00', now() - interval '10 seconds')->'pings'),
  1, 'another date has its own changes'
);
select set_eq(
  $$select json_object_keys(race_board_changes('e3544000-0000-0000-0000-0000000000e1',
      '2026-07-04 10:00:00+00', now() - interval '10 seconds')->'pings'->0)$$,
  array['user_id', 'at', 'lat', 'lng', 'distance_m', 'elapsed_s', 'coarse', 'since_start_line_s'],
  'the columns the board draws, and no heart rate'
);

insert into user_settings (user_id, prefs)
values ('e3544000-0000-0000-0000-000000000004',
        '{"privacy_zones":[{"lat":47.37,"lng":8.54,"radius_m":150}]}')
on conflict (user_id) do update set prefs = excluded.prefs;
insert into race_pings (event_id, instance_start, user_id, at, lat, lng, distance_m)
values ('e3544000-0000-0000-0000-0000000000e1', '2026-07-04 10:00:00+00',
        'e3544000-0000-0000-0000-000000000004', now(), 47.370001, 8.540001, 4100);
select results_eq(
  $$select lat, coarse from pg_temp.changes(now() - interval '10 seconds') where who = '4'$$,
  $$values (47.37::float8, true)$$,
  'a runner stopped in their privacy zone comes at the coarse position'
);

-- ── The row policy ──
insert into race_pings (event_id, instance_start, user_id, at, lat, lng, distance_m)
values ('e3544000-0000-0000-0000-0000000000e2', '2026-07-04 10:00:00+00',
        'e3544000-0000-0000-0000-000000000002', now(), 51.5, -0.1, 88);

set local role anon;
set local "request.jwt.claims" = '{"role":"anon"}';
select is(
  json_array_length(race_board_changes('e3544000-0000-0000-0000-0000000000e1',
    '2026-07-04 10:00:00+00', now() - interval '10 seconds')->'pings'),
  3, 'a signed-out reader sees a public club''s race'
);
select is(
  json_array_length(race_board_changes('e3544000-0000-0000-0000-0000000000e2',
    '2026-07-04 10:00:00+00', now() - interval '10 seconds')->'pings'),
  0, 'and nothing of a private club''s'
);

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"e3544000-0000-0000-0000-000000000002","role":"authenticated"}';
select is(
  json_array_length(race_board_changes('e3544000-0000-0000-0000-0000000000e2',
    '2026-07-04 10:00:00+00', now() - interval '10 seconds')->'pings'),
  1, 'a member of the private club sees its race'
);

set local "request.jwt.claims" = '{"sub":"e3544000-0000-0000-0000-000000000005","role":"authenticated"}';
select is(
  json_array_length(race_board_changes('e3544000-0000-0000-0000-0000000000e2',
    '2026-07-04 10:00:00+00', now() - interval '10 seconds')->'pings'),
  0, 'a signed-in stranger does not'
);

reset role;
select * from finish();
rollback;
