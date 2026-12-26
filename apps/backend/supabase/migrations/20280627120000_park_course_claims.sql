-- A run remembers the park course times its runner added to the board
-- (decisions § 3404).
--
-- Add to board (claim_park_course_effort, 20280225100000) moved an effort from
-- `unclaimed` to `ok` and kept nothing else, so:
--
--   * a re-score that no longer timed the course deleted the effort, and one
--     that timed it again wrote it `unclaimed`: the runner's place was gone
--     and nothing told them;
--   * a claimed time read the same as the time on the course the run chose, so
--     run detail's pending line for the chosen course ended on it;
--   * support could not tell a claimed time from a chosen one.
--
-- 1. public.park_course_claims: one row per run and park course the runner
--    added, with when. It hangs off the run, not the effort, so it outlives a
--    re-score. The effort's `state` stays the one thing the boards read.
-- 2. claim_park_course_effort writes it. Otherwise 20280225100000's body, with
--    the run locked before the effort.
-- 3. record_segment_match writes a new effort `ok` when the run chose the
--    course or its runner added it. Before it deletes an `ok` time on a course
--    the run did not choose, it writes the claim if there is none
--    (claimed_at null): a time added before this file, one from before the
--    chosen-course rule, and one whose run chose the course then and has lost
--    its route or RSVP since keep their place the same way, so nothing is
--    backfilled. The holds on a new `ok` effort run on it as before.
--    Otherwise 20280623100000's body.
-- 4. run_park_course_times returns `added_by_runner`, last: a claimed time on
--    a course whose route the run does not follow. The live course timer that
--    writes metadata.course_timing follows the run's route, so such a time
--    never answers for the course the timer was on.
-- 5. record_park_course_attempts reads each attempt's own `started_at` for the
--    group-run window, as record_segment_match reads each effort's. It used
--    the run's start, so a run started more than 30 minutes before the meeting
--    time kept no attempt although a time on the same run counted. A payload
--    without it (an older segment-match) falls back to the run's start.
--    Otherwise 20280623100000's body.
-- 6. private.run_references() lists the new table, so a run in Recently
--    deleted keeps its claims. Otherwise 20280625100000's body.
--
-- Owner-only: a row says where someone ran. In the Art 20 export beside
-- park_course_attempts; a run, course or account delete cascades.
--
-- Locks (docs/backend/migration_locks.md): a new empty table, whose foreign
-- keys take SHARE ROW EXCLUSIVE on runs, auth.users and park_courses for an
-- instant and scan nothing, and function DDL. run_park_course_times is dropped
-- and created because its row grows; both are in this transaction, so no
-- caller sees it missing. The other functions keep their signatures and so
-- their grants.

create table public.park_course_claims (
  run_id         uuid not null references public.runs(id) on delete cascade,
  park_course_id uuid not null references public.park_courses(id) on delete cascade,
  user_id        uuid not null references auth.users(id) on delete cascade,
  claimed_at     timestamptz,
  primary key (run_id, park_course_id)
);

create index park_course_claims_user_idx on public.park_course_claims (user_id);
create index park_course_claims_course_idx on public.park_course_claims (park_course_id);

comment on table public.park_course_claims is
  'The park courses a run''s time keeps its place on without the run choosing the course. Written by '
  'claim_park_course_effort and record_segment_match; outlives the effort, so a re-score that times the course '
  'again puts it back. Decisions § 3404.';
comment on column public.park_course_claims.claimed_at is
  'When the runner pressed Add to board. Null for a time that was on the board already when a re-score '
  'took it off: added before claims were kept, or chosen then and not now.';

alter table public.park_course_claims enable row level security;

revoke all on table public.park_course_claims from public, anon, authenticated;
grant select on table public.park_course_claims to authenticated;
grant all on table public.park_course_claims to service_role;

create policy "run owner reads their park course claims" on public.park_course_claims
  for select to authenticated
  using (user_id = (select auth.uid()));

create or replace function public.claim_park_course_effort(p_effort_id uuid)
returns text
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_uid uuid := (select auth.uid());
  v_state text;
  v_segment_id uuid;
  v_run_id uuid;
