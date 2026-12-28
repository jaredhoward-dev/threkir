-- A runner cannot delete or decline a place that money stands behind
-- (decisions § 3488).
--
-- The own-row policies on event_attendees never asked about the order, so a
-- released phone, or any client on an event whose price was removed after
-- people paid, could give the place away and leave the payment with the host.
-- events-cancel is the way out of such a place: it refunds first, and the
-- webhook then removes the row.
--
-- What holds a place:
--   * the order the row names, while it is paid, partly refunded or pending;
--   * for a row that names none and is not on the waitlist, an order of the
--     same runner for the same date that is paid with no refund decided, or a
--     checkout still held open. A lapsed one no longer holds anything, or a
--     lost expiry webhook would lock a free place for good.
-- A waitlist row that names no order is a place in the queue and can always be
-- left: a payment landing after that is seated or refunded by the webhook.
--
-- Only a signed-in caller's own write is asked. The WHEN tests current_user,
-- which is the owner inside a SECURITY DEFINER function and inside a foreign
-- key's cascade, so waitlist promotion, club exit, account erasure, event
-- deletion and the service role are not held to it.
--
-- `going` to `waitlisted` is refused and `maybe` to `waitlisted` is not:
-- enforce_event_capacity (trg_*, so it fires after these) never demotes a
-- holder, but on an upsert it has already rewritten a `maybe` runner's `going`.
--
-- Locks (docs/backend/migration_locks.md): CREATE TRIGGER takes SHARE ROW
-- EXCLUSIVE on event_attendees for a catalogue change. No scan, no rewrite, no
-- generated type changes.

set local lock_timeout = '5s';

create function private.event_attendees_keep_paid_place()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if old.user_id is not distinct from auth.uid() and exists (
    select 1 from public.event_orders o
     where (o.id = old.order_id
            and o.status in ('pending', 'paid', 'partially_refunded'))
        or (old.order_id is null
            and old.status <> 'waitlisted'
            and o.event_id = old.event_id
            and o.instance_start = old.instance_start
            and o.buyer_user_id = old.user_id
            and ((o.status in ('paid', 'partially_refunded')
                  and o.refund_owed_at is null
                  and o.refund_initiated_at is null)
                 or (o.status = 'pending' and o.reserved_until > now())))
  ) then
    raise exception 'event_place_paid'
      using errcode = 'P0001',
            hint = 'Cancel your registration to get your refund.';
  end if;
  if tg_op = 'DELETE' then
    return old;
  end if;
  return new;
end;
$$;

revoke execute on function private.event_attendees_keep_paid_place() from public, anon, authenticated;

create trigger event_attendees_keep_paid_place_delete
  before delete on public.event_attendees
  for each row
  when (current_user in ('authenticated', 'anon'))
  execute function private.event_attendees_keep_paid_place();

create trigger event_attendees_keep_paid_place_update
  before update of status on public.event_attendees
  for each row
  when (current_user in ('authenticated', 'anon')
        and new.status is distinct from old.status
        and (new.status in ('maybe', 'declined')
             or (new.status = 'waitlisted' and old.status = 'going')))
  execute function private.event_attendees_keep_paid_place();
