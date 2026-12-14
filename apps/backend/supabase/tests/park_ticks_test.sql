-- park_ticks(): the parks a runner has done, independent of collections
-- (migration 20280214110000, issue #1629, decisions § 2986).
--
-- Fixture region US-ZT is fictional and no collection names it, so every
-- park here is in no collection.
--
--   park  courses (status)
--   T1    c1 open, c2 open      A: c2 then c1, a day apart
--   T2    c3 open               A: a DNF only
--   T3    c4 open               A: an excluded effort, one under review
--   T4    c5 open               A: a run flagged by its import
--   T5    c6 closed             A: a counted effort
--   T6    c7 open               B only

begin;

select plan(7);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values
  ('00000000-0000-0000-0000-0000000c7a01', 'authenticated', 'authenticated', 'a@ptick.local', '', now(), now()),
  ('00000000-0000-0000-0000-0000000c7a02', 'authenticated', 'authenticated', 'b@ptick.local', '', now(), now());

select tests.confirm_consent();

insert into global_segments (id, name, waypoints, distance_m, is_active)
select ('7a1c0000-0000-0000-0000-0000000000d' || n)::uuid, 'Tick Course ' || n,
       '[{"lat":36.0,"lng":-78.0},{"lat":36.004,"lng":-78.0}]', 5000, true
from generate_series(1, 7) n;

insert into parks (id, slug, name, agency, kind, region_code, country_code, timezone)
select ('7a1c0000-0000-0000-0000-0000000000a' || n)::uuid, 'ptick-' || n, 'Tick Park ' || n, 'state',
       case when n = 1 then 'trail' else 'park' end, 'US-ZT', 'US', 'America/New_York'
from generate_series(1, 6) n;

insert into park_courses (id, park_id, global_segment_id, slug, course_shape, status, geometry_source)
values
  ('7a1c0000-0000-0000-0000-0000000000c1', '7a1c0000-0000-0000-0000-0000000000a1', '7a1c0000-0000-0000-0000-0000000000d1', 'one', 'loop', 'open', 'osm'),
  ('7a1c0000-0000-0000-0000-0000000000c2', '7a1c0000-0000-0000-0000-0000000000a1', '7a1c0000-0000-0000-0000-0000000000d2', 'two', 'loop', 'open', 'osm'),
  ('7a1c0000-0000-0000-0000-0000000000c3', '7a1c0000-0000-0000-0000-0000000000a2', '7a1c0000-0000-0000-0000-0000000000d3', 'three', 'loop', 'open', 'osm'),
  ('7a1c0000-0000-0000-0000-0000000000c4', '7a1c0000-0000-0000-0000-0000000000a3', '7a1c0000-0000-0000-0000-0000000000d4', 'four', 'loop', 'open', 'osm'),
  ('7a1c0000-0000-0000-0000-0000000000c5', '7a1c0000-0000-0000-0000-0000000000a4', '7a1c0000-0000-0000-0000-0000000000d5', 'five', 'loop', 'open', 'osm'),
  ('7a1c0000-0000-0000-0000-0000000000c6', '7a1c0000-0000-0000-0000-0000000000a5', '7a1c0000-0000-0000-0000-0000000000d6', 'six', 'loop', 'closed', 'osm'),
  ('7a1c0000-0000-0000-0000-0000000000c7', '7a1c0000-0000-0000-0000-0000000000a6', '7a1c0000-0000-0000-0000-0000000000d7', 'seven', 'loop', 'open', 'osm');

create temp table ptick_efforts (
  n int, user_id uuid, run_id uuid, segment_id uuid, at timestamptz, dnf boolean, state text, provenance text
);
insert into ptick_efforts values
  (1, '00000000-0000-0000-0000-0000000c7a01', '7a1c0000-0000-0000-0000-0000000001a1', '7a1c0000-0000-0000-0000-0000000000d2', '2027-04-01T12:00:00Z', false, 'ok', null),
  (2, '00000000-0000-0000-0000-0000000c7a01', '7a1c0000-0000-0000-0000-0000000001a2', '7a1c0000-0000-0000-0000-0000000000d1', '2027-04-02T12:00:00Z', false, 'ok', null),
  (3, '00000000-0000-0000-0000-0000000c7a01', '7a1c0000-0000-0000-0000-0000000001a3', '7a1c0000-0000-0000-0000-0000000000d3', '2027-04-03T12:00:00Z', true, 'ok', null),
  (4, '00000000-0000-0000-0000-0000000c7a01', '7a1c0000-0000-0000-0000-0000000001a4', '7a1c0000-0000-0000-0000-0000000000d4', '2027-04-04T12:00:00Z', false, 'excluded', null),
  (5, '00000000-0000-0000-0000-0000000c7a01', '7a1c0000-0000-0000-0000-0000000001a5', '7a1c0000-0000-0000-0000-0000000000d4', '2027-04-05T12:00:00Z', false, 'under_review', null),
  (6, '00000000-0000-0000-0000-0000000c7a01', '7a1c0000-0000-0000-0000-0000000001a6', '7a1c0000-0000-0000-0000-0000000000d5', '2027-04-06T12:00:00Z', false, 'ok', 'flagged'),
  (7, '00000000-0000-0000-0000-0000000c7a01', '7a1c0000-0000-0000-0000-0000000001a7', '7a1c0000-0000-0000-0000-0000000000d6', '2027-04-07T12:00:00Z', false, 'ok', null),
  (8, '00000000-0000-0000-0000-0000000c7a02', '7a1c0000-0000-0000-0000-0000000001b1', '7a1c0000-0000-0000-0000-0000000000d7', '2027-04-08T12:00:00Z', false, 'ok', null);

insert into runs (id, user_id, started_at, distance_m, duration_s, source, activity_type, metadata, is_public, is_dnf)
select e.run_id, e.user_id, e.at, 5000, 1500, 'app', 'run',
       jsonb_strip_nulls(jsonb_build_object('activity_type', 'run', 'import_provenance', e.provenance)), true, e.dnf
  from ptick_efforts e;

-- A closed course takes no new effort, so c6's is written while it is open.
update park_courses set status = 'open' where id = '7a1c0000-0000-0000-0000-0000000000c6';
insert into global_segment_efforts (global_segment_id, run_id, user_id, time_seconds, started_at, state, state_reason)
select e.segment_id, e.run_id, e.user_id, 600 + e.n, e.at, e.state,
       case when e.state <> 'ok' then 'This time is held while someone checks it.' end
  from ptick_efforts e;
update park_courses set status = 'closed' where id = '7a1c0000-0000-0000-0000-0000000000c6';

create function pg_temp.ticks_as(p_user uuid) returns setof text
language plpgsql as $$
begin
  perform set_config('request.jwt.claims', json_build_object('sub', p_user, 'role', 'authenticated')::text, true);
  set local role authenticated;
  return query
    select x.line
      from (select p.slug || ' ' || to_char(t.done_at at time zone 'UTC', 'MM-DD') as line
              from park_ticks() t
              join parks p on p.id = t.park_id
             where p.slug like 'ptick-%') x
     order by x.line collate "C";
  reset role;
  perform set_config('request.jwt.claims', '', true);
end;
$$;

-- A precondition, not a refusal: no collection's rule names US-ZT.
select ok(
  not exists (select 1 from park_collections c join parks p on private.park_in_collection(c, p)
               where p.slug like 'ptick-%'),
  'no fixture park is in a collection');

select results_eq(
  $$ select pg_temp.ticks_as('00000000-0000-0000-0000-0000000c7a01') $$,
  $$ values ('ptick-1 04-01') $$,
  'a park in no collection is done, once, dated by its earliest counted effort; a DNF, an excluded effort, '
  'one under review, a flagged import and a closed course tick nothing');

select results_eq(
  $$ select pg_temp.ticks_as('00000000-0000-0000-0000-0000000c7a02') $$,
  $$ values ('ptick-6 04-08') $$,
  'another runner gets their own ticks and none of the first runner''s');

-- The same parks do tick once the effort counts: they were absent for what
-- the effort was, not for the park.
update global_segment_efforts set state = 'ok', state_reason = null
 where run_id = '7a1c0000-0000-0000-0000-0000000001a5';
update runs set metadata = metadata - 'import_provenance'
 where id = '7a1c0000-0000-0000-0000-0000000001a6';
update park_courses set status = 'open' where id = '7a1c0000-0000-0000-0000-0000000000c6';
select results_eq(
  $$ select pg_temp.ticks_as('00000000-0000-0000-0000-0000000c7a01') $$,
  $$ values ('ptick-1 04-01'), ('ptick-3 04-05'), ('ptick-4 04-06'), ('ptick-5 04-07') $$,
  'an effort put back on the boards, a recorded run and a reopened course tick their parks');

update parks set is_active = false where id = '7a1c0000-0000-0000-0000-0000000000a5';
select results_eq(
  $$ select pg_temp.ticks_as('00000000-0000-0000-0000-0000000c7a01') $$,
  $$ values ('ptick-1 04-01'), ('ptick-3 04-05'), ('ptick-4 04-06') $$,
  'a retired park ticks nothing');

set local role anon;
select throws_ok(
  $$ select * from park_ticks() $$,
  '42501', 'permission denied for function park_ticks',
  'a signed-out caller is refused the ticks');
reset role;

select is(
  (select prosecdef from pg_proc where oid = 'public.park_ticks()'::regprocedure),
  false,
  'park_ticks runs as the caller, so row-level security on runs and efforts applies');

select * from finish();
rollback;
