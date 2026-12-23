-- An RSVP to a called-off occurrence is refused by the server.
--
-- `event_exceptions` holds one row per occurrence an organiser called off
-- (20261019_001; a moved or edited occurrence is not recorded there), and
-- until now only the clients consulted it before an RSVP. A client that could
-- not read the cancellations, or read them before the organiser called the run
-- off, wrote a `going` row nobody was notified about.
--
--   1. `event_attendees_called_off_guard` (BEFORE INSERT OR UPDATE OF status,
--      course_id) refuses a new or changed going / maybe / waitlisted answer
--      from a signed-in client on a called-off occurrence, raising
--      `event_occurrence_called_off`. It sorts first among the BEFORE
--      triggers, so it reads the answer as asked, before the capacity trigger
--      rewrites it, and the reader hears "called off" rather than "pick a
--      course".
--   2. `event_exceptions_call_off_lock` (BEFORE INSERT) makes a cancellation
--      wait for the RSVPs already being written to that occurrence.
--
-- Who is held to it: the WHEN clause reads `current_user`, which is
-- `authenticated` or `anon` only for a statement the client itself sent. The
-- service role (the Stripe webhook seating a paid order, which
-- `notify_event_cancel_late_payer` answers), waitlist promotion,
-- `mark_attendance` and the reschedule and wall-clock movers all write as
-- another role and are untouched. An organiser adding someone to an occurrence
-- they called off is refused as well: they reinstate it first.
--
-- What still works on a called-off occurrence: declining, deleting an RSVP,
-- and re-sending an answer that is already on file. The clients upsert, and an
-- upsert fires BEFORE INSERT even when the row exists, so the insert arm lets
-- an existing key through and the update arm compares the two rows.
--
-- The race: both sides take one advisory lock per occurrence, shared for an
-- RSVP and exclusive for a cancellation. An RSVP that got there first commits
-- before the cancellation reads its attendees, so its runner is notified; one
-- that comes second waits, then sees the cancellation. Each statement in a
-- volatile function takes a fresh snapshot under READ COMMITTED, which is what
-- makes the read after the wait see the other side. The key is not the
-- capacity trigger's: that one is taken exclusively after this one, and two
-- RSVPs each holding it shared would deadlock on the upgrade.
--
-- Locks: two CREATE TRIGGERs, each SHARE ROW EXCLUSIVE on its table for a
-- catalogue-only change (no scan, no rewrite), event_exceptions first because
-- that is the order the reschedule mover writes them in. Existing rows are not
-- checked.
-- Per RSVP: one uncontended advisory lock, one primary-key probe of
-- `event_exceptions`, and one of `event_attendees` only when it is called off.
-- No column changes, so neither type generator has anything to regenerate.

set local lock_timeout = '5s';

create or replace function private.event_call_off_lock_key(
  p_event_id uuid,
  p_instance_start timestamptz
)
returns bigint
language sql
stable
set search_path = ''
as $$
  select hashtextextended(
    'event_call_off|' || p_event_id::text || '|' || extract(epoch from p_instance_start)::text, 0)
$$;

revoke execute on function private.event_call_off_lock_key(uuid, timestamptz)
  from public, anon, authenticated;

create or replace function private.event_exceptions_call_off_lock()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform pg_advisory_xact_lock(
    private.event_call_off_lock_key(new.event_id, new.instance_start));
  return new;
end;
$$;

revoke execute on function private.event_exceptions_call_off_lock() from public, anon, authenticated;

create trigger event_exceptions_call_off_lock
  before insert on public.event_exceptions
  for each row execute function private.event_exceptions_call_off_lock();

create or replace function private.event_attendees_called_off_guard()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if tg_op = 'UPDATE'
     and new.status is not distinct from old.status
     and new.course_id is not distinct from old.course_id then
    return new;
  end if;

  perform pg_advisory_xact_lock_shared(
    private.event_call_off_lock_key(new.event_id, new.instance_start));

  if not exists (
    select 1 from public.event_exceptions x
    where x.event_id = new.event_id
      and x.instance_start = new.instance_start
  ) then
    return new;
  end if;

  if tg_op = 'INSERT' and exists (
    select 1 from public.event_attendees a
    where a.event_id = new.event_id
      and a.user_id = new.user_id
      and a.instance_start = new.instance_start
  ) then
    return new;
  end if;

  raise exception 'event_occurrence_called_off'
    using errcode = 'P0001',
          hint = 'The organiser called this occurrence off. Declining still works.';
end;
$$;

revoke execute on function private.event_attendees_called_off_guard() from public, anon, authenticated;

create trigger event_attendees_called_off_guard
  before insert or update of status, course_id on public.event_attendees
  for each row
  when (new.status in ('going', 'maybe', 'waitlisted')
        and current_user in ('authenticated', 'anon'))
  execute function private.event_attendees_called_off_guard();
