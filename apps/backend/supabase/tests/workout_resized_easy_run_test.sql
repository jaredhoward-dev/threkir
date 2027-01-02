-- GENERATED from fixtures/workout_structure_cases.json by
-- apps/web/src/lib/training/workout_structure.test.ts — never hand-edit.
-- Regenerate: cd apps/web && WORKOUT_STRUCTURE_WRITE=1 npx tsx --test src/lib/training/workout_structure.test.ts
--
-- private.resized_easy_run (migration 20280902100000, decisions § 3758) gives
-- every case the answer the web and phone engines give.

begin;
select plan(43);

create temp table wer_cases (
  name text, steps jsonb, full_m numeric, new_m numeric, pace integer, want_steps jsonb);
insert into wer_cases values
  ('a shorter easy run keeps its strides', '{"warmup":{"distance_m":6300,"pace":"easy"},"repeats":{"count":6,"distance_m":100,"recovery_distance_m":100,"recovery_pace":"jog"},"cooldown":{"distance_m":500,"pace":"easy"}}', 8000, 6800, 360, '{"warmup":{"distance_m":5100,"pace":"easy"},"repeats":{"count":6,"distance_m":100,"recovery_distance_m":100,"recovery_pace":"jog"},"cooldown":{"distance_m":500,"pace":"easy"}}'),
  ('a longer one keeps them too', '{"warmup":{"distance_m":6300,"pace":"easy"},"repeats":{"count":6,"distance_m":100,"recovery_distance_m":100,"recovery_pace":"jog"},"cooldown":{"distance_m":500,"pace":"easy"}}', 8000, 10000, 360, '{"warmup":{"distance_m":8300,"pace":"easy"},"repeats":{"count":6,"distance_m":100,"recovery_distance_m":100,"recovery_pace":"jog"},"cooldown":{"distance_m":500,"pace":"easy"}}'),
  ('half the run holds a fifth of it in strides', '{"warmup":{"distance_m":6300,"pace":"easy"},"repeats":{"count":6,"distance_m":100,"recovery_distance_m":100,"recovery_pace":"jog"},"cooldown":{"distance_m":500,"pace":"easy"}}', 8000, 4000, 360, '{"warmup":{"distance_m":2700,"pace":"easy"},"repeats":{"count":4,"distance_m":100,"recovery_distance_m":100,"recovery_pace":"jog"},"cooldown":{"distance_m":500,"pace":"easy"}}'),
  ('one stride left is none', '{"warmup":{"distance_m":6300,"pace":"easy"},"repeats":{"count":6,"distance_m":100,"recovery_distance_m":100,"recovery_pace":"jog"},"cooldown":{"distance_m":500,"pace":"easy"}}', 8000, 1900, 360, null),
  ('a finish that was a fifth or less stays whole', '{"warmup":{"distance_m":17000,"pace":"easy"},"steady":{"distance_m":3000,"pace_sec_per_km":290}}', 20000, 17000, 330, '{"warmup":{"distance_m":14000,"pace":"easy"},"steady":{"distance_m":3000,"pace_sec_per_km":290}}'),
  ('a longer finish keeps its share, down to 100 m', '{"warmup":{"distance_m":15000,"pace":"easy"},"steady":{"distance_m":5000,"pace_sec_per_km":290}}', 20000, 17000, 330, '{"warmup":{"distance_m":12800,"pace":"easy"},"steady":{"distance_m":4200,"pace_sec_per_km":290}}'),
  ('a longer long run adds easy distance, never finish', '{"warmup":{"distance_m":15000,"pace":"easy"},"steady":{"distance_m":5000,"pace_sec_per_km":290}}', 20000, 22000, 330, '{"warmup":{"distance_m":17000,"pace":"easy"},"steady":{"distance_m":5000,"pace_sec_per_km":290}}'),
  ('a finish with no run pace to compare is still the extra', '{"warmup":{"distance_m":15000,"pace":"easy"},"steady":{"distance_m":5000,"pace_sec_per_km":290}}', 20000, 22000, null, '{"warmup":{"distance_m":17000,"pace":"easy"},"steady":{"distance_m":5000,"pace_sec_per_km":290}}'),
  ('a finish alone leaves the easy running unsaid', '{"steady":{"distance_m":5000,"pace_sec_per_km":290}}', 20000, 17000, 330, '{"steady":{"distance_m":4200,"pace_sec_per_km":290}}'),
  ('and is left as it is by a longer run', '{"steady":{"distance_m":5000,"pace_sec_per_km":290}}', 20000, 22000, 330, '{"steady":{"distance_m":5000,"pace_sec_per_km":290}}'),
  ('strides alone do the same', '{"repeats":{"count":6,"distance_m":100,"recovery_distance_m":100,"recovery_pace":"jog"}}', 7000, 6000, 360, '{"repeats":{"count":6,"distance_m":100,"recovery_distance_m":100,"recovery_pace":"jog"}}'),
  ('unsaid easy running takes the change before a short warm-up', '{"warmup":{"distance_m":1000,"pace":"easy"},"repeats":{"count":6,"distance_m":100,"recovery_distance_m":100,"recovery_pace":"jog"}}', 8000, 6800, 360, '{"warmup":{"distance_m":1000,"pace":"easy"},"repeats":{"count":6,"distance_m":100,"recovery_distance_m":100,"recovery_pace":"jog"}}'),
  ('timed strides are sized by time', '{"steady":{"distance_m":6000},"repeats":{"count":6,"duration_s":20,"recovery_duration_s":60,"recovery_pace":"easy"}}', 8000, 7600, 360, '{"steady":{"distance_m":5600},"repeats":{"count":6,"duration_s":20,"recovery_duration_s":60,"recovery_pace":"easy"}}'),
  ('and lose repeats past a fifth', '{"steady":{"distance_m":6000},"repeats":{"count":6,"duration_s":20,"recovery_duration_s":60,"recovery_pace":"easy"}}', 8000, 6800, 360, '{"steady":{"distance_m":5050},"repeats":{"count":5,"duration_s":20,"recovery_duration_s":60,"recovery_pace":"easy"}}'),
  ('timed strides on top of the distance stay on top of it', '{"steady":{"distance_m":8000},"repeats":{"count":6,"duration_s":20,"recovery_duration_s":60,"recovery_pace":"easy"}}', 8000, 7600, 360, '{"steady":{"distance_m":7600},"repeats":{"count":6,"duration_s":20,"recovery_duration_s":60,"recovery_pace":"easy"}}'),
  ('timed strides use their own pace', '{"warmup":{"distance_m":7000,"pace":"easy"},"repeats":{"count":4,"duration_s":30,"pace_sec_per_km":200,"recovery_distance_m":100,"recovery_pace":"walk"}}', 8000, 5000, 360, '{"warmup":{"distance_m":4000,"pace":"easy"},"repeats":{"count":4,"duration_s":30,"pace_sec_per_km":200,"recovery_distance_m":100,"recovery_pace":"walk"}}'),
  ('a timed finish loses whole minutes', '{"warmup":{"distance_m":12000,"pace":"easy"},"steady":{"duration_s":1200,"pace_sec_per_km":300}}', 16000, 13600, 330, '{"warmup":{"distance_m":10200,"pace":"easy"},"steady":{"duration_s":1020,"pace_sec_per_km":300}}'),
  ('a timed warm-up can''t be resized', '{"warmup":{"duration_s":600,"pace":"easy"},"steady":{"distance_m":3000,"pace_sec_per_km":290}}', 20000, 17000, 330, null),
  ('a timed steady part at the run''s own pace can''t be resized', '{"steady":{"duration_s":2400},"repeats":{"count":6,"distance_m":100,"recovery_distance_m":100,"recovery_pace":"jog"}}', 8000, 6800, 360, null),
  ('repeats that fill the run leave no easy running', '{"repeats":{"count":5,"distance_m":800,"recovery_distance_m":200,"recovery_pace":"jog"}}', 5000, 4000, 360, null),
  ('timed repeats that fill the run leave none either', '{"repeats":{"count":8,"duration_s":180,"recovery_duration_s":120}}', 5000, 4000, 360, null),
  ('one steady part that is the whole run is the run', '{"steady":{"distance_m":8000,"pace_sec_per_km":350}}', 8000, 6800, null, '{"steady":{"distance_m":6800,"pace_sec_per_km":350}}'),
  ('a steady part no faster than the run is easy running', '{"warmup":{"distance_m":2000,"pace":"easy"},"steady":{"distance_m":6000,"pace_sec_per_km":360}}', 8000, 6800, 360, '{"warmup":{"distance_m":2000,"pace":"easy"},"steady":{"distance_m":4800,"pace_sec_per_km":360}}'),
  ('a resized part drops the time it also held', '{"warmup":{"distance_m":2000,"pace":"easy"},"steady":{"distance_m":6000,"duration_s":2160}}', 8000, 6800, 360, '{"warmup":{"distance_m":2000,"pace":"easy"},"steady":{"distance_m":4800}}'),
  ('a warm-up that would stop being the longest shares the cut', '{"warmup":{"distance_m":2000,"pace":"easy"},"steady":{"distance_m":6000,"pace_sec_per_km":290},"cooldown":{"distance_m":1900,"pace":"easy"}}', 9900, 4950, 330, '{"warmup":{"distance_m":1000,"pace":"easy"},"steady":{"distance_m":3000,"pace_sec_per_km":290},"cooldown":{"distance_m":950,"pace":"easy"}}'),
  ('the cool-down takes the change when it is the longest', '{"warmup":{"distance_m":1000,"pace":"easy"},"steady":{"distance_m":3000,"pace_sec_per_km":290},"cooldown":{"distance_m":6000,"pace":"easy"}}', 10000, 11000, 330, '{"warmup":{"distance_m":1000,"pace":"easy"},"steady":{"distance_m":3000,"pace_sec_per_km":290},"cooldown":{"distance_m":7000,"pace":"easy"}}'),
  ('strides and a finish are cut together', '{"warmup":{"distance_m":10000,"pace":"easy"},"repeats":{"count":4,"distance_m":100,"recovery_distance_m":100,"recovery_pace":"jog"},"steady":{"distance_m":3000,"pace_sec_per_km":290}}', 13800, 10000, 330, '{"warmup":{"distance_m":7500,"pace":"easy"},"repeats":{"count":2,"distance_m":100,"recovery_distance_m":100,"recovery_pace":"jog"},"steady":{"distance_m":2100,"pace_sec_per_km":290}}'),
  ('the finish stays when the strides go', '{"warmup":{"distance_m":10000,"pace":"easy"},"repeats":{"count":3,"distance_m":100,"recovery_distance_m":100,"recovery_pace":"jog"},"steady":{"distance_m":3000,"pace_sec_per_km":290}}', 13600, 6800, 330, '{"warmup":{"distance_m":5300,"pace":"easy"},"steady":{"distance_m":1500,"pace_sec_per_km":290}}'),
  ('a finish cut to nothing leaves no steps', '{"warmup":{"distance_m":700,"pace":"easy"},"steady":{"distance_m":100,"pace_sec_per_km":290}}', 800, 400, 330, null),
  ('easy parts with no extra are resized', '{"warmup":{"distance_m":1000,"pace":"easy"},"steady":{"distance_m":6000},"cooldown":{"distance_m":1000,"pace":"easy"}}', 8000, 6800, 360, '{"warmup":{"distance_m":1000,"pace":"easy"},"steady":{"distance_m":4800},"cooldown":{"distance_m":1000,"pace":"easy"}}'),
  ('steps that add up to more than the target add up to the new one', '{"warmup":{"distance_m":6300,"pace":"easy"},"repeats":{"count":6,"distance_m":100,"recovery_distance_m":100,"recovery_pace":"jog"},"cooldown":{"distance_m":500,"pace":"easy"}}', 7000, 6000, 360, '{"warmup":{"distance_m":4300,"pace":"easy"},"repeats":{"count":6,"distance_m":100,"recovery_distance_m":100,"recovery_pace":"jog"},"cooldown":{"distance_m":500,"pace":"easy"}}'),
  ('a run with no distance is its steps', '{"warmup":{"distance_m":6300,"pace":"easy"},"repeats":{"count":6,"distance_m":100,"recovery_distance_m":100,"recovery_pace":"jog"},"cooldown":{"distance_m":500,"pace":"easy"}}', null, 7000, 360, '{"warmup":{"distance_m":5300,"pace":"easy"},"repeats":{"count":6,"distance_m":100,"recovery_distance_m":100,"recovery_pace":"jog"},"cooldown":{"distance_m":500,"pace":"easy"}}'),
  ('but not when they are timed', '{"steady":{"distance_m":6000},"repeats":{"count":6,"duration_s":20,"recovery_duration_s":60,"recovery_pace":"easy"}}', null, 7000, 360, null),
  ('mile distances keep two decimals', '{"warmup":{"distance_m":8046.72,"pace":"easy"},"repeats":{"count":4,"distance_m":100,"recovery_distance_m":100,"recovery_pace":"jog"}}', 8846.72, 7519.71, 360, '{"warmup":{"distance_m":6719.71,"pace":"easy"},"repeats":{"count":4,"distance_m":100,"recovery_distance_m":100,"recovery_pace":"jog"}}'),
  ('the older spelling of repeats comes back flat', '{"warmup":{"distance_m":6800,"pace":"easy"},"repeats":{"count":6,"rep":{"distance_m":100},"recovery":{"distance_m":100,"pace":"jog"}},"steady":null}', 8000, 6800, 360, '{"warmup":{"distance_m":5600,"pace":"easy"},"repeats":{"count":6,"distance_m":100,"recovery_distance_m":100,"recovery_pace":"jog"}}'),
  ('a part stored as null is left out', '{"warmup":{"distance_m":6800,"pace":"easy"},"repeats":{"count":6,"distance_m":100,"recovery_distance_m":100,"recovery_pace":"jog"},"cooldown":null}', 8000, 6800, 360, '{"warmup":{"distance_m":5600,"pace":"easy"},"repeats":{"count":6,"distance_m":100,"recovery_distance_m":100,"recovery_pace":"jog"}}'),
  ('a pace word the table refuses can''t be saved', '{"warmup":{"distance_m":6800,"pace":"float"},"repeats":{"count":6,"distance_m":100,"recovery_distance_m":100,"recovery_pace":"jog"}}', 8000, 6800, 360, null),
  ('broken steps can''t be resized', '{"reps":6}', 8000, 6800, 360, null),
  ('a run with no steps has none', null, 8000, 6800, 360, null),
  ('a run of no distance holds none', '{"warmup":{"distance_m":6300,"pace":"easy"},"repeats":{"count":6,"distance_m":100,"recovery_distance_m":100,"recovery_pace":"jog"},"cooldown":{"distance_m":500,"pace":"easy"}}', 8000, 0, 360, null),
  ('past 500 km nothing is resized', '{"warmup":{"distance_m":6300,"pace":"easy"},"repeats":{"count":6,"distance_m":100,"recovery_distance_m":100,"recovery_pace":"jog"},"cooldown":{"distance_m":500,"pace":"easy"}}', 8000, 500001, 360, null),
  ('a recovery of 0 m with a time is sized by its time', '{"warmup":{"distance_m":6000,"pace":"easy"},"repeats":{"count":4,"distance_m":200,"recovery_distance_m":0,"recovery_duration_s":60,"recovery_pace":"walk"}}', 8000, 6800, 360, '{"warmup":{"distance_m":5166.67,"pace":"easy"},"repeats":{"count":3,"distance_m":200,"recovery_distance_m":0,"recovery_duration_s":60,"recovery_pace":"walk"}}');

select is(private.resized_easy_run(c.steps, c.full_m, c.new_m, c.pace), c.want_steps, c.name)
from wer_cases c;
select ok(
  not has_function_privilege('authenticated', 'private.resized_easy_run(jsonb, numeric, numeric, integer)', 'execute'),
  'a client cannot call it');

select * from finish();
rollback;
