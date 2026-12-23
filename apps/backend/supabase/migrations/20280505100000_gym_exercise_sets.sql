-- Exercise history that can be read to its end (decisions 3230).
--
-- `gym_exercise_set_history` and `gym_exercise_set_history_batch` return raw
-- sets with no order and no column that identifies a set, so PostgREST cuts
-- them at `db.max-rows` (1,000) in whatever order the plan produced and a
-- caller cannot ask for the rest. A record older than the cut is then missing
-- from the progression page, and a set that beats nothing is shown as one.
--
-- `gym_exercise_sets` is the batched reader with the set's id beside each row.
-- The id is a total order over rows that never move, so a client pages it with
-- the keyset filter it already uses on tables: `order=set_id.asc`,
-- `or=(set_id.gt."...")`, `limit=1000`. One exercise is a batch of one.
--
-- Added under a new name rather than by changing the two readers: a new
-- column in a `returns table` needs a drop, and a second signature under one
-- name is ambiguous to PostgREST. Both stay as they were for a web page opened
-- before the release.
create function public.gym_exercise_sets(p_names text[])
returns table (
  set_id uuid,
  normalised_name text,
  workout_id uuid,
  started_at timestamptz,
  exercise_name text,
  reps integer,
  weight_kg numeric,
  rpe numeric,
  duration_s integer,
  set_type text
)
language sql
stable
security invoker
set search_path = ''
as $$
  select s.id, s.exercise_key, s.workout_id, gw.started_at, s.exercise_name,
         s.reps, s.weight_kg, s.rpe, s.duration_s, s.set_type
  from public.gym_sets s
  join public.gym_workouts gw on gw.id = s.workout_id
  where gw.user_id = (select auth.uid())
    and s.exercise_key <> ''
    and s.exercise_key in (
      select public.normalise_exercise_name(n) from unnest(p_names) as n
    );
$$;

comment on function public.gym_exercise_sets(text[]) is
  'Every set the caller has logged of the named exercises, with the set id to page by. Read it in `set_id` order with a keyset cursor: one response stops at db.max-rows.';

revoke all on function public.gym_exercise_sets(text[]) from public, anon;
grant execute on function public.gym_exercise_sets(text[]) to authenticated;
