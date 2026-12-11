-- Course line survey, the measuring half (issue #1588 slice 1, decisions
-- § 2925). A course line is built from OpenStreetMap ways and can sit metres
-- off the ground. The runs people record on a course show where: the worker
-- walks the line in 10 m stations and, per station, records how many distinct
-- runners passed, the median sideways offset of their tracks and its spread.
-- A person reads the result and decides; nothing here changes a course.
--
-- What this file adds:
--   * the gate `park_course_line_survey` in private.feature_flags, OFF. With
--     it off nothing is enqueued, the source returns null and the write
--     stores nothing, so a job queued by hand still surveys nothing. Turning
--     it on waits on the privacy review (a new use of members' public
--     tracks); the switch is apps/backend/ops/prod_config.json.
--   * `park_course_line_surveys`: aggregates only. No run id, no user id, no
--     fix. No client role holds a grant or a policy on it.
--   * the five-runner floor as a CHECK, so a row under it cannot exist
--     whatever wrote it; the write function also drops such a station rather
--     than failing the whole survey on it.
--   * `course_line_survey_source` and `record_course_line_survey`, the two
--     calls the Go worker makes, service role only.
--   * job kind `course_line_survey` (payload `{course_id}`), the per-course
--     enqueue and the weekly sweep.
--
-- Source runs: only an effort that counts on a board (`state = 'ok'`, on
-- foot, recorded rather than imported) whose run its owner made public, one run per runner (their most
-- recent), so one keen runner cannot move a line. The worker cuts the owner's
-- privacy zones out of the track before measuring, as clip-public-track does.
--
-- Versions: `matcher_version` is the smallint park_course_attempts stores
-- (private.segment_matcher_version()). No line version existed, so
-- `line_version` is the md5 of the stored polyline: it changes exactly when a
-- catalogue load changes the line, and an old line's survey stays readable
-- under its own version instead of being mistaken for the new line's.
--
-- Locks (docs/backend/migration_locks.md): the only strong lock is the
-- jobs_kind_chk widen, `drop` + `add ... not valid` with no same-file
-- validate, as 20271227100007 (decisions § 1148). The dedupe index on jobs is
-- built alone by 20280131120100 and the trigger on global_segment_efforts is
-- 20280131120200, so no file holds jobs and another populated table at once.
-- The new table is empty; the flag row is one insert into a tiny table.

-- ─── 1. the gate ──────────────────────────────────────────────────────────

insert into private.feature_flags (name, enabled)
values ('park_course_line_survey', false)
on conflict (name) do nothing;

create function private.course_line_survey_enabled()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(
    (select f.enabled from private.feature_flags f where f.name = 'park_course_line_survey'),
    false
  );
$$;

revoke execute on function private.course_line_survey_enabled() from public, anon, authenticated;

create function private.course_line_version(p_waypoints jsonb)
returns text
language sql
immutable
set search_path = ''
as $$ select md5(p_waypoints::text) $$;

revoke execute on function private.course_line_version(jsonb) from public, anon, authenticated;

comment on function private.course_line_version(jsonb) is
  'The line version a course line survey is filed under: md5 of the stored polyline, so it changes when a '
  'catalogue load changes the line (issue #1588).';

-- ─── 2. the table ─────────────────────────────────────────────────────────

create table public.park_course_line_surveys (
  park_course_id   uuid not null references public.park_courses(id) on delete cascade,
  matcher_version  smallint not null
                     constraint park_course_line_surveys_matcher_version_check check (matcher_version > 0),
  line_version     text not null
                     constraint park_course_line_surveys_line_version_len_chk check (length(line_version) between 1 and 64),
  station_m        integer not null
                     constraint park_course_line_surveys_station_check check (station_m >= 0),
  runners          integer not null
                     constraint park_course_line_surveys_runner_floor_check check (runners >= 5),
  median_offset_m  numeric not null
                     constraint park_course_line_surveys_offset_check check (median_offset_m between -1000 and 1000),
  iqr_m            numeric not null
                     constraint park_course_line_surveys_iqr_check check (iqr_m >= 0 and iqr_m <= 2000),
  surveyed_at      timestamptz not null default now(),
  primary key (park_course_id, matcher_version, line_version, station_m)
);

comment on table public.park_course_line_surveys is
  'Per 10 m station of a park course line: how many distinct runners'' public runs passed it, the median sideways '
  'offset of their tracks (signed metres, left or right of the direction of travel) and its interquartile range. '
  'Aggregates only, never a run, a user or a fix; no station under five runners. Written by '
  'record_course_line_survey; no client role reads it (issue #1588). 20280131120000.';

alter table public.park_course_line_surveys enable row level security;

revoke all on table public.park_course_line_surveys from public, anon, authenticated;
grant all on table public.park_course_line_surveys to service_role;

