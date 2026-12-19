-- Put the activities the Strava repair holds back in the data export (issue
-- #1638, decisions § 3018).
--
-- private.hold_misfiled_strava_activities moves a ride, swim or the like that
-- an archive import saved as a run into private.held_strava_activities, out of
-- `runs`. The row is still the person's data, so an Art 15 / Art 20 export
-- has to carry it, but the private schema is not served over the API. The
-- export workers read it through this function, one page at a time, as they
-- read every table: `order`, `limit` and `offset` on a GET.
--
-- Service role only. Locks: a new function.

create or replace function public.export_held_strava_activities(p_user_id uuid)
returns table (
  run_id uuid,
  kind text,
  run jsonb,
  gear_ids uuid[],
  held_at timestamptz
)
language sql
stable
security definer
set search_path = pg_catalog
as $$
  select h.run_id, h.kind, h.run, h.gear_ids, h.held_at
  from private.held_strava_activities h
  where h.user_id = p_user_id;
$$;

revoke execute on function public.export_held_strava_activities(uuid) from public, anon, authenticated;
grant execute on function public.export_held_strava_activities(uuid) to service_role;
