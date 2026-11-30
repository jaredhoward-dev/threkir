-- The effort state survives a re-score, a restored effort is awarded, and
-- course closure counts only ok efforts (issue #1455, decisions § 2626;
-- follow-up to 20280108154723).
--
-- 1. record_segment_match (live body 20271219001313) deleted every effort of
--    the run on a candidate the new pass no longer matched, whatever its
--    state. An operator re-score (private.requeue_catalogue_effort_rescore)
--    or a track rewrite then removed an excluded or under-review row, and a
--    later pass that matched again inserted it as `ok`, laundering the
--    decision. The delete now removes only `ok` rows. Its upsert already set
--    only the timing columns on conflict, so a re-match of a run and course
--    that holds a non-ok row keeps that row and its state (with the new
--    times); that is unchanged. Body otherwise byte-identical.
--
-- 2. Awards: the park badge and park_courses challenge awarders
--    (award_achievements_for_user, recompute_challenge_completion) only ever
--    add, by design (20270719000002: awards are durable), so excluding an
--    effort cannot take a badge, a challenge completion or a sent month
--    notice back here; the live boards drop it at once because they read
--    private.effort_counts_on_boards. Revoking is recorded in § 2626 as a
--    requirement on the admin exclude path. What a trigger CAN do honestly is
--    the other direction: an effort restored to `ok` was never awarded (it
--    was not `ok` when its insert trigger ran, or the readers ignored it), so
--    global_segment_efforts_award_restored re-runs the insert path's own
--    private.award_park_course_achievements for its owner. Row-level, because
--    Postgres refuses transition tables on a trigger with a column list, and
--    a state change is a rare service-role write.
--
-- 3. private.close_park_courses_failing_runs (live body 20280107001432)
--    counted an excluded or held effort as a run that made it round the
--    course. Its effort branch now reads only `ok` rows. Body otherwise
--    byte-identical.
--
-- ── Online safety (docs/backend/migration_locks.md) ──
-- Function DDL, plus CREATE TRIGGER (SHARE ROW EXCLUSIVE on
-- global_segment_efforts for an instant, no scan). Signatures unchanged, so
-- `create or replace` keeps every grant.

-- ─── 1. record_segment_match ──────────────────────────────────────────────

create or replace function public.record_segment_match(
  p_run_id uuid,
  p_track_version text,
  p_min_lat double precision,
  p_min_lng double precision,
  p_max_lat double precision,
  p_max_lng double precision,
  p_candidates uuid[],
  p_efforts jsonb
)
returns text
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_user_id uuid;
  v_track_url text;
begin
  if p_efforts is null or jsonb_typeof(p_efforts) <> 'array' then
    raise exception 'record_segment_match: p_efforts must be an array' using errcode = '22023';
  end if;

  select r.user_id, r.track_url into v_user_id, v_track_url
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

  insert into public.run_track_extents (run_id, track_version, min_lat, min_lng, max_lat, max_lng, scored_at)
  values (p_run_id, p_track_version, p_min_lat, p_min_lng, p_max_lat, p_max_lng, now())
  on conflict (run_id) do update
     set track_version = excluded.track_version,
         min_lat = excluded.min_lat,
         min_lng = excluded.min_lng,
         max_lat = excluded.max_lat,
         max_lng = excluded.max_lng,
         scored_at = excluded.scored_at;

  delete from public.global_segment_efforts e
   where e.run_id = p_run_id
     and e.global_segment_id = any (coalesce(p_candidates, '{}'::uuid[]))
     and not exists (
       select 1 from jsonb_array_elements(p_efforts) m
        where m ->> 'global_segment_id' = e.global_segment_id::text
     )
     and not private.global_segment_course_closed(e.global_segment_id)
     and e.state = 'ok';

  insert into public.global_segment_efforts
    (global_segment_id, run_id, user_id, time_seconds, started_at, matched_by)
  select gs.id, p_run_id, v_user_id, (m ->> 'time_seconds')::numeric, (m ->> 'started_at')::timestamptz,
         coalesce(m ->> 'matched_by', 'zone')
    from jsonb_array_elements(p_efforts) m
    join public.global_segments gs
      on gs.id = (m ->> 'global_segment_id')::uuid
     and gs.is_active = true
   where gs.id = any (coalesce(p_candidates, '{}'::uuid[]))
     and not private.global_segment_course_closed(gs.id)
  on conflict (global_segment_id, run_id) do update
     set time_seconds = excluded.time_seconds,
         started_at = excluded.started_at,
         matched_by = excluded.matched_by;

  return 'recorded';