-- ─── 3. the source ────────────────────────────────────────────────────────

-- At most 500 runners, the most recent first: one job reads a bounded number
-- of tracks, and a median over 500 runners does not move with the 501st.
create function public.course_line_survey_source(p_course_id uuid)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select jsonb_build_object(
           'course_id', pc.id,
           'global_segment_id', gs.id,
           'matcher_version', private.segment_matcher_version(),
           'line_version', private.course_line_version(gs.waypoints),
           'laps', coalesce(pc.laps, 1),
           'distance_m', gs.distance_m,
           'waypoints', gs.waypoints,
           'runs', coalesce(
             (select jsonb_agg(
                       jsonb_build_object(
                         'run_id', x.run_id,
                         'user_id', x.user_id,
                         'track_url', x.track_url,
                         'started_at', x.started_at)
                       order by x.started_at desc, x.run_id)
                from (
                  select l.run_id, l.user_id, l.track_url, l.started_at
                    from (
                      select distinct on (e.user_id)
                             e.run_id, e.user_id, r.track_url, e.started_at
                        from public.global_segment_efforts e
                        join public.runs r on r.id = e.run_id
                       where e.global_segment_id = gs.id
                         and private.effort_counts_on_boards(e.run_id, e.state)
                         and r.is_public is true
                         and r.track_url is not null
                         and r.track_url <> ''
                       order by e.user_id, e.started_at desc, e.run_id
                    ) l
                   order by l.started_at desc, l.run_id
                   limit 500
                ) x),
             jsonb_build_array())
         )
    from public.park_courses pc
    join public.global_segments gs on gs.id = pc.global_segment_id
   where pc.id = p_course_id
     and gs.is_active
     and private.course_line_survey_enabled();
$$;

revoke execute on function public.course_line_survey_source(uuid) from public, anon, authenticated;
grant execute on function public.course_line_survey_source(uuid) to service_role;

comment on function public.course_line_survey_source(uuid) is
  'What the course_line_survey job reads for one park course: the line, its matcher and line version, and per '
  'distinct runner their most recent board-counted effort whose run is public (run id, user id, track path), at '
  'most 500. Never a private run. Null unless private.feature_flags park_course_line_survey is enabled. Service '
  'role only; issue #1588.';

-- ─── 4. the write ─────────────────────────────────────────────────────────

create function public.record_course_line_survey(
  p_course_id       uuid,
  p_matcher_version integer,
  p_line_version    text,
  p_stations        jsonb
)
returns integer
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_rows integer;
begin
  if p_course_id is null then
    raise exception 'record_course_line_survey: p_course_id is required' using errcode = '22023';
  end if;
  if p_matcher_version is null or p_matcher_version < 1 or p_matcher_version > 32767 then
    raise exception 'record_course_line_survey: p_matcher_version must be 1..32767' using errcode = '22023';
  end if;
  if p_line_version is null or length(p_line_version) not between 1 and 64 then
    raise exception 'record_course_line_survey: p_line_version must be 1..64 characters' using errcode = '22023';
  end if;
  if p_stations is null or jsonb_typeof(p_stations) <> 'array' then
    raise exception 'record_course_line_survey: p_stations must be a JSON array' using errcode = '22023';
  end if;
  if jsonb_array_length(p_stations) > 20000 then
    raise exception 'record_course_line_survey: at most 20000 stations' using errcode = '22023';
  end if;
  if exists (
    select 1 from jsonb_array_elements(p_stations) s
     where jsonb_typeof(s) <> 'object'
        or jsonb_typeof(s -> 'station_m') is distinct from 'number'
        or jsonb_typeof(s -> 'runners') is distinct from 'number'
  ) then
    raise exception 'record_course_line_survey: every station needs a numeric station_m and runners' using errcode = '22023';
  end if;
  if (select count(*) <> count(distinct (s ->> 'station_m')::numeric) from jsonb_array_elements(p_stations) s) then
    raise exception 'record_course_line_survey: station_m repeats' using errcode = '22023';
  end if;

  if not private.course_line_survey_enabled() then
    return 0;
  end if;

  if not exists (select 1 from public.park_courses pc where pc.id = p_course_id) then
    raise exception 'record_course_line_survey: no such course' using errcode = '23503';
  end if;

  perform pg_advisory_xact_lock(hashtextextended('course_line_survey:' || p_course_id::text, 0));

  delete from public.park_course_line_surveys t
   where t.park_course_id = p_course_id
     and t.matcher_version = p_matcher_version::smallint
     and t.line_version = p_line_version;

  insert into public.park_course_line_surveys
    (park_course_id, matcher_version, line_version, station_m, runners, median_offset_m, iqr_m, surveyed_at)
  select p_course_id, p_matcher_version::smallint, p_line_version,
         (s ->> 'station_m')::integer, (s ->> 'runners')::integer,
         (s ->> 'median_offset_m')::numeric, (s ->> 'iqr_m')::numeric, now()
    from jsonb_array_elements(p_stations) s
   where (s ->> 'runners')::integer >= 5
     and jsonb_typeof(s -> 'median_offset_m') = 'number'
     and jsonb_typeof(s -> 'iqr_m') = 'number';

  get diagnostics v_rows = row_count;
  return v_rows;
