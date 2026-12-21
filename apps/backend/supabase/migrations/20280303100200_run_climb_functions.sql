-- runs.elevation_gain_m for every run with a track (issue #1672 A2, decisions
-- § 3107).
--
-- Only imports stored a climb. The run page works a recorded run's out from its
-- track, so the page showed one while the vert challenges, the activities view,
-- the exports, the recap and the weekly totals read null as 0. The phone and
-- the Wear OS app now send the figure with the run. This is the rest: a phone
-- or watch build from before that, and an import whose file states no climb.
-- The track is a gzipped object in Storage, which SQL cannot read, so the job
-- worker computes it by the run page's own rule and writes it through
-- record_run_climb.
--
-- A run whose track has no altitude keeps null, never 0.
--
-- The triggers are the next file. Functions and a comment only here: no lock
-- on `runs` that blocks a reader or a writer.

comment on column public.runs.elevation_gain_m is
  'Total climb in metres, the figure the run page shows. Null means unknown '
  '(no track, or a track with no altitude); 0 is a flat run. Sent by the '
  'clients, or filled from the stored track by the run_climb job.';

-- An older client's upsert names every column and sends null for this one, so
-- a re-save would erase what the server filled. Null over a stored value is
-- kept out while the run still has its track; a run with no track has no other
-- source, so its owner can still clear it.
--
-- A track rewritten in place keeps its path (track_url names one object per
-- run, runs_track_url_path_shape), so the path cannot say whether the climb
-- still describes the bytes. runs_climb_track_rewritten below clears the climb
-- when the object's version changes, and names the run in
-- `threkir.climb_track_rewritten` for that one write so this trigger lets the
-- null through.
create or replace function private.runs_keep_elevation_gain()
returns trigger
language plpgsql
set search_path = pg_catalog
as $$
begin
  if new.elevation_gain_m is null
     and old.elevation_gain_m is not null
     and coalesce(new.track_url, '') <> ''
     and new.track_url is not distinct from old.track_url
     and coalesce(current_setting('threkir.climb_track_rewritten', true), '') <> new.id::text then
    new.elevation_gain_m := old.elevation_gain_m;
  end if;
  return new;
end;
$$;

revoke execute on function private.runs_keep_elevation_gain() from public, anon, authenticated;

-- Auxiliary to the run's save: a failure is a warning, never a refused run.
create or replace function private.runs_enqueue_climb()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  begin
    insert into jobs (kind, payload, scheduled_at)
    values (
      'run_climb',
      jsonb_build_object('run_id', new.id, 'user_id', new.user_id),
      job_scheduled_at_for_user(new.user_id)
    )
    on conflict do nothing;
  exception when others then
    raise warning 'runs_enqueue_climb: run % not queued: % (%)', new.id, sqlerrm, sqlstate;
  end;
  return null;
end;
$$;

revoke execute on function private.runs_enqueue_climb() from public, anon, authenticated;

-- Rewrites declared to keep every altitude sample (see below). Small and
-- short-lived: one row per track a job is about to rewrite, spent by the
-- upload and expired after 15 minutes. No foreign key, so creating it takes no
-- lock on runs; a row for a deleted run is never matched and expires.
create table if not exists private.run_track_same_samples (
  run_id       uuid primary key,
  from_version text not null,
  expires_at   timestamptz not null default now() + interval '15 minutes'
);

revoke all on private.run_track_same_samples from public, anon, authenticated;

comment on table private.run_track_same_samples is
  'A track rewrite declared to keep its altitude samples (the heart-rate '
  'erase), so runs_climb_track_rewritten keeps the climb. One row per run, '
  'spent by the next upload of that track. decisions 3107.';

-- The worker declares, before it uploads, that its rewrite of a run's track
-- from p_from_version changes nothing the climb is read from.
create or replace function public.mark_run_track_same_samples(p_run_id uuid, p_from_version text)
returns void
language sql
security definer
set search_path = public, pg_temp
as $$
  insert into private.run_track_same_samples (run_id, from_version)
  values (p_run_id, p_from_version)
  on conflict (run_id) do update
     set from_version = excluded.from_version,
         expires_at = now() + interval '15 minutes';
$$;

revoke execute on function public.mark_run_track_same_samples(uuid, text) from public, anon, authenticated;
grant execute on function public.mark_run_track_same_samples(uuid, text) to service_role;

comment on function public.mark_run_track_same_samples(uuid, text) is
  'Declares that the next upload of a run''s track, replacing version '
  'p_from_version, keeps every altitude sample, so its climb stands. Called '
  'by the heart-rate erase. Service role only; decisions 3107.';

-- A finished run's track uploaded again (a new Storage version at the same
-- path, or an object created under a path the row already names): the stored
-- climb described other bytes, so it is cleared and the job queued, the way
-- runs_track_object_rewritten (20270719000020) drops the road distance. A
-- client that sends its own figure with the re-save writes it after this, and
-- the job then finds it stored and writes nothing. In-progress runs are left
-- alone: their climb is null and their final write queues the job. The first
-- upload of a new run matches no row and does nothing, which is how an
-- import's stated climb survives its track landing after the row (the web
-- saves the row, uploads, then names the track). Each step is its own
-- exception block, so the upload never fails over it.
create or replace function private.runs_climb_track_rewritten()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_run_id uuid;
  v_run    runs%rowtype;
  v_same   boolean;
