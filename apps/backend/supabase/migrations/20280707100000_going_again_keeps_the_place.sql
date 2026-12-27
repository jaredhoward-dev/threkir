-- Someone already going keeps their place when they send "going" again
-- (decisions § 3458).
--
-- enforce_event_capacity counted the other people going on every write. Once a
-- host lowers the capacity below the number going, that count is at or over the
-- cap for each of them, so a second press, a change of race course or a retry
-- after a timeout moved a runner who had a place to the waitlist.
--
-- Two arms, because both clients and the Stripe webhook upsert:
--
--   * INSERT. An upsert fires this for a row already on file, with no OLD, and
--     what it leaves in NEW is what EXCLUDED carries into the update. So it
--     looks the row up itself. The row is locked, not just read: a delete or a
--     decline landing between the two halves would otherwise leave nothing to
--     conflict with, and the insert would take a seat nobody had counted.
--   * UPDATE. The row was going for the same person and occurrence. An upsert
--     reaches this arm too, with the latest OLD. A move to another occurrence
--     is a new place there and is counted.
--
-- No deadlock with the advisory lock below: a writer that finds its row going
-- returns without asking for it, and private.fill_event_seats, which writes
-- rows while holding it, writes only waitlisted ones.
--
-- The rule does not ask who writes. A host and the service role are held to the
-- same count for a new place, and neither may take one from its holder.
--
-- Body from 20270726000002 plus the two arms. Locks
-- (docs/backend/migration_locks.md): CREATE OR REPLACE FUNCTION takes none on
-- any table, and keeps the owner, the grants and both triggers. No generated
-- type changes.

create or replace function enforce_event_capacity()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  cap integer;
  held integer;
begin
  if new.status <> 'going' then
    return new;
  end if;

  select capacity into cap from events where id = new.event_id;
  if cap is null then
    return new;  -- unlimited
  end if;

  if tg_op = 'UPDATE' then
    if old.status = 'going'
       and old.event_id = new.event_id
       and old.user_id = new.user_id
       and old.instance_start = new.instance_start then
      return new;
    end if;
  else
    perform 1
    from event_attendees a
    where a.event_id = new.event_id
      and a.user_id = new.user_id
      and a.instance_start = new.instance_start
      and a.status = 'going'
    for no key update;
    if found then
      return new;
    end if;
  end if;

  perform pg_advisory_xact_lock(
    hashtextextended(new.event_id::text || '|' || new.instance_start::text, 0)
  );

  -- Seats taken by someone else: their going rows, and the seats held for
  -- them by a live waitlist offer. The row being written is excluded, which
  -- is what lets an offer-holder's own claim land on the seat held for them.
  select count(*) into held
  from event_attendees a
  where a.event_id = new.event_id
    and a.instance_start = new.instance_start
    and a.user_id <> new.user_id
    and (
      a.status = 'going'
      or (a.status = 'waitlisted'
          and private.event_offer_held(a.event_id, a.instance_start, a.user_id, a.offer_expires_at))
    );

  if held >= cap then
    new.status := 'waitlisted';
  end if;

  return new;
end;
$$;
