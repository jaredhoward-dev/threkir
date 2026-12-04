-- park_courses.route_guide's rail step (migration 20280120100000, decisions
-- § 2827): `{ kind: 'rail', at_m }`, where a course crosses a railway at
-- grade. The shape CHECK (private.park_course_route_guide_ok) accepts it and
-- refuses it with any other field, and still refuses `rail` as a crossing value.

begin;

select plan(4);

select ok(
  private.park_course_route_guide_ok('{"version": 1, "lang": "en", "steps": [
    {"kind": "start", "at_m": 0, "name": "Horseshoe Lake Trail"},
    {"kind": "crossing", "at_m": 400, "crossing": "road", "name": "Park Road"},
    {"kind": "rail", "at_m": 400},
    {"kind": "rail", "at_m": 2600},
    {"kind": "finish", "at_m": 5000}]}'::jsonb),
  'rail steps pass, beside a road crossing at the same place'
);

select ok(
  not private.park_course_route_guide_ok('{"version": 1, "lang": "en", "steps": [
    {"kind": "start", "at_m": 0, "way": "path"},
    {"kind": "rail", "at_m": 10, "name": "Mountain Subdivision"},
    {"kind": "finish", "at_m": 100}]}'::jsonb),
  'a rail step carrying a name fails'
);

select ok(
  not private.park_course_route_guide_ok('{"version": 1, "lang": "en", "steps": [
    {"kind": "start", "at_m": 0, "way": "path"},
    {"kind": "rail", "at_m": 10, "signal": true},
    {"kind": "finish", "at_m": 100}]}'::jsonb),
  'a rail step carrying a signal fails'
);

select ok(
  not private.park_course_route_guide_ok('{"version": 1, "lang": "en", "steps": [
    {"kind": "start", "at_m": 0, "way": "path"},
    {"kind": "crossing", "at_m": 10, "crossing": "rail"},
    {"kind": "finish", "at_m": 100}]}'::jsonb),
  'rail is a step kind, not a crossing value'
);

select * from finish();
rollback;
