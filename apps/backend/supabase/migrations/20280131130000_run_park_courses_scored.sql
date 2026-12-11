-- A server-written "this run has been scored against park courses" fact, for
-- the owner's run detail (issue #1584).
--
-- Run detail tells the owner a park course time is "not ready yet" until the
-- run is scored. The phone had no way to know the server's pass had run, so
-- it stopped saying so 24 hours after the run ended. This gives it the fact.
--
--   1. `run_track_extents.courses_scored_at`: when the pass that scored the
--      stored bytes finished its last course write. record_segment_match
--      already stamps `scored_at` when the times commit; the attempts (why a
--      run got no time) commit after, in record_park_course_attempts, which
--      now stamps this column for the same bytes. A reader that went by
--      `scored_at` alone could see "scored, no time, no attempt" in the gap
--      between the two commits and drop the line before the attempt card
--      exists.
--   2. `run_park_courses_scored(run)`: the owner's read. True when the row is
--      for the bytes stored now and either the attempts write has landed
--      since the times were scored, or the times were scored more than five
--      minutes ago. The second arm is for a pass whose attempts write failed
--      (the function logs it and still counts the pass, so the times are
--      never lost to it) and for every run scored before this column existed.
--      A track rewritten since the pass reads false until it is scored again.
--
-- The table stays service-role only (it holds the track's extent); the read
-- is SECURITY DEFINER, answers one boolean, and only for the caller's own run.
-- No client can write the column: no client role holds a grant on the table,
-- and record_park_course_attempts is service-role only.
--
-- Locks: ADD COLUMN of a nullable column with no default is a catalogue-only
-- change (no rewrite, no scan) under a brief ACCESS EXCLUSIVE on
-- run_track_extents, which only the scoring pass and the backfill batch read.
-- CREATE OR REPLACE FUNCTION takes no table lock. The apply script's 5 s
-- lock_timeout covers the ALTER.
set search_path = public, extensions;

alter table public.run_track_extents
  add column if not exists courses_scored_at timestamptz;

comment on column public.run_track_extents.courses_scored_at is
  'When record_park_course_attempts last recorded this run''s park course attempts for track_version: the end of '
  'the pass that scored the run against park courses. Null for a run scored before 20280131130000 or whose '
  'attempts write failed. Read through run_park_courses_scored.';

-- 20280106001446's body, plus the stamp.
create or replace function public.record_park_course_attempts(
  p_run_id uuid,
  p_track_version text,
  p_matcher_version integer,
  p_attempts jsonb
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
  if p_attempts is null or jsonb_typeof(p_attempts) <> 'array' then
    raise exception 'record_park_course_attempts: p_attempts must be an array' using errcode = '22023';
  end if;
  if p_matcher_version is null or p_matcher_version < 1 or p_matcher_version > 32767 then
    raise exception 'record_park_course_attempts: p_matcher_version must be 1..32767' using errcode = '22023';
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

  delete from public.park_course_attempts a where a.run_id = p_run_id;

  insert into public.park_course_attempts
    (run_id, user_id, park_course_id, outcome, progress_m, course_m, missed_checkpoint, checkpoint_count, matcher_version)
  select p_run_id, v_user_id, pc.id, m ->> 'outcome', (m ->> 'progress_m')::integer, (m ->> 'course_m')::integer,
         (m ->> 'missed_checkpoint')::smallint, (m ->> 'checkpoint_count')::smallint, p_matcher_version::smallint
    from jsonb_array_elements(p_attempts) m
    join public.park_courses pc on pc.id = (m ->> 'park_course_id')::uuid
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

revoke execute on function public.record_park_course_attempts(uuid, text, integer, jsonb)
  from public, anon, authenticated;
grant execute on function public.record_park_course_attempts(uuid, text, integer, jsonb)
  to service_role;

create or replace function public.run_park_courses_scored(p_run_id uuid)
returns boolean
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  select exists (
    select 1
      from public.runs r
      join public.run_track_extents x on x.run_id = r.id
     where r.id = p_run_id
       and r.user_id = (select auth.uid())
       and r.track_url is not null
       and x.track_version = public.runs_track_object_version(r.track_url)
       and (x.courses_scored_at >= x.scored_at
            or x.scored_at <= now() - interval '5 minutes')
  );
$$;

comment on function public.run_park_courses_scored(uuid) is
  'Whether the server has scored the caller''s own run against park courses for the track stored now (times and '
  'attempts both written, or times written over five minutes ago). False for anyone else''s run. 20280131130000.';

revoke execute on function public.run_park_courses_scored(uuid) from public, anon;
grant execute on function public.run_park_courses_scored(uuid) to authenticated, service_role;
