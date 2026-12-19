-- Course times from one occurrence of a group run on a park course
-- (issue #1627, decisions § 3023).
--
-- `event_course_times(event, occurrence)` lists, for each person going to
-- that occurrence, their fastest counted time on the event's course that
-- STARTED inside the occurrence's window. It reads course efforts and writes
-- nothing: these are times from a run, and official placings stay with club
-- races (`event_results`).
--
-- The window is [occurrence - 30 minutes, occurrence + 2 hours) on the
-- effort's start (the moment the runner leaves the course's start box).
-- Thirty minutes before covers an early wave; two hours after covers a late
-- set-off and a second lap group. The photo window (2 h before to 24 h
-- after) would count a solo lap run later the same day as part of the group
-- run. Named once, in the two functions below; only the server applies it.
--
-- Per occurrence: attendance is keyed (event_id, user_id, instance_start),
-- so p_instance selects both who was going and which window, and a series
-- never pools its weeks.
--
-- SECURITY INVOKER, so every rule is the one the page already reads under:
--   * events and event_attendees under the caller's RLS: whoever cannot
--     read the attendee list reads no times (a members-only event, a private
--     club, a shadow-hidden club);
--   * global_segment_efforts under the caller's RLS: the run must be visible
--     to the caller (private.is_run_visible_to) and the segment active;
--   * private.effort_counts_on_boards, the boards' rule: `ok` efforts on a
--     counted on-foot run, for every reader, the runner included;
--   * the block graph, as the boards apply it.
-- park_courses is read under RLS too, so a course whose park was staged
-- after the event named it reads empty until the park is live again; a
-- closed course keeps its times.
--
-- ── Locks (docs/backend/migration_locks.md) ──
-- Functions only: no table lock, no rows written.

create function private.event_course_times_before()
returns interval language sql immutable set search_path = '' as $$ select interval '30 minutes' $$;

create function private.event_course_times_after()
returns interval language sql immutable set search_path = '' as $$ select interval '2 hours' $$;

revoke execute on function private.event_course_times_before() from public;
revoke execute on function private.event_course_times_after() from public;
grant execute on function private.event_course_times_before() to anon, authenticated, service_role;
grant execute on function private.event_course_times_after() to anon, authenticated, service_role;

-- is_blocked_either_way is withheld from anon because it answers for any
-- pair (20261108_001). This answers only for the caller, and "no" for a
-- signed-out one, so an invoker read can apply the block graph for both.
create function private.viewer_blocked_with(p_user_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select (select auth.uid()) is not null
     and public.is_blocked_either_way((select auth.uid()), p_user_id);
$$;

revoke execute on function private.viewer_blocked_with(uuid) from public;
grant execute on function private.viewer_blocked_with(uuid) to anon, authenticated, service_role;

create function public.event_course_times(
  p_event_id uuid,
  p_instance timestamptz,
  p_limit integer default 50
)
returns table (
  user_id uuid,
  run_id uuid,
  effort_id uuid,
  time_seconds integer,
  started_at timestamptz
)
language sql
stable
security invoker
set search_path = public
as $$
  select t.user_id, t.run_id, t.effort_id, t.time_seconds::integer, t.started_at
    from (
      select distinct on (se.user_id)
             se.user_id      as user_id,
             se.run_id       as run_id,
             se.id           as effort_id,
             se.time_seconds as time_seconds,
             se.started_at   as started_at
        from events e
        join park_courses pc on pc.id = e.park_course_id
        join event_attendees a
          on a.event_id = e.id
         and a.instance_start = p_instance
         and a.status = 'going'
        join global_segment_efforts se
          on se.global_segment_id = pc.global_segment_id
         and se.user_id = a.user_id
       where e.id = p_event_id
         and se.started_at >= p_instance - private.event_course_times_before()
         and se.started_at <  p_instance + private.event_course_times_after()
         and private.effort_counts_on_boards(se.run_id, se.state)
         and not private.viewer_blocked_with(se.user_id)
       order by se.user_id, se.time_seconds asc, se.started_at asc
    ) t
   order by t.time_seconds asc, t.started_at asc, t.user_id asc
   limit least(greatest(coalesce(p_limit, 50), 1), 200);
$$;

revoke execute on function public.event_course_times(uuid, timestamptz, integer) from public;
grant execute on function public.event_course_times(uuid, timestamptz, integer) to anon, authenticated, service_role;

comment on function public.event_course_times(uuid, timestamptz, integer) is
  'Course times from one occurrence of an event that names a park course: each going attendee''s fastest counted effort that started in the occurrence''s window, fastest first. Runs as the caller, so the attendee list''s and the run''s visibility both apply. Decisions § 3023.';
