-- What the organiser's Refunds list could not know from the orders (decisions
-- § 3503).
--
--   1. event_refund_marks: which orders a person has settled, and how many payments
--      of erased buyers wait on a date an edit dropped. The list counted a settled
--      order as not refunded and offered Refund now for it, and showed nothing for
--      a date only erased buyers had paid for.
--   2. event_date_kept_payments: the payments of a dropped date whose buyer kept
--      them, by a person's word since the drop. Refund now leaves those alone on a
--      dropped date. Calling the date off still refunds them (§ 3467, § 3477).
--   3. event_date_refund_state calls a past date dropped for an erased buyer's
--      payment too, as it does for an order.
--
-- ── Locks (docs/backend/migration_locks.md) ──
-- Functions only. No table is touched.

set local lock_timeout = '5s';

-- As payment_problems() reads a settled `date_dropped` entry.
create function private.dropped_payment_settled(p_id uuid, p_since timestamptz)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1 from public.payment_problem_settlements s
     where s.problem_id = p_id and s.reason = 'date_dropped' and s.settled_at >= p_since)
$$;

revoke execute on function private.dropped_payment_settled(uuid, timestamptz) from public, anon, authenticated, service_role;

create function public.event_date_kept_payments(p_event_id uuid, p_instance_start timestamptz)
returns setof uuid
language sql
stable
security definer
set search_path = ''
as $$
  -- One settled as paid back too is not kept: refundOrder counts it as returned by
  -- hand.
  select o.id
    from public.event_orders o
   where o.event_id = p_event_id and o.instance_start = p_instance_start
     and o.status in ('paid', 'partially_refunded')
     and o.refund_owed_at is null
     and private.dropped_payment_settled(o.id, o.date_dropped_at)
     and not private.refund_settled_by_hand(o.id)
  union all
  select u.id
    from public.unmatched_payments u
   where u.event_id = p_event_id and u.instance_start = p_instance_start
     and u.state = 'needs_person'
     and private.dropped_payment_settled(u.id, u.state_changed_at)
     and not private.refund_settled_by_hand(u.id)
$$;

revoke execute on function public.event_date_kept_payments(uuid, timestamptz) from public, anon, authenticated;
grant execute on function public.event_date_kept_payments(uuid, timestamptz) to service_role;

comment on function public.event_date_kept_payments(uuid, timestamptz) is
  'The orders and unmatched_payments of a dropped date that a person settled as '
  'kept by the buyer since the drop. The refund scope of events-cancel leaves them '
  'alone while the date is dropped and not called off (decisions § 3503). '
  'Service-role only.';

create function public.event_refund_marks(p_event_id uuid)
returns table (instance_start timestamptz, settled_order_ids uuid[], erased_dropped integer)
language sql
stable
security definer
set search_path = ''
as $$
  with marks as (
    select o.instance_start, o.id as order_id
      from public.event_orders o
     where o.event_id = p_event_id
       and case
             when o.status in ('paid', 'partially_refunded') then
               exists (
                 select 1 from public.payment_problem_settlements s
                  where s.problem_id = o.id and s.reason in ('refund_stuck', 'refund_returned'))
               or (o.refund_owed_at is null
                   and private.dropped_payment_settled(o.id, o.date_dropped_at)
                   -- Called off since, it is owed whatever was agreed.
                   and not exists (
                     select 1 from public.event_exceptions x
                      where x.event_id = o.event_id and x.instance_start = o.instance_start))
             -- As payment_problems() reads a refund the bank sent back.
             when o.status = 'refund_failed' then exists (
               select 1 from public.payment_problem_settlements s
                where s.problem_id = o.id
                  and s.settled_at >= coalesce(private.last_refund_failure(o.id), o.refunded_at, o.created_at)
                  and (s.reason in ('refund_stuck', 'refund_returned')
                       or s.reason = case when private.only_parts_returned(o.id, o.amount_cents, o.refunded_at)
                                          then 'part_refund_returned' else 'origin_unknown' end))
             else false
           end
    union all
    select u.instance_start, null
      from public.unmatched_payments u
     where u.event_id = p_event_id
       and u.state = 'needs_person'
       and u.instance_start is not null
       and not private.dropped_payment_settled(u.id, u.state_changed_at)
  )
  select m.instance_start,
         coalesce(array_agg(m.order_id) filter (where m.order_id is not null), '{}'),
         (count(*) filter (where m.order_id is null))::integer
    from marks m
   where public.can_cancel_event_occurrence(p_event_id)
   group by m.instance_start
   order by m.instance_start
$$;

revoke execute on function public.event_refund_marks(uuid) from public, anon;
grant execute on function public.event_refund_marks(uuid) to authenticated;

comment on function public.event_refund_marks(uuid) is
  'For an organiser''s Refunds list, per date: the ids of orders whose payment a '
  'person has settled, and how many payments of buyers who erased their account '
  'wait on a dropped date. Neither the reason, the note nor the payment. No rows '
  'for anyone who may not cancel the event''s dates (decisions § 3503).';

-- Body from 20280708110000 plus the payments of erased buyers.
create or replace function public.event_date_refund_state(p_event_id uuid, p_instance_start timestamptz)
returns text
language sql
stable
security definer
set search_path = ''
as $$
  select case
    when exists (
      select 1 from public.event_exceptions x
       where x.event_id = p_event_id and x.instance_start = p_instance_start) then 'called_off'
    -- A class already held can be on no date of a series edited since, and nobody
    -- is owed for it. date_dropped_at is only ever set on a date still to come, and
    -- so is the `needs_person` of a payment that names its date.
    when not private.is_event_occurrence(p_event_id, p_instance_start)
     and (p_instance_start > now()
          or exists (
            select 1 from public.event_orders o
             where o.event_id = p_event_id and o.instance_start = p_instance_start
               and o.date_dropped_at is not null)
          or exists (
            select 1 from public.unmatched_payments u
             where u.event_id = p_event_id and u.instance_start = p_instance_start
               and u.state = 'needs_person')) then 'dropped'
    else 'on'
  end
$$;
