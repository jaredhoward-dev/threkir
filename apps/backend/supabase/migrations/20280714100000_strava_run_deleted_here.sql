-- A run in Recently deleted does not come back from the linked Strava account
-- under its Strava id (issue #1638, decisions § 3484).
--
-- runs_skip_trashed knows a deleted run by its id or external id. One recorded
-- in the app has neither in common with the Strava activity of the same effort,
-- so the worker or a sync added it again. insert_strava_run now also names the
-- runs in Recently deleted that start within p_tolerance_s, marked deleted, to a
-- caller that asks for them (p_with_deleted). As for a live run, whether one is
-- the same effort is the caller's to say (IsDeletedRun, isDeletedRun), by the
-- rule in fixtures/strava_other_upload_cases.json, which is not repeated here.
--
-- Live and deleted runs are read in one statement under the lock a delete and a
-- restore take, so a run moving between the two is seen in one of them.
--
-- Not named: a run past its 28 days, any while Recently deleted is off for the
-- account, and one that is there because its activity was deleted on Strava. The
-- runner did not delete that one here, and may have uploaded it again.
--
-- A worker released before this passes three arguments and gets the answers it
-- had. A new parameter and a new result column need a drop, so the grants are
-- given again. The body is the one from 20280704100000 otherwise.
--
-- Locks (docs/backend/migration_locks.md): functions only.

create function private.deleted_runs_near(p_user_id uuid, p_started_at timestamptz, p_tolerance_s integer)
returns table (
  id uuid,
  started_at timestamptz,
  distance_m numeric,
  duration_s integer,
  source text
)
language sql
stable
security definer
set search_path = ''
as $$
  select d.item_id, d.item_date,
         (d.content #>> '{runs,0,distance_m}')::numeric,
         (d.content #>> '{runs,0,duration_s}')::integer,
         d.content #>> '{runs,0,source}'
    from public.deleted_items d
   where d.user_id = p_user_id
     and d.item_kind = 'run'
     and d.deleted_at > now() - private.deleted_item_lifetime()
     and d.item_date between p_started_at - pg_catalog.make_interval(secs => p_tolerance_s)
                         and p_started_at + pg_catalog.make_interval(secs => p_tolerance_s)
     and private.feature_flag_on_for('recently_deleted', p_user_id)
     and not exists (
       select 1 from private.followed_strava_activities s
        where s.user_id = d.user_id
          and d.links ->> 'external_id' = 'strava:' || s.activity_id
          and s.erase_after is not null and s.kept_at is null);
$$;

revoke execute on function private.deleted_runs_near(uuid, timestamptz, integer) from public, anon, authenticated;
grant execute on function private.deleted_runs_near(uuid, timestamptz, integer) to service_role;

drop function public.insert_strava_run(jsonb, integer, uuid[]);
create function public.insert_strava_run(
  p_run jsonb,
  p_tolerance_s integer,
  p_seen uuid[] default '{}',
  p_with_deleted boolean default false
)
returns table (
  id uuid,
  inserted boolean,
  started_at timestamptz,
  distance_m numeric,
  duration_s integer,
  source text,
  deleted boolean
)
language plpgsql
volatile
security invoker
set search_path = ''
as $$
declare
  v_run public.runs;
  v_key text;
begin
  if p_tolerance_s is null or p_tolerance_s < 0 then
    raise exception 'p_tolerance_s is required' using errcode = '22023';
  end if;
  -- A column this insert does not name would be dropped without a word.
  select k into v_key from pg_catalog.jsonb_object_keys(p_run) k
   where k not in ('user_id', 'started_at', 'distance_m', 'duration_s', 'source', 'activity_type',
                   'is_public', 'followers_only', 'external_id', 'elevation_gain_m', 'metadata')
   limit 1;
  if found then
    raise exception 'insert_strava_run has no column "%"', v_key using errcode = '22023';
  end if;
  v_run := pg_catalog.jsonb_populate_record(null::public.runs, p_run);
  if v_run.user_id is null or v_run.started_at is null then
    raise exception 'user_id and started_at are required' using errcode = '22023';
  end if;

  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended('mcp_log_manual_run:' || v_run.user_id, 0));
  -- And the one every write to runs takes in runs_lock_owner, so an import a
  -- phone or the web is saving right now is waited for and seen.
  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtext('achievements:' || v_run.user_id::text));

  -- A statement of its own after the lock, so it sees what the last holder
  -- committed.
  return query
    select r.id, false, r.started_at, r.distance_m::numeric, r.duration_s, r.source, false
      from public.runs r
     where r.user_id = v_run.user_id
       and r.started_at between v_run.started_at - pg_catalog.make_interval(secs => p_tolerance_s)
                            and v_run.started_at + pg_catalog.make_interval(secs => p_tolerance_s)
       and r.id <> all (coalesce(p_seen, '{}'::uuid[]))
    union all
    select d.id, false, d.started_at, d.distance_m, d.duration_s, d.source, true
      from private.deleted_runs_near(v_run.user_id, v_run.started_at, p_tolerance_s) d
     where p_with_deleted
       and d.id <> all (coalesce(p_seen, '{}'::uuid[]));
  if found then
    return;
  end if;

  return query
    insert into public.runs as r (
      user_id, started_at, distance_m, duration_s, source, activity_type,
      is_public, followers_only, external_id, elevation_gain_m, metadata
    ) values (
      v_run.user_id, v_run.started_at, v_run.distance_m, v_run.duration_s, v_run.source, v_run.activity_type,
      v_run.is_public, v_run.followers_only, v_run.external_id, v_run.elevation_gain_m, v_run.metadata
    )
    returning r.id, true, r.started_at, r.distance_m::numeric, r.duration_s, r.source, false;
end;
$$;

revoke execute on function public.insert_strava_run(jsonb, integer, uuid[], boolean) from public, anon, authenticated;
grant execute on function public.insert_strava_run(jsonb, integer, uuid[], boolean) to service_role;

comment on function public.insert_strava_run(jsonb, integer, uuid[], boolean) is
  'Inserts a Strava run under the runner''s lock, unless a run the caller has not compared (p_seen) starts within p_tolerance_s; then it returns those runs, with p_with_deleted the ones in Recently deleted too, and inserts nothing. Service role only (decisions § 3439, § 3484).';
