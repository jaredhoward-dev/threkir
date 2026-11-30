-- park_courses.route_guide's turnaround step (migration 20280113120000,
-- decisions § 2656): `{ kind: 'turnaround', at_m, landmark? }`, where an
-- out-and-back stretch doubles back on itself. The shape CHECK
-- (private.park_course_route_guide_ok) accepts it with or without a
-- landmark, and refuses a blank landmark, a landmark that is not a string,
-- and fields that belong to other kinds.

begin;

select plan(5);

select ok(
  private.park_course_route_guide_ok('{"version": 1, "lang": "en", "steps": [
    {"kind": "start", "at_m": 0, "name": "Loop Trail"},
    {"kind": "turnaround", "at_m": 1250},
    {"kind": "turnaround", "at_m": 3100, "landmark": "Forestry Trail"},
    {"kind": "finish", "at_m": 5000}]}'::jsonb),
  'a turnaround, with or without a landmark, passes'
);

select ok(
  not private.park_course_route_guide_ok('{"version": 1, "lang": "en", "steps": [
    {"kind": "start", "at_m": 0, "way": "path"},
    {"kind": "turnaround", "at_m": 10, "landmark": " "},
    {"kind": "finish", "at_m": 100}]}'::jsonb),
  'a turnaround with a blank landmark fails'
);

select ok(
  not private.park_course_route_guide_ok('{"version": 1, "lang": "en", "steps": [
    {"kind": "start", "at_m": 0, "way": "path"},
    {"kind": "turnaround", "at_m": 10, "landmark": 7},
    {"kind": "finish", "at_m": 100}]}'::jsonb),
  'a turnaround whose landmark is not a string fails'
);

select ok(
  not private.park_course_route_guide_ok('{"version": 1, "lang": "en", "steps": [
    {"kind": "start", "at_m": 0, "way": "path"},
    {"kind": "turnaround", "at_m": 10, "name": "Loop Trail"},
    {"kind": "finish", "at_m": 100}]}'::jsonb),
  'a turnaround carrying a name fails'
);

select ok(
  not private.park_course_route_guide_ok('{"version": 1, "lang": "en", "steps": [
    {"kind": "start", "at_m": 0, "way": "path"},
    {"kind": "turnaround", "at_m": 10, "turn": "left"},
    {"kind": "finish", "at_m": 100}]}'::jsonb),
  'a turnaround carrying a turn fails'
);

select * from finish();
rollback;