begin
  if v_uid is null then
    raise exception 'claim_park_course_effort: not signed in' using errcode = '42501';
  end if;

  -- The run before the effort, the order a delete of the run and a scoring
  -- pass take them in: the claim's foreign key locks the run as well.
  select e.run_id into v_run_id
    from public.global_segment_efforts e
   where e.id = p_effort_id
     and e.user_id = v_uid;
  perform 1 from public.runs r where r.id = v_run_id for key share;

  select e.state, e.global_segment_id into v_state, v_segment_id
    from public.global_segment_efforts e
   where e.id = p_effort_id
     and e.user_id = v_uid
   for update;
  -- One answer for another runner's effort, a state that is not unclaimed
  -- and an id that does not exist, so the call tells a caller nothing about
  -- an effort that is not theirs.
  if not found or v_state <> 'unclaimed' then
    raise exception 'claim_park_course_effort: no unclaimed effort of yours with that id' using errcode = 'P0002';
  end if;
  -- A closed course's board is frozen: no writer adds a time to it
  -- (20271219001313).
  if private.global_segment_course_closed(v_segment_id) then
    raise exception 'claim_park_course_effort: the course is closed' using errcode = '55000';
  end if;

  update public.global_segment_efforts e
     set state = 'ok'
   where e.id = p_effort_id;

  insert into public.park_course_claims (run_id, park_course_id, user_id, claimed_at)
  select v_run_id, pc.id, v_uid, now()
    from public.park_courses pc
   where pc.global_segment_id = v_segment_id
  on conflict (run_id, park_course_id) do update set claimed_at = excluded.claimed_at;

  perform private.refresh_park_month_notices_for_effort(p_effort_id);

  select e.state into v_state
    from public.global_segment_efforts e
   where e.id = p_effort_id;
  return v_state;
end;
$$;

create or replace function public.record_segment_match(
  p_run_id uuid,
  p_track_version text,
  p_min_lat double precision,
  p_min_lng double precision,
  p_max_lat double precision,
  p_max_lng double precision,
  p_candidates uuid[],
  p_efforts jsonb,
  p_activity_type text default null
)
returns text
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_user_id uuid;
  v_track_url text;
  v_activity_type text;
  v_effort_id uuid;
