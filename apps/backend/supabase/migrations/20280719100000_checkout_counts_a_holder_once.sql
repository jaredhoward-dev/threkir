-- Checkout counts each person once (decisions § 3491).
--
-- events-checkout added everyone going to every open checkout. Somebody with a
-- free place on an event priced later, who was paying for it, is in both, so the
-- last place was refused to another buyer while they were on Stripe's page.
--
-- It also read those lists one after another, so a buyer seated between two reads
-- could be in neither. One statement sees one moment, which is why this is a
-- function and not a fourth read.
--
-- A place is taken by a person who is going, is mid-checkout, or holds a live
-- waitlist offer. The buyer asking is never counted against themselves, and one
-- already going may pay however full the date is (§ 3470).
--
-- enforce_event_capacity and private.fill_event_seats need no change: they count
-- event_attendees rows, one per person and date, and ask event_offer_held whether
-- a waitlisted one holds a place. They still decide who is seated: two buyers who
-- ask before either has an order are both let through here, and the second to pay
-- is refunded.
--
-- ── Locks (docs/backend/migration_locks.md) ──
-- One new function. No table is touched.

set local lock_timeout = '5s';

create function public.event_place_open(
  p_event_id uuid,
  p_instance_start timestamptz,
  p_buyer_id uuid
)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select e.capacity is null
      or exists (
        select 1 from public.event_attendees own
         where own.event_id = e.id
           and own.instance_start = p_instance_start
           and own.user_id = p_buyer_id
           and own.status = 'going')
      or (
        select count(*)
          from (
            select a.user_id
              from public.event_attendees a
             where a.event_id = e.id
               and a.instance_start = p_instance_start
               and (a.status = 'going'
                    or (a.status = 'waitlisted'
                        and private.event_offer_held(a.event_id, a.instance_start, a.user_id, a.offer_expires_at)))
            union
            select o.buyer_user_id
              from public.event_orders o
             where o.event_id = e.id
               and o.instance_start = p_instance_start
               and o.status = 'pending'
               and o.reserved_until > now()
          ) taken
         where taken.user_id <> p_buyer_id
      ) < e.capacity
    from public.events e
   where e.id = p_event_id
$$;

revoke execute on function public.event_place_open(uuid, timestamptz, uuid) from public, anon, authenticated;
grant execute on function public.event_place_open(uuid, timestamptz, uuid) to service_role;

comment on function public.event_place_open(uuid, timestamptz, uuid) is
  'Whether events-checkout may open a payment for this buyer on this date. Counts '
  'each other person once, whether going, mid-checkout or holding a waitlist '
  'offer. Null for an event that is gone. It does not reserve anything: '
  'enforce_event_capacity decides who is seated (decisions § 3491). '
  'Service-role only.';
