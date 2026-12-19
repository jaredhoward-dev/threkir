-- private.battery_drain_summary (issue #1446, decisions § 3030, migration
-- 20280217113100): battery drain per hour from `runs.metadata.battery`,
-- grouped by how the satellite receiver was run and by the run's
-- `location_provider`.
--
-- One runner, recordings in 2031 so nothing seeded can land in the window:
--   a1-a3  full rate, gps, 1 h each, 10 / 12 / 20 % an hour
--   b      sparse for exactly half of 2 h (the boundary counts as sparse)
--   c      sparse for 10 min of 1 h -> mixed
--   d      full rate, no location_provider (an iPhone), exactly 30 min
-- and seven that must not count: charged, a 1799 s span, started before the
-- window, a battery value that is not an object, a span that is a string,
-- no `charged` field, no battery key.

begin;

select plan(7);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values ('00000000-0000-0000-0000-0000000bd001', 'authenticated', 'authenticated',
        'drain@battery.local', '', now(), now());

insert into runs (id, user_id, started_at, distance_m, duration_s, source, metadata)
select ('bdbdbdbd-0000-0000-0000-0000000000' || k)::uuid,
       '00000000-0000-0000-0000-0000000bd001',
       s::timestamptz, 10000, 3600, 'app', m::jsonb
  from (values
    ('a1', '2031-03-01T08:00:00Z', '{"location_provider":"gps","battery":{"start_pct":90,"end_pct":80,"wall_s":3600,"sparse_s":0,"foreground_s":3600,"charged":false,"power_save":false}}'),
    ('a2', '2031-03-02T08:00:00Z', '{"location_provider":"gps","battery":{"start_pct":90,"end_pct":78,"wall_s":3600,"sparse_s":0,"foreground_s":1800,"charged":false}}'),
    ('a3', '2031-03-03T08:00:00Z', '{"location_provider":"gps","battery":{"start_pct":90,"end_pct":70,"wall_s":3600,"sparse_s":0,"foreground_s":0,"charged":false}}'),
    ('b1', '2031-03-04T08:00:00Z', '{"location_provider":"gps","battery":{"start_pct":100,"end_pct":88,"wall_s":7200,"sparse_s":3600,"foreground_s":7200,"charged":false}}'),
    ('c1', '2031-03-05T08:00:00Z', '{"location_provider":"gps","battery":{"start_pct":50,"end_pct":45,"wall_s":3600,"sparse_s":600,"foreground_s":900,"charged":false}}'),
    ('d1', '2031-03-06T08:00:00Z', '{"battery":{"start_pct":60,"end_pct":57,"wall_s":1800,"sparse_s":0,"foreground_s":900,"charged":false}}'),
    ('e1', '2031-03-07T08:00:00Z', '{"location_provider":"gps","battery":{"start_pct":60,"end_pct":20,"wall_s":3600,"sparse_s":0,"foreground_s":3600,"charged":true}}'),
    ('e2', '2031-03-08T08:00:00Z', '{"location_provider":"gps","battery":{"start_pct":60,"end_pct":20,"wall_s":1799,"sparse_s":0,"foreground_s":1799,"charged":false}}'),
    ('e3', '2030-12-31T23:59:59Z', '{"location_provider":"gps","battery":{"start_pct":60,"end_pct":20,"wall_s":3600,"sparse_s":0,"foreground_s":3600,"charged":false}}'),
    ('e4', '2031-03-09T08:00:00Z', '{"location_provider":"gps","battery":"n/a"}'),
    ('e5', '2031-03-10T08:00:00Z', '{"location_provider":"gps","battery":{"start_pct":60,"end_pct":20,"wall_s":"3600","sparse_s":0,"foreground_s":3600,"charged":false}}'),
    ('e6', '2031-03-11T08:00:00Z', '{"location_provider":"gps","battery":{"start_pct":60,"end_pct":20,"wall_s":3600,"sparse_s":0,"foreground_s":3600}}'),
    ('e7', '2031-03-12T08:00:00Z', '{"location_provider":"gps"}')
  ) v(k, s, m);

-- ── Privileges ──
select ok(not has_function_privilege('anon', 'private.battery_drain_summary(timestamptz)', 'EXECUTE'),
  'anon may not execute battery_drain_summary');
select ok(not has_function_privilege('authenticated', 'private.battery_drain_summary(timestamptz)', 'EXECUTE'),
  'authenticated may not execute battery_drain_summary');
select ok(has_function_privilege('service_role', 'private.battery_drain_summary(timestamptz)', 'EXECUTE'),
  'service_role may execute battery_drain_summary');

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"00000000-0000-0000-0000-0000000bd001","role":"authenticated"}';
select throws_ok(
  $$ select * from private.battery_drain_summary('2031-01-01T00:00:00Z') $$,
  '42501', null,
  'a signed-in runner is refused, their own recordings included'
);
reset role;

-- ── Grouping and exclusions ──
set local role service_role;

select results_eq(
  $$ select * from private.battery_drain_summary('2031-01-01T00:00:00Z') $$,
  $$ values
       ('full'::text,   'gps'::text,  3::bigint, 11.00::numeric, 12.00::numeric, 16.00::numeric, 0.500::numeric),
       ('full'::text,   'none'::text, 1::bigint,  6.00::numeric,  6.00::numeric,  6.00::numeric, 0.500::numeric),
       ('mixed'::text,  'gps'::text,  1::bigint,  5.00::numeric,  5.00::numeric,  5.00::numeric, 0.250::numeric),
       ('sparse'::text, 'gps'::text,  1::bigint,  6.00::numeric,  6.00::numeric,  6.00::numeric, 1.000::numeric) $$,
  'drain per hour by fix mode and location provider, over the recordings that count'
);

select is(
  (select sum(runs)::int from private.battery_drain_summary('2031-01-01T00:00:00Z')),
  6,
  'charged, short, mistyped and battery-less recordings are left out'
);

select is_empty(
  $$ select * from private.battery_drain_summary('2031-03-06T08:00:01Z') $$,
  'nothing started at or after the given date, nothing returned'
);

reset role;

select * from finish();

rollback;
