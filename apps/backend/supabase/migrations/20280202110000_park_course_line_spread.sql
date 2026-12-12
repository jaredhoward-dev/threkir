-- Course line spread, the live read (issue #1588 slice 4, decisions § 2952).
-- Where a station's spread is wide (trees, a canyon), runners on the trail
-- read further from the drawn line than elsewhere, so the run screen's
-- "You're off the course" warning allows that much more there before it
-- speaks. This is the one client read of park_course_line_surveys.
--
-- What leaves the table: station_m and iqr_m only. Never the runner count or
-- the median offset, never a run, a user or a fix. The five-runner floor is
-- the table's own CHECK, so every row this returns already clears it.
--
-- Which rows: the survey of the course's CURRENT line (line_version = md5 of
-- the stored polyline, as the survey files it), at the newest matcher version
-- surveyed for that line. A catalogue load that moves the line therefore
-- stops the old line's spread being read at once, and a matcher bump does
-- not blank a course until its next weekly survey.
--
-- Gate: nothing unless private.feature_flags park_course_line_survey is on,
-- the same switch that lets the survey run. Turning it off after the privacy
-- review stops this use of the data too, not only the next survey.
--
-- Visibility: the course's own select policy (its park is active) and a
-- segment that is still active, so this reads no course a client could not.
--
-- Who: signed-in callers only. The run screen that reads it is always signed
-- in, and keeping it off anon keeps survey data off the logged-out surface.
--
-- Locks: a new function only; no table is touched.

create function public.park_course_line_spread(p_course_id uuid)
returns table (station_m integer, iqr_m numeric)
language sql
stable
security definer
set search_path = ''
as $$
  with course as (
    select pc.id, private.course_line_version(gs.waypoints) as line_version
      from public.park_courses pc
      join public.global_segments gs on gs.id = pc.global_segment_id
      join public.parks p on p.id = pc.park_id
     where pc.id = p_course_id
       and p.is_active
       and gs.is_active
       and private.course_line_survey_enabled()
  ),
  latest as (
    select max(s.matcher_version) as matcher_version
      from public.park_course_line_surveys s
      join course c on c.id = s.park_course_id and s.line_version = c.line_version
  )
  select s.station_m, s.iqr_m
    from public.park_course_line_surveys s
    join course c on c.id = s.park_course_id and s.line_version = c.line_version
    join latest l on l.matcher_version = s.matcher_version
   where s.runners >= 5
   order by s.station_m
   limit 20000;
$$;

revoke execute on function public.park_course_line_spread(uuid) from public, anon;
grant execute on function public.park_course_line_spread(uuid) to authenticated, service_role;

comment on function public.park_course_line_spread(uuid) is
  'Per 10 m station of a park course''s current line: the spread (interquartile range, metres) of runners'' '
  'sideways offsets, from the latest survey of that line. station_m and iqr_m only; every station has five or '
  'more runners. Empty unless private.feature_flags park_course_line_survey is enabled. Read by the run screen '
  'to widen its off-course warning where GPS spreads wide (issue #1588 slice 4). 20280202110000.';