begin
  if p_efforts is null or jsonb_typeof(p_efforts) <> 'array' then
    raise exception 'record_segment_match: p_efforts must be an array' using errcode = '22023';
  end if;

  select r.user_id, r.track_url, r.activity_type into v_user_id, v_track_url, v_activity_type
    from public.runs r
   where r.id = p_run_id
   for share;
  if not found then
    return 'missing';
  end if;

  if v_track_url is null
     or p_track_version is null
     or public.runs_track_object_version(v_track_url) is distinct from p_track_version then
    return 'stale';
  end if;

  -- The physics check read another type than the run has now.
  if p_activity_type is not null and p_activity_type <> v_activity_type then
    return 'stale';
  end if;

  insert into public.run_track_extents (run_id, track_version, min_lat, min_lng, max_lat, max_lng, scored_at, scored_activity_type)
  values (p_run_id, p_track_version, p_min_lat, p_min_lng, p_max_lat, p_max_lng, now(), p_activity_type)
  on conflict (run_id) do update
     set track_version = excluded.track_version,
         min_lat = excluded.min_lat,
         min_lng = excluded.min_lng,
         max_lat = excluded.max_lat,
         max_lng = excluded.max_lng,
         scored_at = excluded.scored_at,
         scored_activity_type = excluded.scored_activity_type;

  -- An ok time on a course the run does not choose now is on the board because
  -- its runner added it before claims were kept, or because the run chose the
  -- course when it was timed and has lost its route or RSVP since. Either way
  -- it keeps its place, so record that before the row goes.
  insert into public.park_course_claims (run_id, park_course_id, user_id, claimed_at)
  select p_run_id, pc.id, v_user_id, null
    from public.global_segment_efforts e
    join public.park_courses pc on pc.global_segment_id = e.global_segment_id
   where e.run_id = p_run_id
     and e.global_segment_id = any (coalesce(p_candidates, '{}'::uuid[]))
     and not exists (
       select 1 from jsonb_array_elements(p_efforts) m
        where m ->> 'global_segment_id' = e.global_segment_id::text
     )
     and not private.global_segment_course_closed(e.global_segment_id)
     and e.state = 'ok'
     and not private.run_chose_global_segment(p_run_id, e.global_segment_id, e.started_at)
  on conflict (run_id, park_course_id) do nothing;

  delete from public.global_segment_efforts e
   where e.run_id = p_run_id
     and e.global_segment_id = any (coalesce(p_candidates, '{}'::uuid[]))
     and not exists (
       select 1 from jsonb_array_elements(p_efforts) m
        where m ->> 'global_segment_id' = e.global_segment_id::text
     )
     and not private.global_segment_course_closed(e.global_segment_id)
     and (e.state = 'ok' or e.state = 'unclaimed');

  insert into public.global_segment_efforts
    (global_segment_id, run_id, user_id, time_seconds, started_at, matched_by, server_matched_at, state)
  select gs.id, p_run_id, v_user_id, (m ->> 'time_seconds')::numeric, (m ->> 'started_at')::timestamptz,
         coalesce(m ->> 'matched_by', 'zone'), now(),
         case when private.run_chose_global_segment(p_run_id, gs.id, (m ->> 'started_at')::timestamptz)
                or exists (
                  select 1
                    from public.park_course_claims c
                    join public.park_courses pc on pc.id = c.park_course_id
                   where c.run_id = p_run_id
                     and pc.global_segment_id = gs.id
                )
              then 'ok' else 'unclaimed' end
    from jsonb_array_elements(p_efforts) m
    join public.global_segments gs
      on gs.id = (m ->> 'global_segment_id')::uuid
     and gs.is_active = true
   where gs.id = any (coalesce(p_candidates, '{}'::uuid[]))
     and not private.global_segment_course_closed(gs.id)
  on conflict (global_segment_id, run_id) do update
     set time_seconds = excluded.time_seconds,
         started_at = excluded.started_at,
         matched_by = excluded.matched_by,
         server_matched_at = excluded.server_matched_at,
         -- Only ever towards ok: a stored ok, excluded or held effort keeps
         -- its state whatever the run chose.
         state = case when global_segment_efforts.state = 'unclaimed' then excluded.state
                      else global_segment_efforts.state end;

  -- A rewritten run: an ok effort nobody has decided on takes the hold (a
  -- conflicting row keeps its state above, so a hold the review missed would
  -- otherwise publish the rewritten time). A restored effort has a log row.
  if exists (
    select 1 from private.run_track_scored_hash h
     where h.run_id = p_run_id
       and h.rewritten_after_scoring_at is not null
  ) then
    perform set_config('threkir.effort_state_system', 'on', true);
    for v_effort_id in
      select e.id
        from public.global_segment_efforts e
       where e.run_id = p_run_id
         and e.state = 'ok'
         and not exists (
           select 1 from private.segment_effort_state_log l where l.effort_id = e.id
         )
       order by e.id
    loop
      perform private.hold_rewritten_effort(
        v_effort_id,
        'This time is off the board while it is checked, because the run''s track was changed after the time was scored.');
    end loop;
    perform set_config('threkir.effort_state_system', '', true);
  end if;

  return 'recorded';
end;
$$;

create or replace function public.record_park_course_attempts(
  p_run_id uuid,
  p_track_version text,
  p_matcher_version integer,
  p_attempts jsonb,
  p_activity_type text default null
)
returns text
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_user_id uuid;
  v_track_url text;
  v_activity_type text;