begin
  if tg_op = 'UPDATE'
     and new.name is not distinct from old.name
     and coalesce(new.version, new.id::text) is not distinct from coalesce(old.version, old.id::text) then
    return null;
  end if;

  -- The run id comes from the path, by runs_track_object_rewritten's rule
  -- (20270719000020), and the row by its key: runs.track_url has no index, and
  -- this fires on every upload to the bucket.
  v_run_id := substring(new.name from
    '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})\.json\.gz$')::uuid;
  if v_run_id is null then
    return null;
  end if;
  select r.* into v_run
    from runs r
   where r.id = v_run_id
     and r.track_url = new.name;
  if not found or (v_run.metadata -> 'in_progress') = 'true'::jsonb then
    return null;
  end if;

  -- A rewrite its writer declared sample-for-sample the same as the bytes it
  -- replaced (the heart-rate erase, which only drops `bpm`) keeps the climb.
  -- The declaration names the version it starts from, so it cannot cover a
  -- client's upload in between, and is spent either way.
  if tg_op = 'UPDATE' then
    delete from private.run_track_same_samples s
     where s.run_id = v_run.id
    returning s.from_version = coalesce(old.version, old.id::text) and s.expires_at > now()
      into v_same;
    if coalesce(v_same, false) then
      return null;
    end if;
  end if;

  if v_run.elevation_gain_m is not null then
    begin
      perform set_config('threkir.climb_track_rewritten', v_run.id::text, true);
      update runs set elevation_gain_m = null where id = v_run.id;
      perform set_config('threkir.climb_track_rewritten', '', true);
    exception when others then
      perform set_config('threkir.climb_track_rewritten', '', true);
      raise warning 'runs_climb_track_rewritten: run % climb not cleared: % (%)', v_run.id, sqlerrm, sqlstate;
    end;
  end if;

  begin
    insert into jobs (kind, payload, scheduled_at)
    values (
      'run_climb',
      jsonb_build_object('run_id', v_run.id, 'user_id', v_run.user_id),
      job_scheduled_at_for_user(v_run.user_id)
    )
    on conflict do nothing;
  exception when others then
    raise warning 'runs_climb_track_rewritten: run % not queued: % (%)', v_run.id, sqlerrm, sqlstate;
  end;
  return null;
end;
$$;

revoke execute on function private.runs_climb_track_rewritten() from public, anon, authenticated;

-- Fills a null, from the bytes the figure was computed from, and nothing else.
-- The worker reads the track's path and Storage version together
-- (map_match_track_source) before it downloads, and passes the version here:
-- the row is locked, then compared against the version stored now, so a
-- rewrite that landed while the job ran refuses the old bytes' figure, and the
-- job that rewrite queued computes the new one.
-- The runner's vert challenges are then re-checked, as an import's are
-- (20280217130000): the client's own check after the save ran before this
-- figure existed, and the leaderboard sums it at once whether or not the
-- challenge has ended, so the badge follows with no cut-off either. A badge is
-- only ever added, because filling a null cannot lower a sum.
create or replace function public.record_run_climb(
  p_run_id uuid,
  p_track_url text,
  p_track_version text,
  p_climb_m numeric
)
returns boolean
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_user_id    uuid;
  v_started_at timestamptz;
  v_challenge  uuid;
begin
  if p_climb_m is null or p_track_version is null then
    return false;
  end if;

  select r.user_id, r.started_at into v_user_id, v_started_at
    from runs r
   where r.id = p_run_id
     and r.track_url = p_track_url
     and r.elevation_gain_m is null
     for update;
  if not found
     or public.runs_track_object_version(p_track_url) is distinct from p_track_version then
    return false;
  end if;

  update runs set elevation_gain_m = p_climb_m where id = p_run_id;

  for v_challenge in
    select c.id
      from challenge_participants pp
      join challenges c on c.id = pp.challenge_id
     where pp.user_id = v_user_id
       and c.metric = 'vert'
       and c.goal_value is not null
       and v_started_at >= c.starts_at
       and v_started_at < c.ends_at
     order by c.id
  loop
    begin
      perform recompute_challenge_completion(v_challenge, v_user_id);
    exception when others then
      raise warning 'record_run_climb: challenge % not re-checked: % (%)', v_challenge, sqlerrm, sqlstate;
    end;
  end loop;
  return true;
end;
$$;

revoke execute on function public.record_run_climb(uuid, text, text, numeric) from public, anon, authenticated;
grant execute on function public.record_run_climb(uuid, text, text, numeric) to service_role;

comment on function public.record_run_climb(uuid, text, text, numeric) is
  'Stores a run''s climb over a null, only while the track''s Storage version '
  'is the one it was computed from, then re-checks the '
  'runner''s vert challenges. False when there was nothing to fill. Called by '
  'the run_climb job. Service role only; decisions 3107.';

-- Queues the page of the backfill after p_after (null: the first). The worker
-- fills a page of runs with a track and no climb, in id order, then calls this
-- with the last id it read. Starting again from null is safe: a filled run is
-- never read again. Five seconds between pages leaves the queue to live work.
create or replace function public.enqueue_run_climb_backfill(p_after uuid default null)
returns boolean
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  insert into jobs (kind, payload, scheduled_at)
  values (
    'run_climb',
    jsonb_strip_nulls(jsonb_build_object('backfill', true, 'after_run_id', p_after)),
    now() + interval '5 seconds'
  )
  on conflict do nothing;
  return found;
end;
$$;

revoke execute on function public.enqueue_run_climb_backfill(uuid) from public, anon, authenticated;
grant execute on function public.enqueue_run_climb_backfill(uuid) to service_role;

comment on function public.enqueue_run_climb_backfill(uuid) is
  'Queues the next page of the climb backfill, one queued page at a time. '
  'Started by the ops task, continued by the run_climb job. Service role only; '
  'decisions 3107.';
