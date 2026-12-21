-- GENERATED from fixtures/workout_structure_cases.json by
-- apps/web/src/lib/training/workout_structure.test.ts — never hand-edit.
-- Regenerate: cd apps/web && WORKOUT_STRUCTURE_WRITE=1 npx tsx --test src/lib/training/workout_structure.test.ts
--
-- private.workout_structure_error (migration 20280307100000, decisions § 3111)
-- gives every case the answer the web and phone validators give.

begin;
select plan(48);

create temp table wse_cases (name text, structure text, error text);
insert into wse_cases values
  ('no steps at all', 'null', null),
  ('generated tempo', '{"warmup":{"distance_m":1500,"pace":"easy"},"steady":{"distance_m":6000,"pace_sec_per_km":270},"cooldown":{"distance_m":1500,"pace":"easy"}}', null),
  ('generated intervals', '{"warmup":{"distance_m":1500,"pace":"easy"},"repeats":{"count":5,"distance_m":1000,"pace_sec_per_km":240,"recovery_distance_m":400,"recovery_pace":"jog"},"cooldown":{"distance_m":1500,"pace":"easy"}}', null),
  ('walk-run week', '{"warmup":{"duration_s":300,"pace":"easy"},"repeats":{"count":8,"duration_s":60,"pace_sec_per_km":732,"recovery_duration_s":90,"recovery_pace":"walk"},"cooldown":{"duration_s":300,"pace":"easy"}}', null),
  ('catalogue walk-run week, no absolute pace', '{"warmup":{"duration_s":300,"pace":"easy"},"repeats":{"count":8,"duration_s":60,"recovery_duration_s":90,"recovery_pace":"walk"},"cooldown":{"duration_s":300,"pace":"easy"}}', null),
  ('continuous walk-run week, no recovery', '{"warmup":{"duration_s":300,"pace":"easy"},"repeats":{"count":1,"duration_s":1800,"recovery_pace":"walk"},"cooldown":{"duration_s":300,"pace":"easy"}}', null),
  ('graduation 5K between timed walks', '{"warmup":{"duration_s":300,"pace":"easy"},"repeats":{"count":1,"distance_m":5000,"recovery_pace":"walk"},"cooldown":{"duration_s":300,"pace":"easy"}}', null),
  ('timed reps, 6 x 3 min', '{"repeats":{"count":6,"duration_s":180,"recovery_duration_s":120,"recovery_pace":"jog"}}', null),
  ('strides on the end of an easy run', '{"steady":{"distance_m":6000},"repeats":{"count":6,"duration_s":20,"recovery_duration_s":60,"recovery_pace":"easy"}}', null),
  ('web editor in miles, with fractions and no recovery', '{"warmup":{"distance_m":3218.688,"pace":"easy"},"repeats":{"count":4,"distance_m":804.672,"pace_sec_per_km":248.5484768949,"recovery_distance_m":0,"recovery_pace":"jog"}}', null),
  ('steady with no pace', '{"steady":{"distance_m":8000}}', null),
  ('timed steady', '{"steady":{"duration_s":1200,"pace_sec_per_km":270}}', null),
  ('warm-up with no pace word', '{"warmup":{"distance_m":1500},"steady":{"distance_m":5000}}', null),
  ('reps with a distance and a time', '{"repeats":{"count":5,"distance_m":1000,"duration_s":240,"pace_sec_per_km":240,"recovery_distance_m":400,"recovery_duration_s":90,"recovery_pace":"jog"}}', null),
  ('reps alone', '{"repeats":{"count":6,"distance_m":800}}', null),
  ('null parts and fields read as absent', '{"warmup":null,"steady":{"distance_m":5000,"duration_s":null},"repeats":null}', null),
  ('the most reps allowed', '{"repeats":{"count":200,"duration_s":30,"recovery_duration_s":30,"recovery_pace":"walk"}}', null),
  ('a plain list', '[{"distance_m":400}]', 'workout steps must be an object'),
  ('a text', '"6 x 400 m"', 'workout steps must be an object'),
  ('a number', '5', 'workout steps must be an object'),
  ('empty', '{}', 'workout steps are empty'),
  ('only null parts', '{"warmup":null}', 'workout steps are empty'),
  ('an unknown part', '{"reps":6,"on_m":1600}', 'workout steps have an unknown part "on_m"'),
  ('a part that is a list', '{"warmup":[1500]}', 'warmup must be an object'),
  ('a part that is a number', '{"steady":8000}', 'steady must be an object'),
  ('text as a distance', '{"steady":{"distance_m":"8 km"}}', 'steady.distance_m must be a number from 1 to 1000000'),
  ('a number written as text', '{"steady":{"distance_m":"8000"}}', 'steady.distance_m must be a number from 1 to 1000000'),
  ('true as a distance', '{"steady":{"distance_m":true}}', 'steady.distance_m must be a number from 1 to 1000000'),
  ('a negative distance', '{"warmup":{"distance_m":-1500}}', 'warmup.distance_m must be a number from 1 to 1000000'),
  ('a zero distance', '{"cooldown":{"distance_m":0}}', 'cooldown.distance_m must be a number from 1 to 1000000'),
  ('a distance past the watch limit', '{"steady":{"distance_m":1000001}}', 'steady.distance_m must be a number from 1 to 1000000'),
  ('a fraction of a second', '{"steady":{"duration_s":90.5}}', 'steady.duration_s must be a whole number from 1 to 65535'),
  ('a duration past the watch limit', '{"steady":{"duration_s":65536}}', 'steady.duration_s must be a whole number from 1 to 65535'),
  ('a part with no size', '{"steady":{"pace_sec_per_km":300}}', 'steady needs a distance or a duration'),
  ('reps with no size', '{"repeats":{"count":5}}', 'repeats needs a distance or a duration'),
  ('reps with no count', '{"repeats":{"distance_m":400}}', 'repeats needs a count'),
  ('9,999 reps', '{"repeats":{"count":9999,"distance_m":400}}', 'repeats.count must be a whole number from 1 to 200'),
  ('zero reps', '{"repeats":{"count":0,"distance_m":400}}', 'repeats.count must be a whole number from 1 to 200'),
  ('half a rep', '{"repeats":{"count":2.5,"distance_m":400}}', 'repeats.count must be a whole number from 1 to 200'),
  ('text as a count', '{"repeats":{"count":"6","distance_m":400}}', 'repeats.count must be a whole number from 1 to 200'),
  ('a negative recovery', '{"repeats":{"count":6,"distance_m":400,"recovery_distance_m":-1}}', 'repeats.recovery_distance_m must be a number from 0 to 1000000'),
  ('an impossible rep pace', '{"repeats":{"count":6,"distance_m":400,"pace_sec_per_km":30}}', 'repeats.pace_sec_per_km must be a number from 120 to 5940'),
  ('a pace as text', '{"steady":{"distance_m":5000,"pace_sec_per_km":"5:00"}}', 'steady.pace_sec_per_km must be a number from 120 to 5940'),
  ('an unknown pace word', '{"warmup":{"distance_m":1500,"pace":"zippy"}}', 'warmup.pace must be easy'),
  ('an unknown recovery word', '{"repeats":{"count":6,"distance_m":400,"recovery_pace":"float"}}', 'repeats.recovery_pace must be one of easy, jog, walk'),
  ('a pace word that is a number', '{"warmup":{"distance_m":1500,"pace":360}}', 'warmup.pace must be easy'),
  ('a nested rep', '{"repeats":{"count":6,"rep":{"distance_m":400}}}', 'repeats has an unknown field "rep"'),
  ('an unknown field', '{"steady":{"distance_m":5000,"hr":150}}', 'steady has an unknown field "hr"');

select is(private.workout_structure_error(structure::jsonb), error, name) from wse_cases;

select * from finish();
rollback;
