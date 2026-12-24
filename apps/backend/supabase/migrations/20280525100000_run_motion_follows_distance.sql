-- A run's stored splits follow its distance (decisions § 3262).
--
-- The split table of a run recorded here (source app or watch) is scaled to
-- runs.distance_m (web splitAxisTotalMetres). The server distance recompute
-- and a hand edit change that figure without touching the track, and
-- run_motion only knew the track's bytes, so the splits stayed on the old
-- distance and were still read as current. Now a row also names the distance
-- it was scaled to: a change queues the run_motion job, hides the row from the
-- connector until it is computed again, and refuses a job that read the old one.
--
-- A row stored before this names no distance, so a recorder's is unread until
-- the ops task 20280525100100 has walked it. The job worker that sends
-- p_axis_distance_m ships first (docs/ops/releasing.md).
--
-- Locks (docs/backend/migration_locks.md): ADD COLUMN, nullable with no
-- default, is catalogue-only under an instant ACCESS EXCLUSIVE on run_motion.
-- The CHECK is added NOT VALID and validated in 20280525100200.
-- CREATE OR REPLACE TRIGGER takes SHARE ROW EXCLUSIVE on runs for an instant.

alter table public.run_motion add column if not exists axis_distance_m numeric(10, 2);
alter table public.run_motion
  add constraint run_motion_axis_distance_m_check
    check (axis_distance_m is null or (axis_distance_m >= 0 and axis_distance_m <> 'NaN'::numeric)) not valid;

comment on column public.run_motion.axis_distance_m is
  'The runs.distance_m the splits were scaled to; null for an import, whose '
  'axis is the device''s own. decisions 3262.';

comment on table public.run_motion is
  'Moving time and per-km / per-mile splits of a run, computed from its stored '
  'track by the run_motion job with the run page''s rule. Current only while '
  'track_url, track_version and axis_distance_m are the run''s. Written by the '
  'worker only. decisions 3123, 3262.';

-- splitAxisTotalMetres (web run_stats.ts) and motionSplitAxisM (job worker).
create or replace function private.run_motion_axis_m(p_source text, p_distance_m numeric)
returns numeric
language sql
immutable
set search_path = ''
as $$
  select case when p_source in ('app', 'watch') then p_distance_m end;
$$;

revoke execute on function private.run_motion_axis_m(text, numeric) from public, anon, authenticated;

-- From 20280320100300_run_motion_functions.sql, with p_axis_distance_m. A new
-- argument is a new signature, so the old one goes: it could store splits
-- without saying which distance they are on.
drop function if exists public.record_run_motion(uuid, text, text, integer, jsonb, jsonb);

create or replace function public.record_run_motion(
  p_run_id uuid,
  p_track_url text,
  p_track_version text,
  p_axis_distance_m numeric,
  p_moving_time_s integer,
  p_splits_km jsonb,
  p_splits_mi jsonb
)
returns boolean
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_user_id uuid;
begin
  if p_track_version is null
     or (p_moving_time_s is not null and p_moving_time_s < 0)
     or not private.run_motion_splits_valid(p_splits_km)
     or not private.run_motion_splits_valid(p_splits_mi) then
    return false;
  end if;

  select r.user_id into v_user_id
    from runs r
   where r.id = p_run_id
     and r.track_url = p_track_url
     and (r.metadata -> 'in_progress') is distinct from 'true'::jsonb
     and private.run_motion_axis_m(r.source, r.distance_m) is not distinct from p_axis_distance_m
     for update;
  if not found
     or public.runs_track_object_version(p_track_url) is distinct from p_track_version then
    return false;
  end if;

  insert into run_motion (run_id, user_id, track_url, track_version, axis_distance_m, moving_time_s, splits_km, splits_mi, computed_at)
  values (p_run_id, v_user_id, p_track_url, p_track_version, p_axis_distance_m, p_moving_time_s, p_splits_km, p_splits_mi, now())
  on conflict (run_id) do update
     set user_id         = excluded.user_id,
         track_url       = excluded.track_url,
         track_version   = excluded.track_version,
         axis_distance_m = excluded.axis_distance_m,
         moving_time_s   = excluded.moving_time_s,
         splits_km       = excluded.splits_km,
         splits_mi       = excluded.splits_mi,
         computed_at     = excluded.computed_at;
  return true;
end;
$$;

revoke execute on function public.record_run_motion(uuid, text, text, numeric, integer, jsonb, jsonb) from public, anon, authenticated;
grant execute on function public.record_run_motion(uuid, text, text, numeric, integer, jsonb, jsonb) to service_role;

comment on function public.record_run_motion(uuid, text, text, numeric, integer, jsonb, jsonb) is
  'Stores a run''s moving time and splits, only while the track''s Storage '
  'version and the distance the splits are scaled to are the ones they were '
  'computed from. False when the run is gone, in progress, or its track or '
  'distance changed. Called by the run_motion job. Service role only; '
  'decisions 3123, 3262.';

-- From 20280410100000_connector_consent_page.sql, with the distance check.
create or replace function public.mcp_run_motion(p_run_ids uuid[])
returns table (run_id uuid, moving_time_s integer, splits_km jsonb, splits_mi jsonb)
language sql
stable
security definer
set search_path = ''
as $$
  select m.run_id, m.moving_time_s, m.splits_km, m.splits_mi
    from public.run_motion m
    join public.runs r on r.id = m.run_id
   where r.id = any (p_run_ids[1:100])
     and r.user_id = auth.uid()
     and (select private.mcp_session_live())
     and (select private.mcp_page_lists('run_detail'))
     and not private.mcp_source_hidden(r.source)
     and m.track_url = r.track_url
     and m.track_version is not distinct from public.runs_track_object_version(r.track_url)
     and m.axis_distance_m is not distinct from private.run_motion_axis_m(r.source, r.distance_m);
$$;

-- From 20280320100400_run_motion_triggers.sql, with the distance change.
create or replace trigger runs_enqueue_motion_update
  after update on public.runs
  for each row
  when (
    new.track_url <> ''
    and (new.metadata -> 'in_progress') is distinct from 'true'::jsonb
    and (
      new.track_url is distinct from old.track_url
      or (old.metadata -> 'in_progress') = 'true'::jsonb
      or (new.source in ('app', 'watch') and new.distance_m is distinct from old.distance_m)
    )
  )
  execute function private.runs_enqueue_motion();
