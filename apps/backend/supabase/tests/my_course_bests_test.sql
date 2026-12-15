-- my_course_bests(): the runner's own best counted time per park course
-- segment, for the Look around map's "Your best" (migration 20280214140000,
-- issue #1630, decisions § 2992).
--
--   segment  runner A's efforts (time)
--   d1       counted run 700, ride 500, DNF 400, import 300, excluded 200
--   d2       ride 450 only
--   d3       counted run 650; runner B counted 100

begin;

select plan(5);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values
  ('00000000-0000-0000-0000-0000000cb501', 'authenticated', 'authenticated', 'a@cbest.local', '', now(), now()),
  ('00000000-0000-0000-0000-0000000cb502', 'authenticated', 'authenticated', 'b@cbest.local', '', now(), now());

select tests.confirm_consent();

insert into global_segments (id, name, waypoints, distance_m, is_active)
select ('cb500000-0000-0000-0000-0000000000d' || n)::uuid, 'Best Course ' || n,
       '[{"lat":36.0,"lng":-78.0},{"lat":36.004,"lng":-78.0}]', 5000, true
from generate_series(1, 3) n;

insert into parks (id, slug, name, agency, kind, region_code, country_code, timezone)
values ('cb500000-0000-0000-0000-0000000000a1', 'cbest-1', 'Best Park', 'state', 'park', 'US-ZT', 'US', 'America/New_York');

insert into park_courses (id, park_id, global_segment_id, slug, course_shape, status, geometry_source)
select ('cb500000-0000-0000-0000-0000000000c' || n)::uuid, 'cb500000-0000-0000-0000-0000000000a1',
       ('cb500000-0000-0000-0000-0000000000d' || n)::uuid, 'best-' || n, 'loop', 'open', 'osm'
from generate_series(1, 3) n;

create temp table cbest_efforts (
  n int, user_id uuid, segment_id uuid, secs int, activity text, dnf boolean, state text, provenance text
);
insert into cbest_efforts values
  (1, '00000000-0000-0000-0000-0000000cb501', 'cb500000-0000-0000-0000-0000000000d1', 700, 'run', false, 'ok', null),
  (2, '00000000-0000-0000-0000-0000000cb501', 'cb500000-0000-0000-0000-0000000000d1', 500, 'cycle', false, 'ok', null),
  (3, '00000000-0000-0000-0000-0000000cb501', 'cb500000-0000-0000-0000-0000000000d1', 400, 'run', true, 'ok', null),
  (4, '00000000-0000-0000-0000-0000000cb501', 'cb500000-0000-0000-0000-0000000000d1', 300, 'run', false, 'ok', 'flagged'),
  (5, '00000000-0000-0000-0000-0000000cb501', 'cb500000-0000-0000-0000-0000000000d1', 200, 'run', false, 'excluded', null),
  (6, '00000000-0000-0000-0000-0000000cb501', 'cb500000-0000-0000-0000-0000000000d2', 450, 'cycle', false, 'ok', null),
  (7, '00000000-0000-0000-0000-0000000cb501', 'cb500000-0000-0000-0000-0000000000d3', 650, 'run', false, 'ok', null),
  (8, '00000000-0000-0000-0000-0000000cb502', 'cb500000-0000-0000-0000-0000000000d3', 100, 'run', false, 'ok', null);

insert into runs (id, user_id, started_at, distance_m, duration_s, source, activity_type, metadata, is_public, is_dnf)
select ('cb500000-0000-0000-0000-0000000001' || lpad(e.n::text, 2, '0'))::uuid, e.user_id,
       '2027-04-01T12:00:00Z'::timestamptz + make_interval(days => e.n), 5000, 1500, 'app', e.activity,
       jsonb_strip_nulls(jsonb_build_object('activity_type', e.activity, 'import_provenance', e.provenance)), true, e.dnf
  from cbest_efforts e;

insert into global_segment_efforts (global_segment_id, run_id, user_id, time_seconds, started_at, state, state_reason)
select e.segment_id, ('cb500000-0000-0000-0000-0000000001' || lpad(e.n::text, 2, '0'))::uuid, e.user_id, e.secs,
       '2027-04-01T12:00:00Z'::timestamptz + make_interval(days => e.n), e.state,
       case when e.state <> 'ok' then 'This time is held while someone checks it.' end
  from cbest_efforts e;

create function pg_temp.bests_as(p_user uuid) returns setof text
language plpgsql as $$
begin
  perform set_config('request.jwt.claims', json_build_object('sub', p_user, 'role', 'authenticated')::text, true);
  set local role authenticated;
  return query
    select x.line
      from (select gs.name || ' ' || b.best_seconds::int as line
              from my_course_bests(array[
                     'cb500000-0000-0000-0000-0000000000d1', 'cb500000-0000-0000-0000-0000000000d2',
                     'cb500000-0000-0000-0000-0000000000d3']::uuid[]) b
              join global_segments gs on gs.id = b.global_segment_id) x
     order by x.line collate "C";
  reset role;
  perform set_config('request.jwt.claims', '', true);
end;
$$;

select results_eq(
  $$ select pg_temp.bests_as('00000000-0000-0000-0000-0000000cb501') $$,
  $$ values ('Best Course 1 700'), ('Best Course 3 650') $$,
  'the best is the fastest counted on-foot effort; a ride, a DNF, an import and an excluded effort are '
  'left out, and a segment with only a ride has no best');

select results_eq(
  $$ select pg_temp.bests_as('00000000-0000-0000-0000-0000000cb502') $$,
  $$ values ('Best Course 3 100') $$,
  'another runner gets their own best and none of the first runner''s');

-- The left-out efforts were left out for what they were: put back on the
-- boards, the excluded one becomes the best.
update global_segment_efforts set state = 'ok', state_reason = null
 where run_id = 'cb500000-0000-0000-0000-000000000105';
select results_eq(
  $$ select pg_temp.bests_as('00000000-0000-0000-0000-0000000cb501') $$,
  $$ values ('Best Course 1 200'), ('Best Course 3 650') $$,
  'an effort put back on the boards counts as the best');

set local role anon;
select throws_ok(
  $$ select * from my_course_bests(array[]::uuid[]) $$,
  '42501', 'permission denied for function my_course_bests',
  'a signed-out caller is refused the bests');
reset role;

select is(
  (select prosecdef from pg_proc where oid = 'public.my_course_bests(uuid[])'::regprocedure),
  false,
  'my_course_bests runs as the caller, so row-level security on runs and efforts applies');

select * from finish();
rollback;
