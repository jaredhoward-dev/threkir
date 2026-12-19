-- Project a follow-along session's plan link and discipline into the
-- `activities` view's lift-branch summary (decisions § 3047).
--
-- Exercise calories charged every gym workout at 5.0 MET (resistance
-- training). A follow-along yoga, Pilates or stretching session burns half of
-- that or less, so `gymWorkoutMet` (web `nutrition/exercise_calories.ts` ↔
-- mobile `exercise_calories.dart`) charges a workout whose metadata names a
-- `session_plan_id` by its `session_discipline`. Web reads `gym_workouts`
-- rows whole; mobile reads this view, so the two keys are projected here
-- under their metadata names and the same helper reads either.
--
-- CREATE OR REPLACE stays legal: the output columns and their types are
-- unchanged, only the jsonb `summary` builder on the lift branch grows two
-- keys, both null for an ordinary workout. Both are projected for the
-- owner's own rows only (`w.user_id = auth.uid()`), null on anyone else's:
-- the view is security_invoker, so a follower reading a public workout would
-- otherwise read the discipline, a free-text label the author may have
-- written as "Back pain rehab" or "Prenatal yoga", which can say something
-- about their health. Exercise calories are computed only for one's own day,
-- so no reader of another runner's row needs either key. The session
-- check-in is not projected at all. security_invoker and the grant are
-- restated verbatim.
create or replace view public.activities
with (security_invoker = true) as
select
  r.id,
  r.user_id,
  'run'::text as kind,
  r.started_at,
  jsonb_build_object(
    'distance_m', r.distance_m,
    'duration_s', r.duration_s,
    'activity_type', r.activity_type,
    'elevation_gain_m', r.elevation_gain_m,
    'is_dnf', r.is_dnf
  ) as summary,
  r.is_public
from public.runs r
union all
select
  w.id,
  w.user_id,
  'lift'::text as kind,
  w.started_at,
  jsonb_build_object(
    'title', w.title,
    'set_count', w.set_count,
    'volume_kg', w.volume_kg,
    'duration_s', w.duration_s,
    'session_plan_id', case when w.user_id = auth.uid() then w.metadata->>'session_plan_id' end,
    'session_discipline', case when w.user_id = auth.uid() then w.metadata->>'session_discipline' end
  ) as summary,
  w.is_public
from public.gym_workouts w
union all
select
  f.id,
  f.user_id,
  'meal'::text as kind,
  f.started_at,
  jsonb_build_object(
    'item_name', f.item_name,
    'calories', f.calories,
    'meal_slot', f.meal_slot
  ) as summary,
  f.is_public
from public.food_log f;

grant select on public.activities to authenticated;
