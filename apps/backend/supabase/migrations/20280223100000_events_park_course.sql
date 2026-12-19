-- An event can name one park course (issue #1627, decisions § 3023,
-- docs/features/park_courses.md § Group runs on a course).
--
-- The course is linked, not copied: the event holds the course's id and
-- nothing of its route, so closures, staging and the permit notice are read
-- from the course whenever the event is shown. `route_id` is left alone.
--
--   * `events.park_course_id`, nullable, `on delete set null`: deleting a
--     course detaches the events that named it and deletes none.
--   * Only a live course can be chosen. Live is: its park is active, its
--     catalogue segment is active, and it is not `closed` (a `seasonal`
--     course is live: it reopens, and a run can be planned for after it
--     does). The trigger checks the value only when it is set or changed, so
--     a course that closes or is staged afterwards keeps its events, and an
--     edit that leaves the link alone is never refused. It runs for every
--     role, the service role and SECURITY DEFINER writers included, so no
--     write path (a club's event, a posted group run's event, a later
--     argument on post_group_run) can name a course that is not live.
--   * The distance is derived at read. `event_distance_m(event)` is the
--     event's own `distance_m` when one was given, else the linked course's
--     length. Nothing is copied into `distance_m`, so a course whose line is
--     redrawn carries its new length to every event that named it, and "no
--     distance given" stays visible in the row.
--
-- Host clubs: the host edits a posted run through its event row, and
-- `events_guard_host_club` freezes only club_id, is_public and the meeting
-- point, so the host can set or clear the course like any organiser and the
-- live check above still applies.
--
-- ── Locks (docs/backend/migration_locks.md) ──
-- ADD COLUMN (nullable, no default) is catalogue-only. The FK is NOT VALID:
-- no scan of events here, a brief SHARE ROW EXCLUSIVE on events and
-- park_courses; 20280223100100 validates it and 20280223100200 builds its
-- index, each alone in its file. CREATE TRIGGER takes SHARE ROW EXCLUSIVE on
-- events for a catalogue change. No rows are written.

alter table public.events add column park_course_id uuid;

alter table public.events
  add constraint events_park_course_id_fkey
  foreign key (park_course_id) references public.park_courses(id) on delete set null
  not valid;

-- events carries column-level SELECT grants (20270408_001); a column added
-- after the lockdown is withheld until granted.
grant select (park_course_id) on public.events to authenticated, anon;

-- SECURITY DEFINER: whether a course is live must not depend on what the
-- writer can read (a staged park's courses are hidden by RLS, and "cannot
-- see it" would otherwise read as "does not exist").
create function private.events_park_course_live()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.park_course_id is null then
    return new;
  end if;
  if tg_op = 'UPDATE' and new.park_course_id is not distinct from old.park_course_id then
    return new;
  end if;
  if not exists (
    select 1
      from public.park_courses pc
      join public.parks p on p.id = pc.park_id
      join public.global_segments gs on gs.id = pc.global_segment_id
     where pc.id = new.park_course_id
       and p.is_active = true
       and gs.is_active = true
       and pc.status <> 'closed'
  ) then
    raise exception 'event_park_course_not_live'
      using errcode = '23514',
            hint = 'Choose a park course that is open to runners.';
  end if;
  return new;
end;
$$;

revoke execute on function private.events_park_course_live() from public, anon, authenticated;

create trigger events_park_course_live
  before insert or update of park_course_id on public.events
  for each row execute function private.events_park_course_live();

create function public.event_distance_m(p_event_id uuid)
returns numeric
language sql
stable
security invoker
set search_path = public
as $$
  select coalesce(
    e.distance_m,
    (select gs.distance_m
       from park_courses pc
       join global_segments gs on gs.id = pc.global_segment_id
      where pc.id = e.park_course_id)
  )
  from events e
  where e.id = p_event_id;
$$;

revoke execute on function public.event_distance_m(uuid) from public;
grant execute on function public.event_distance_m(uuid) to anon, authenticated, service_role;

comment on function public.event_distance_m(uuid) is
  'An event''s distance in metres: its own distance_m when one was given, else the length of the park course it names. Runs as the caller. Decisions § 3023.';