begin
  if p_attempts is null or jsonb_typeof(p_attempts) <> 'array' then
    raise exception 'record_park_course_attempts: p_attempts must be an array' using errcode = '22023';
  end if;
  if p_matcher_version is null or p_matcher_version < 1 or p_matcher_version > 32767 then
    raise exception 'record_park_course_attempts: p_matcher_version must be 1..32767' using errcode = '22023';
  end if;

  select r.user_id, r.track_url, r.activity_type into v_user_id, v_track_url, v_activity_type
    from public.runs r
   where r.id = p_run_id
   for share;
  if not found then
    return 'missing';
  end if;

  if v_track_url is null
     or p_track_version is null
     or public.runs_track_object_version(v_track_url) is distinct from p_track_version then
    return 'stale';
  end if;

  if p_activity_type is not null and p_activity_type <> v_activity_type then
    return 'stale';
  end if;

  delete from public.park_course_attempts a where a.run_id = p_run_id;

  insert into public.park_course_attempts
    (run_id, user_id, park_course_id, outcome, progress_m, course_m, missed_checkpoint, checkpoint_count, matcher_version)
  select p_run_id, v_user_id, pc.id, m ->> 'outcome', (m ->> 'progress_m')::integer, (m ->> 'course_m')::integer,
         (m ->> 'missed_checkpoint')::smallint, (m ->> 'checkpoint_count')::smallint, p_matcher_version::smallint
    from jsonb_array_elements(p_attempts) m
    join public.park_courses pc on pc.id = (m ->> 'park_course_id')::uuid
   where private.run_chose_global_segment(p_run_id, pc.global_segment_id, (m ->> 'started_at')::timestamptz)
  on conflict (run_id, park_course_id) do nothing;

  -- Only the row record_segment_match wrote for these same bytes: attempts
  -- recorded with no times pass before them say nothing about the times.
  update public.run_track_extents x
     set courses_scored_at = clock_timestamp()
   where x.run_id = p_run_id
     and x.track_version = p_track_version;

  return 'recorded';
end;
$$;

drop function public.run_park_course_times(uuid);

create function public.run_park_course_times(p_run_id uuid)
returns table (
  effort_id uuid,
  global_segment_id uuid,
  course_name text,
  course_slug text,
  park_name text,
  park_slug text,
  region_code text,
  time_seconds integer,
  started_at timestamptz,
  season integer,
  season_rank integer,
  month integer,
  month_rank integer,
  state text,
  state_reason text,
  counts_on_boards boolean,
  appeal_status text,
  course_short_name text,
  added_by_runner boolean
)
language sql
stable
security invoker
set search_path = public
as $$
  select
    e.id,
    e.global_segment_id,
    gs.name,
    pc.slug,
    pk.name,
    pk.slug,
    pk.region_code,
    round(e.time_seconds)::integer,
    e.started_at,
    s.season,
    (
      select l.ord::integer
      from public.global_segment_leaderboard(e.global_segment_id, null, null, 100, null, s.season)
        with ordinality as l(effort_id, user_id, run_id, time_seconds, started_at, display_name, avatar_url, gender, age, verified, ord)
      where l.effort_id = e.id
    ),
    s.month,
    (
      select l.ord::integer
      from public.global_segment_leaderboard(e.global_segment_id, null, null, 100, null, s.season, s.month)
        with ordinality as l(effort_id, user_id, run_id, time_seconds, started_at, display_name, avatar_url, gender, age, verified, ord)
      where l.effort_id = e.id
    ),
    e.state,
    e.state_reason,
    private.effort_counts_on_boards(e.run_id, e.state),
    case when e.state <> 'ok' then private.segment_effort_appeal_status(e.id) end,
    pc.short_name,
    exists (
      select 1 from public.park_course_claims c
       where c.run_id = e.run_id and c.park_course_id = pc.id
    ) and not exists (
      select 1 from public.runs r
       where r.id = e.run_id and r.route_id = pc.route_id
    )
  from public.global_segment_efforts e
  join public.park_courses pc on pc.global_segment_id = e.global_segment_id
  join public.parks pk on pk.id = pc.park_id
  join public.global_segments gs on gs.id = e.global_segment_id
  cross join lateral (
    select
      extract(year from (e.started_at at time zone pk.timezone))::integer as season,
      extract(month from (e.started_at at time zone pk.timezone))::integer as month
  ) s
  where e.run_id = p_run_id
    and e.user_id = (select auth.uid())
  order by e.started_at, gs.name;
$$;

