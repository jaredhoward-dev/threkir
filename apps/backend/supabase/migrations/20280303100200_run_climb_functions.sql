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
create or replace function private.runs_keep_elevation_gain()
returns trigger
language plpgsql
set search_path = pg_catalog
as $$
begin
  if new.elevation_gain_m is null
     and old.elevation_gain_m is not null
     and coalesce(new.track_url, '') <> ''
     and new.track_url is not distinct from old.track_url then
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

-- Fills a null, on the track the figure was computed from, and nothing else.
-- The runner's vert challenges are then re-checked, as an import's are
-- (20280217130000): the client's own check after the save ran before this
-- figure existed, and the leaderboard sums it at once whether or not the
-- challenge has ended, so the badge follows with no cut-off either. A badge is
-- only ever added, because filling a null cannot lower a sum.
create or replace function public.record_run_climb(
  p_run_id uuid,
  p_track_url text,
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
  if p_climb_m is null then
    return false;
  end if;

  update runs r
     set elevation_gain_m = p_climb_m
   where r.id = p_run_id
     and r.track_url = p_track_url
     and r.elevation_gain_m is null
  returning r.user_id, r.started_at into v_user_id, v_started_at;
  if not found then
    return false;
  end if;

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

revoke execute on function public.record_run_climb(uuid, text, numeric) from public, anon, authenticated;
grant execute on function public.record_run_climb(uuid, text, numeric) to service_role;

comment on function public.record_run_climb(uuid, text, numeric) is
  'Stores a run''s climb over a null on the same track, then re-checks the '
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
