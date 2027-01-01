-- A class or social event asks no course of an RSVP (#1767).
--
-- An event keeps its event_courses rows when its type changes, so a race with
-- several courses that becomes a class still has them, and
-- event_attendees_course_guard refused every new going / waitlisted RSVP
-- with event_course_required, on a page that shows no course to pick. The
-- guard now asks only on an athletic event (run / cycle), the same rule the
-- pages use to show courses. Changing the type back asks again. A course from
-- another event is still refused on any type.
--
-- Body of 20270728000002 plus the event_is_athletic condition.
--
-- Locks (migration_locks.md): one function replaced, no table is locked.

create or replace function public.event_attendees_course_guard()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if new.course_id is not null and not exists (
    select 1 from event_courses c
    where c.id = new.course_id and c.event_id = new.event_id
  ) then
    raise exception 'event_course_mismatch: course % does not belong to event %',
      new.course_id, new.event_id
      using errcode = 'check_violation';
  end if;

  if new.course_id is null
     and new.status in ('going', 'waitlisted')
     and pg_trigger_depth() = 1
     and new.user_id = auth.uid()
     and (tg_op = 'INSERT' or old.status is distinct from new.status
          or old.course_id is not null)
     and not (tg_op = 'INSERT' and exists (
       select 1 from event_attendees a
       where a.event_id = new.event_id
         and a.user_id = new.user_id
         and a.instance_start = new.instance_start
         and a.course_id is not null
     ))
     and event_is_athletic(new.event_id)
     and (select count(*) from event_courses c where c.event_id = new.event_id) > 1
  then
    raise exception 'event_course_required: pick a course for this event'
      using errcode = 'check_violation';
  end if;

  return new;
end;
$$;