revoke execute on function public.run_park_course_times(uuid) from public, anon;
grant execute on function public.run_park_course_times(uuid) to authenticated, service_role;

create or replace function private.run_references()
returns table (ord integer, rel text, col text, parent text, treatment text, person text, exported boolean)
language sql
immutable
set search_path = ''
as $$
  values
    (1,  'run_photos', 'run_id', null, 'keep', 'owner_id', true),
    (2,  'run_gear', 'run_id', null, 'keep', null, true),
    (3,  'run_matched_tracks', 'run_id', null, 'keep', null, false),
    (4,  'run_track_extents', 'run_id', null, 'keep', null, false),
    -- After the extents, whose insert writes a hash row of its own.
    (5,  'private.run_track_scored_hash', 'run_id', null, 'keep', null, false),
    (6,  'run_route_coverage', 'run_id', null, 'keep', null, false),
    (7,  'run_motion', 'run_id', null, 'keep', null, true),
    (8,  'private.run_signal_quality', 'run_id', null, 'keep', null, false),
    (9,  'private.run_attestations', 'run_id', null, 'keep', null, false),
    (10, 'private.withheld_run_hr', 'run_id', null, 'keep', null, false),
    (11, 'segment_efforts', 'run_id', null, 'keep', null, true),
    (12, 'global_segment_efforts', 'run_id', null, 'keep', null, true),
    (13, 'private.segment_effort_state_log', 'effort_id', 'global_segment_efforts', 'keep', null, false),
    (14, 'park_course_attempts', 'run_id', null, 'keep', null, true),
    (25, 'park_course_claims', 'run_id', null, 'keep', null, true),
    (15, 'personal_record_improvements', 'run_id', null, 'keep', null, true),
    (16, 'run_kudos', 'run_id', null, 'keep', 'user_id', true),
    (17, 'run_reactions', 'run_id', null, 'keep', 'user_id', true),
    (18, 'run_comments', 'run_id', null, 'keep', 'author_id', true),
    (19, 'run_comment_likes', 'comment_id', 'run_comments', 'keep', 'user_id', true),
    (20, 'run_shares', 'run_id', null, 'keep', 'recipient_id', false),
    -- Good for 48 hours and only while the run is live, which a trashed one is not.
    (52, 'private.run_safety_links', 'run_id', null, 'drop', null, false),
    (22, 'private.plan_workout_link_refusals', 'run_id', null, 'keep', null, false),
    (23, 'fundraisers', 'run_id', null, 'keep', null, true),
    -- The runner's own only. A follower's copy of "finished a run" goes, and
    -- nothing sends it again.
    (24, 'notifications', 'run_id', null, 'keep', 'user_id', true),
    (50, 'notifications', 'comment_id', 'run_comments', 'drop', null, false),
    (51, 'live_run_pings', 'run_id', null, 'drop', null, false),
    (60, 'donations', 'fundraiser_id', 'fundraisers', 'block', null, false),
    (61, 'payment_refunds', 'donation_id', 'donations', 'block', null, false),
    (70, 'plan_workouts', 'completed_run_id', null, 'recalculate', null, false),
    (71, 'event_results', 'run_id', null, 'recalculate', null, false),
    (72, 'personal_records', 'run_id', null, 'recalculate', null, false),
    (80, 'run_deletions', 'run_id', null, 'recalculate', null, false),
    (90, 'notifications', 'activity_id', null, 'stay', null, false),
    (91, 'achievements', 'source_id', null, 'stay', null, false),
    (92, 'reports', 'target_id', null, 'stay', null, false),
    (93, 'private.share_link_daily', 'entity_id', null, 'stay', null, false),
    (94, 'private.held_strava_activities', 'run_id', null, 'stay', null, false),
    (95, 'private.run_track_same_samples', 'run_id', null, 'stay', null, false),
    (96, 'private.health_backlog_drain', 'last_run_id', null, 'stay', null, false),
    (97, 'private.run_file_erasures', 'run_id', null, 'stay', null, false),
    (98, 'private.mcp_logged_runs', 'run_id', null, 'stay', null, false);
$$;