end;
$$;
-- ─── 2. an effort restored to ok is awarded ───────────────────────────────

create or replace function private.trigger_award_park_course_effort_restored()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if exists (select 1 from park_courses pc where pc.global_segment_id = new.global_segment_id) then
    perform private.award_park_course_achievements(new.user_id);
  end if;
  return null;
end;
$$;

create trigger global_segment_efforts_award_restored
  after update of state on public.global_segment_efforts
  for each row
  when (new.state = 'ok' and old.state is distinct from 'ok')
  execute function private.trigger_award_park_course_effort_restored();

-- ─── 3. course closure counts only ok efforts ─────────────────────────────

create or replace function private.close_park_courses_failing_runs(
  p_dry_run boolean default false,
  p_now timestamptz default now()
)
returns table (
  park_course_id    uuid,
  course_slug       text,
  outcome           text,
  missed_checkpoint smallint,
  progress_band     smallint,
  tries             integer,
  signature_tries   integer,
  signature_runners integer,
  note              text,
  closed            boolean
)
language plpgsql
security definer
set search_path = public, private, pg_temp
as $$
declare
  -- The evidence is the course's own recent runs. 90 days is a season: long
  -- enough for a quiet course to gather ten runs, short enough that a fault
  -- fixed since (a trail reopened, a reroute) is not judged on old runs.
  c_window constant interval := interval '90 days';
  -- At most the newest 50 runs, so a busy course is judged on how it runs
  -- now rather than diluted by months of good runs before a fault appeared.
  c_max_tries constant integer := 50;
  -- Fewer than 10 runs is too few to tell a course fault from bad luck.
  c_min_tries constant integer := 10;
  -- One failure accounts for at least half of the runs. Below half, most
  -- runners get round, so the course works for most people.
  c_min_share constant numeric := 0.5;
  -- At least 5 different runners share that failure, so one person (or one
  -- small group) repeating the same mistake cannot close a course.
  c_min_runners constant integer := 5;
  c_prefix constant text := 'Closed automatically: ';
  c_suffix constant text := ' We are checking the course.';
  v_enabled boolean;
  v_course record;
  v_since timestamptz;
  v_top record;
  v_note text;
