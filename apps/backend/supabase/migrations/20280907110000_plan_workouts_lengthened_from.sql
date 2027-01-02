-- The distance a long run had before a missed one made it longer (issue #1753,
-- decisions § 3769).
--
-- A long run is made longer for a miss at most once. plan_adjustments records
-- the plan's own stretches, but the free make-up and re-plan write only the
-- new distance, so a second miss could stretch the same run again. The fact is
-- now on the workout, where every engine and every check reads it. Null: never
-- made longer, or put back, or given a distance or kind by hand since.
--
-- The functions that adjust a plan say so with threkir.plan_adjusting, and
-- the column survives their easing. Any other write of a new distance or kind
-- is the runner's, a coach's or an edit they approved, and clears it; that
-- also covers phone apps that do not know the column.
--
-- Lock: a nullable column with no default is a catalogue-only change, and
-- CREATE TRIGGER rewrites nothing. The functions and the backfill are in the
-- next file, so no row is written under this file's ACCESS EXCLUSIVE lock.

alter table plan_workouts add column lengthened_from_m numeric(10, 2);

comment on column plan_workouts.lengthened_from_m is
  'The distance this long run had before it was made longer for a missed one. '
  'While set, nothing makes it longer again. Cleared when the change is put '
  'back or the distance or kind is set by hand.';

create function private.clear_lengthened_from()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if current_setting('threkir.plan_adjusting', true) = 'on' then
    return new;
  end if;
  new.lengthened_from_m := null;
  return new;
end;
$$;

revoke execute on function private.clear_lengthened_from() from public, anon, authenticated;

create trigger plan_workouts_clear_lengthened_from
  before update on plan_workouts
  for each row
  when (old.lengthened_from_m is not null
        and new.lengthened_from_m is not distinct from old.lengthened_from_m
        and (new.target_distance_m is distinct from old.target_distance_m
             or new.kind is distinct from old.kind))
  execute function private.clear_lengthened_from();