end;
$$;

revoke execute on function public.record_course_line_survey(uuid, integer, text, jsonb) from public, anon, authenticated;
grant execute on function public.record_course_line_survey(uuid, integer, text, jsonb) to service_role;

comment on function public.record_course_line_survey(uuid, integer, text, jsonb) is
  'Replaces one park course''s line survey for a (matcher version, line version) pair with the given stations '
  '({station_m, runners, median_offset_m, iqr_m}). A station under five runners, or with no offset or spread, is '
  'dropped. Returns the rows written; 0 and no write unless private.feature_flags park_course_line_survey is '
  'enabled. Service role only; issue #1588.';

-- ─── 5. jobs_kind_chk ─────────────────────────────────────────────────────

alter table public.jobs
  drop constraint jobs_kind_chk;
alter table public.jobs
  add constraint jobs_kind_chk
  check (
    kind in (
      'map_match', 'token_refresh', 'strava_event', 'photo_process',
      'notification_email', 'lifecycle_email', 'safety_email', 'web_push',
      'weekly_digest', 'native_push', 'lifecycle_drip', 'route_photo_process',
      'club_photo_process', 'safety_sms', 'data_export', 'export_blob_reap',
      'distance_recompute', 'security_email', 'route_photo_orphan_sweep',
      'segment_match', 'club_verification_email', 'dm_image_process',
      'dm_image_orphan_sweep', 'duration_repair', 'health_hr_erase',
      'course_line_survey'
    )
  )
  not valid;

-- ─── 6. enqueue ───────────────────────────────────────────────────────────

-- One course, or every open one when p_course_id is null. A course is queued
-- only once five distinct runners have a qualifying public effort on it: under
-- that no station can reach the floor, so the job would read tracks to write
-- nothing. `on conflict do nothing` meets jobs_dedupe_course_line_survey
-- (20280131120100): one QUEUED job per course, so a burst of efforts on a
-- course is one survey, and an effort landing while a survey runs still gets
-- the next one.
create function private.enqueue_course_line_survey(p_course_id uuid default null)
returns integer
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_rows integer;
begin
  if not private.course_line_survey_enabled() then
    return 0;
  end if;

  -- One course from a new effort waits an hour, so a busy morning on a
  -- course is one survey of it rather than one per finisher.
  insert into public.jobs (kind, payload, max_attempts, scheduled_at)
  select 'course_line_survey', jsonb_build_object('course_id', pc.id), 3,
         case when p_course_id is null then now() else now() + interval '1 hour' end
    from public.park_courses pc
    join public.global_segments gs on gs.id = pc.global_segment_id
   where gs.is_active
     and case when p_course_id is null then pc.status = 'open' else pc.id = p_course_id end
     and (
       select count(*) from (
         select distinct e.user_id
           from public.global_segment_efforts e
           join public.runs r on r.id = e.run_id
          where e.global_segment_id = gs.id
            and private.effort_counts_on_boards(e.run_id, e.state)
            and r.is_public is true
            and r.track_url is not null
            and r.track_url <> ''
          limit 5
       ) d
     ) >= 5
   order by pc.id
  on conflict do nothing;

  get diagnostics v_rows = row_count;
  return v_rows;
end;
$$;

revoke execute on function private.enqueue_course_line_survey(uuid) from public, anon, authenticated;

create function public.enqueue_course_line_surveys()
returns integer
language sql
volatile
security definer
set search_path = ''
as $$ select private.enqueue_course_line_survey(null) $$;

revoke execute on function public.enqueue_course_line_surveys() from public, anon, authenticated;
grant execute on function public.enqueue_course_line_surveys() to service_role;

comment on function public.enqueue_course_line_surveys() is
  'Queues one course_line_survey job per open park course that has five or more distinct runners with a public '
  'board-counted effort, when private.feature_flags park_course_line_survey is enabled; returns the jobs queued. '
  'Scheduled weekly by pg_cron enqueue-course-line-surveys; service_role may call it by hand. Issue #1588.';

-- ─── 7. schedule ──────────────────────────────────────────────────────────

-- Weekly, Monday 05:17 UTC, after a weekend's runs. Safe to schedule before
-- the sign-off: the function queues nothing while the gate is off.
select cron.schedule(
  'enqueue-course-line-surveys',
  '17 5 * * 1',
  $$select public.enqueue_course_line_surveys()$$
);
