-- The functions behind run_motion (20280320100200, issue #1672 B7, decisions
-- § 3123): queue a run_motion job when a finished run's track lands or is
-- uploaded again, store what the worker computed, walk older runs, and give
-- the connector the current figures of its own runs.
--
-- Functions and comments only: no lock on runs that blocks a reader or a
-- writer. The triggers are the next two files.

-- Auxiliary to the run's save: a failure is a warning, never a refused run.
create or replace function private.runs_enqueue_motion()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  begin
    insert into jobs (kind, payload, scheduled_at)
    values (
      'run_motion',
      jsonb_build_object('run_id', new.id, 'user_id', new.user_id),
      job_scheduled_at_for_user(new.user_id)
    )
    on conflict do nothing;
  exception when others then
    raise warning 'runs_enqueue_motion: run % not queued: % (%)', new.id, sqlerrm, sqlstate;
  end;
  return null;
end;
$$;

revoke execute on function private.runs_enqueue_motion() from public, anon, authenticated;

-- A finished run's track written to Storage again (a new version at the same
-- path, or an object created under a path the row already names) queues the
-- job; the stored figures stop being read at once, because their version is
-- no longer the object's. The run is found by the path's rule in
-- runs_climb_track_rewritten (20280303100200). The upload never fails over it.
create or replace function private.runs_motion_track_rewritten()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_run_id uuid;
  v_user   uuid;
begin
  if tg_op = 'UPDATE'
     and new.name is not distinct from old.name
     and coalesce(new.version, new.id::text) is not distinct from coalesce(old.version, old.id::text) then
    return null;
  end if;
  begin
    v_run_id := substring(new.name from
      '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})\.json\.gz$')::uuid;
    if v_run_id is null then
      return null;
    end if;
    select r.user_id into v_user
      from runs r
     where r.id = v_run_id
       and r.track_url = new.name
       and (r.metadata -> 'in_progress') is distinct from 'true'::jsonb;
    if not found then
      return null;
    end if;
    insert into jobs (kind, payload, scheduled_at)
    values (
      'run_motion',
      jsonb_build_object('run_id', v_run_id, 'user_id', v_user),
      job_scheduled_at_for_user(v_user)
    )
    on conflict do nothing;
  exception when others then
    raise warning 'runs_motion_track_rewritten: % not queued: % (%)', new.name, sqlerrm, sqlstate;
  end;
  return null;
end;
$$;

revoke execute on function private.runs_motion_track_rewritten() from public, anon, authenticated;

-- One split as stored: four keys, the numbers the run page's split table
-- shows. Anything else in the worker's list is refused rather than stored.
create or replace function private.run_motion_splits_valid(p_splits jsonb)
returns boolean
language sql
immutable
set search_path = ''
as $$
  select jsonb_typeof(p_splits) = 'array'
     and jsonb_array_length(p_splits) <= 1000
     and not exists (
       select 1
         from jsonb_array_elements(p_splits) e(v)
        where case
                when jsonb_typeof(e.v) <> 'object' then true
                else (select count(*) from jsonb_object_keys(e.v)) <> 4
                  or coalesce(jsonb_typeof(e.v -> 'n'), '') <> 'number'
                  or coalesce(jsonb_typeof(e.v -> 'distance_m'), '') <> 'number'
                  or coalesce(jsonb_typeof(e.v -> 'pace_s_per_km'), '') <> 'number'
                  or coalesce(jsonb_typeof(e.v -> 'elevation_m'), '') not in ('number', 'null')
              end
     );
$$;

revoke execute on function private.run_motion_splits_valid(jsonb) from public, anon, authenticated;

-- The distance a run's split axis is scaled to, the rule of
-- splitAxisTotalMetres (web run_stats.ts): a recorder's own distance_m, none
-- for an import.
create or replace function private.run_motion_axis_m(p_source text, p_distance_m numeric)
returns numeric
language sql
immutable
set search_path = ''
as $$
  select case when p_source in ('app', 'watch') then p_distance_m end;
$$;

revoke execute on function private.run_motion_axis_m(text, numeric) from public, anon, authenticated;

-- Stores the worker's figures for one run, only while p_track_version is
-- still the stored object's (the row is locked first, so a rewrite that
-- landed while the job ran refuses the old bytes' figures and the job it
-- queued computes the new ones). The same for the run's distance, which a
-- recorder's split axis is scaled to (p_axis_distance_m, null for an import):
-- a recompute or edit that landed meanwhile queued its own job. Replaces what
-- was stored for older bytes or an older distance.
-- A run still in progress is refused: its track is still growing.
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
     set user_id       = excluded.user_id,
         track_url     = excluded.track_url,
         track_version = excluded.track_version,
         axis_distance_m = excluded.axis_distance_m,
         moving_time_s = excluded.moving_time_s,
         splits_km     = excluded.splits_km,
         splits_mi     = excluded.splits_mi,
         computed_at   = excluded.computed_at;
  return true;
end;
$$;

revoke execute on function public.record_run_motion(uuid, text, text, numeric, integer, jsonb, jsonb) from public, anon, authenticated;
grant execute on function public.record_run_motion(uuid, text, text, numeric, integer, jsonb, jsonb) to service_role;

comment on function public.record_run_motion(uuid, text, text, numeric, integer, jsonb, jsonb) is
  'Stores a run''s moving time and splits, only while the track''s Storage '
  'version and the split axis distance are the ones they were computed from. '
  'False when the run is gone, in progress, or its track or distance changed. Called by the run_motion job. Service '
  'role only; decisions 3123.';

-- Queues the backfill page after p_after (null: the first). The worker walks
-- every run with a track in id order and skips one whose stored figures are
-- current, so starting again from null re-reads no track it has done.
create or replace function public.enqueue_run_motion_backfill(p_after uuid default null)
returns boolean
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  insert into jobs (kind, payload, scheduled_at)
  values (
    'run_motion',
    jsonb_strip_nulls(jsonb_build_object('backfill', true, 'after_run_id', p_after)),
    now() + interval '5 seconds'
  )
  on conflict do nothing;
  return found;
end;
$$;

revoke execute on function public.enqueue_run_motion_backfill(uuid) from public, anon, authenticated;
grant execute on function public.enqueue_run_motion_backfill(uuid) to service_role;

comment on function public.enqueue_run_motion_backfill(uuid) is
  'Queues the next page of the moving time and splits backfill, one queued '
  'page at a time. Started by the ops task, continued by the run_motion job. '
  'Service role only; decisions 3123.';

-- The connector's read (decisions § 3106's shape): the token's own runs, none
-- from a left-out source, and only figures that still describe the run's
-- track and distance. No heart rate is stored, so none can be returned.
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
     and not private.mcp_source_hidden(r.source)
     and m.track_url = r.track_url
     and m.track_version is not distinct from public.runs_track_object_version(r.track_url)
     and m.axis_distance_m is not distinct from private.run_motion_axis_m(r.source, r.distance_m);
$$;

revoke execute on function public.mcp_run_motion(uuid[]) from public, anon, authenticated;
grant execute on function public.mcp_run_motion(uuid[]) to mcp_connector, service_role;

comment on function public.mcp_run_motion(uuid[]) is
  'Moving time and splits of up to 100 of the token''s own runs, current '
  'figures only, no left-out source. Connector only; decisions 3123.';