begin
  v_enabled := coalesce(
    (select f.enabled from private.feature_flags f where f.name = 'park_course_attempt_closures'),
    false
  );
  if not p_dry_run and not v_enabled then
    return;
  end if;

  for v_course in
    select pc.id, pc.slug, pc.global_segment_id
      from park_courses pc
      join parks p on p.id = pc.park_id and p.is_active
     where pc.status = 'open'
     order by pc.id
  loop
    if not p_dry_run then
      -- admin_set_park_course_status takes the same row lock, so an admin's
      -- close or reopen and this one serialise, and the evidence below is
      -- read after any action that landed first.
      perform 1 from park_courses pc where pc.id = v_course.id and pc.status = 'open' for update;
      if not found then
        continue;
      end if;
    end if;

    -- A status action (an admin's reopen above all) resets the evidence:
    -- only runs after it count. A run is placed by when it was run, not by
    -- when its row was written, because a re-score (a matcher change's
    -- backfill) rewrites the attempt rows and would otherwise bring runs
    -- from before a reopen back as new.
    v_since := greatest(
      p_now - c_window,
      (select max(a.created_at) from park_course_status_actions a where a.park_course_id = v_course.id)
    );

    -- Efforts carry no matcher version, so every attempt counts whatever
    -- version wrote it. stopped_short and gps_gap are the runner's or the
    -- device's, not the course's: they stay in the count of runs but are
    -- never a failure that closes a course.
    select g.outcome, g.missed_checkpoint, g.progress_band, g.n, g.runners, g.total
      into v_top
      from (
        with recent as (
          select t.user_id, t.outcome, t.missed_checkpoint, t.progress_band
            from (
              select e.user_id, e.run_id, e.started_at as ran_at,
                     null::text as outcome, null::smallint as missed_checkpoint, null::smallint as progress_band
                from global_segment_efforts e
               where e.global_segment_id = v_course.global_segment_id
                 and e.state = 'ok'
                 and e.started_at > v_since
                 and e.started_at <= p_now
              union all
              select a.user_id, a.run_id, r.started_at,
                     case when a.outcome in ('wrong_direction', 'skipped_checkpoint', 'off_course') then a.outcome end,
                     case when a.outcome = 'skipped_checkpoint' then a.missed_checkpoint end,
                     case when a.outcome = 'off_course'
                          then least(9, (10 * a.progress_m) / a.course_m)::smallint end
                from park_course_attempts a
                join runs r on r.id = a.run_id
               where a.park_course_id = v_course.id
                 and r.started_at > v_since
                 and r.started_at <= p_now
            ) t
           order by t.ran_at desc, t.run_id desc
           limit c_max_tries
        )
        select s.outcome, s.missed_checkpoint, s.progress_band,
               count(*)::integer as n,
               count(distinct s.user_id)::integer as runners,
               (select count(*)::integer from recent) as total
          from recent s
         where s.outcome is not null
         group by s.outcome, s.missed_checkpoint, s.progress_band
         order by n desc, runners desc, s.outcome, s.missed_checkpoint, s.progress_band
         limit 1
      ) g;

    if not found or v_top.total < c_min_tries
       or v_top.n < c_min_share * v_top.total
       or v_top.runners < c_min_runners then
      continue;
    end if;

    v_note := c_prefix || case v_top.outcome
      when 'skipped_checkpoint' then
        'most recent runs on this course missed checkpoint ' || v_top.missed_checkpoint || '.'
      when 'wrong_direction' then
        'most recent runs on this course went the opposite way round to it.'
      else
        'most recent runs on this course left it between ' || (v_top.progress_band * 10) || '% and '
          || (v_top.progress_band * 10 + 10) || '% of the way along.'
    end || c_suffix;

    park_course_id := v_course.id;
    course_slug := v_course.slug;
    outcome := v_top.outcome;
    missed_checkpoint := v_top.missed_checkpoint;
    progress_band := v_top.progress_band;
    tries := v_top.total;
    signature_tries := v_top.n;
    signature_runners := v_top.runners;
    note := v_note;
    closed := not p_dry_run;

    if not p_dry_run then
      update park_courses pc
         set status = 'closed', status_note = v_note, status_checked_at = now()
       where pc.id = v_course.id;

      insert into park_course_status_actions
        (park_course_id, course_slug, actor_id, action, status_before, note, reports_resolved)
      values (v_course.id, v_course.slug, null, 'close', 'open', v_note, 0);

      -- The admin queue lists a course by its pending reports, so the
      -- closure files one, reported by nobody, for the admin to reopen from.
      insert into reports (reporter_id, target_kind, target_id, reason, notes, signed_out)
      values (null, 'park_course', v_course.id, 'other', v_note, false);

      insert into notifications (user_id, actor_id, kind)
      select a.user_id, null, 'park_course_report' from app_admins a;
    end if;

    return next;
  end loop;
end;
$$;
