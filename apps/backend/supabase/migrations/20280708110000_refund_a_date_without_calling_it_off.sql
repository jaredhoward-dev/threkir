-- Refund now without calling the date off, and a dropped date's payment is
-- refunded when the date is called off later (decisions § 3467).
--
--   1. event_date_refund_state says whether a date may be refunded: it is called
--      off, or an edit took it off the event. events-cancel's `refund` scope asks
--      it before every refund.
--   2. Settling a payment as `date_dropped` said "leave it, the date moved". It
--      also kept every later refund off the payment, so calling the date off told
--      the buyer their money was coming and sent nothing. It no longer does.
--   3. A person who gave the money back another way settles the same entry as
--      `refund_returned`, which does keep every later refund off it.
--
-- private.payment_settled_by_hand is left as it is for keep_owed_payment: there
-- it decides what an erasure leaves of an unseated payment, and a settled dropped
-- date still says that one is dealt with.
--
-- ── Locks (docs/backend/migration_locks.md) ──
-- Functions only. No table is touched.

set local lock_timeout = '5s';

create function public.event_date_refund_state(p_event_id uuid, p_instance_start timestamptz)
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
    -- is owed for it. date_dropped_at is only ever set on a date still to come.
    when not private.is_event_occurrence(p_event_id, p_instance_start)
     and (p_instance_start > now()
          or exists (
            select 1 from public.event_orders o
             where o.event_id = p_event_id and o.instance_start = p_instance_start
               and o.date_dropped_at is not null)) then 'dropped'
    else 'on'
  end
$$;

revoke execute on function public.event_date_refund_state(uuid, timestamptz) from public, anon, authenticated;
grant execute on function public.event_date_refund_state(uuid, timestamptz) to service_role;

comment on function public.event_date_refund_state(uuid, timestamptz) is
  'Whether an organiser may refund this date without calling it off: called_off, '
  'dropped (an edit took it off the event) or on, which may not. For the refund '
  'scope of events-cancel (decisions § 3467). Service-role only.';

-- Mirrors handSettlement in events-cancel/refund.ts.
create function private.refund_settled_by_hand(p_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1 from public.payment_problem_settlements s
     where s.problem_id = p_id and s.reason not in ('no_outcome', 'date_dropped'))
$$;

revoke execute on function private.refund_settled_by_hand(uuid) from public, anon, authenticated;
grant execute on function private.refund_settled_by_hand(uuid) to service_role;

-- Body from 20280629150000 with the narrower question.
create or replace function public.event_orders_owed_refund(p_limit integer)
returns table (id uuid, status text, stripe_payment_intent_id text)
language sql
volatile
set search_path = public
as $$
  select o.id, o.status, o.stripe_payment_intent_id
  from public.event_orders o
  where o.status in ('paid', 'partially_refunded')
    and (o.refund_initiated_at is null
         or o.refund_initiated_at < now() - interval '1 day')
    and (o.refund_owed_at is not null
         or exists (
           select 1 from public.event_exceptions x
           where x.event_id = o.event_id
             and x.instance_start = o.instance_start
         ))
    and not private.refund_settled_by_hand(o.id)
  order by random()
  limit greatest(least(coalesce(p_limit, 0), 100), 0)
$$;

-- Body from 20280629150000 with the narrower question.
create or replace function public.unmatched_refunds_due(p_limit integer)
returns table (record_id uuid, stripe_payment_intent_id text)
language sql
volatile
security definer
set search_path = ''
as $$
  select coalesce(u.record_id, u.id), u.stripe_payment_intent_id
    from public.unmatched_payments u
   where u.state = 'refund_due'
     and not private.refund_settled_by_hand(u.id)
   order by random()
   limit greatest(least(coalesce(p_limit, 0), 100), 0)
$$;

-- Body from 20280701100000 with one more way for refund_stuck to be settled: a
-- dropped date paid back by hand and called off later was listed as still owed.
create or replace function public.payment_problems()
returns table (
  problem_id uuid,
  reason text,
  stripe_payment_intent_id text,
  stripe_checkout_session_id text,
  amount_cents integer,
  currency text,
  since timestamptz
)
language sql
stable
security definer
set search_path = ''
as $$
  with found as (
    select u.id,
           case
             when u.state = 'needs_person' and u.reason = 'record_deleted' then 'date_dropped'
             when u.state = 'needs_person' then 'origin_unknown'
             when u.state = 'refund_failed' then 'refund_returned'
             else 'refund_stuck'
           end as reason,
           u.stripe_payment_intent_id, null::text as session_id,
           u.amount_cents, u.currency, u.state_changed_at as since
      from public.unmatched_payments u
     where u.state in ('needs_person', 'refund_failed')
        or (u.state = 'refund_due' and u.created_at < now() - interval '3 days')
    union all
    select u.id, 'part_refund_returned', u.stripe_payment_intent_id, null,
           least(p.cents, u.amount_cents), u.currency, p.since
      from public.unmatched_payments u
     cross join lateral private.unmatched_returned_parts(u.id) p
    union all
    select o.id,
           case
             when o.status = 'refund_failed' and private.only_parts_returned(o.id, o.amount_cents, o.refunded_at) then 'part_refund_returned'
             when o.status = 'refund_failed' then 'refund_returned'
             when o.status = 'pending' then 'no_outcome'
             when o.refund_owed_at is not null or x.event_id is not null then 'refund_stuck'
             else 'paid_without_seat'
           end,
           o.stripe_payment_intent_id, o.stripe_checkout_session_id,
           case o.status when 'refund_failed' then private.failed_refund_cents(o.id, o.amount_cents, o.refunded_at) else o.amount_cents end,
           o.currency,
           case o.status
             when 'pending' then o.created_at
             when 'refund_failed' then coalesce(private.last_refund_failure(o.id), o.refunded_at, o.created_at)
             else coalesce(o.refund_owed_at, x.cancelled_at, o.paid_at, o.created_at)
           end
      from public.event_orders o
      left join public.event_exceptions x
        on x.event_id = o.event_id and x.instance_start = o.instance_start
     where o.status = 'refund_failed'
        or (o.status = 'pending'
            and o.stripe_checkout_session_id is not null
            and o.created_at < now() - interval '14 days')
        or (o.status in ('paid', 'partially_refunded')
            and coalesce(o.refund_owed_at, x.cancelled_at) < now() - interval '3 days')
        or (o.status in ('paid', 'partially_refunded')
            and o.refund_owed_at is null
            and x.event_id is null
            and o.refund_initiated_at is null
            and o.seated_at is null
            and coalesce(o.paid_at, o.created_at) < now() - interval '3 days'
            and not exists (
              select 1 from public.event_attendees a
               where a.order_id = o.id and a.status <> 'waitlisted'))
    union all
    select d.id,
           case
             when d.status = 'pending' then 'no_outcome'
             when private.only_parts_returned(d.id, d.amount_cents, d.refunded_at) then 'part_refund_returned'
             else 'refund_returned'
           end,
           d.stripe_payment_intent_id, d.stripe_checkout_session_id,
           case d.status when 'refund_failed' then private.failed_refund_cents(d.id, d.amount_cents, d.refunded_at) else d.amount_cents end,
           d.currency,
           case d.status when 'pending' then d.created_at else coalesce(private.last_refund_failure(d.id), d.refunded_at, d.created_at) end
      from public.donations d
     where d.status = 'refund_failed'
        or (d.status = 'pending'
            and d.stripe_checkout_session_id is not null
            and d.created_at < now() - interval '14 days')
    union all
    -- The rest are payments that stand, with something wrong beside it.
    select o.id, 'date_dropped', o.stripe_payment_intent_id, o.stripe_checkout_session_id,
           o.amount_cents, o.currency, o.date_dropped_at
      from public.event_orders o
     where o.date_dropped_at is not null
       and o.status in ('paid', 'partially_refunded')
       and o.refund_owed_at is null
       and coalesce(o.refund_initiated_at, '-infinity') < now() - interval '3 days'
       and not exists (
         select 1 from public.event_exceptions x
          where x.event_id = o.event_id and x.instance_start = o.instance_start)
    union all
    select o.id,
           case when exists (
             select 1 from public.payment_refunds r
              where r.event_order_id = o.id and r.status in ('failed', 'canceled')
                and r.amount_cents >= o.amount_cents)
             then 'refund_returned' else 'part_refund_returned' end,
           o.stripe_payment_intent_id, o.stripe_checkout_session_id,
           least(private.returned_refund_cents(o.id), o.amount_cents), o.currency,
           private.last_refund_failure(o.id)
      from public.event_orders o
     where o.status in ('paid', 'partially_refunded')
       and exists (
         select 1 from public.payment_refunds r
          where r.event_order_id = o.id and r.status in ('failed', 'canceled'))
       -- While all of it is owed, the part is in that. Once a person has returned
       -- it, a part that comes back later is a new debt.
       and (exists (
              select 1 from public.payment_problem_settlements s
               where s.problem_id = o.id and s.reason in ('refund_stuck', 'refund_returned'))
            or (o.refund_owed_at is null
                and not exists (
                  select 1 from public.event_exceptions x
                   where x.event_id = o.event_id and x.instance_start = o.instance_start)))
    union all
    select d.id,
           case when exists (
             select 1 from public.payment_refunds r
              where r.donation_id = d.id and r.status in ('failed', 'canceled')
                and r.amount_cents >= d.amount_cents)
             then 'refund_returned' else 'part_refund_returned' end,
           d.stripe_payment_intent_id, d.stripe_checkout_session_id,
           least(private.returned_refund_cents(d.id), d.amount_cents), d.currency,
           private.last_refund_failure(d.id)
      from public.donations d
     where d.status in ('paid', 'partially_refunded')
       and exists (
         select 1 from public.payment_refunds r
          where r.donation_id = d.id and r.status in ('failed', 'canceled'))
  )
  select f.id, f.reason, f.stripe_payment_intent_id, f.session_id, f.amount_cents, f.currency, f.since
    from found f
   where not exists (
     select 1 from public.payment_problem_settlements s
      where s.problem_id = f.id
        -- Whoever returns the money has looked at Stripe, so every failure before
        -- then is settled, whenever we heard of it. A bank can send back a later
        -- refund too, and that one is not. A part, a dropped date and a missing seat
        -- are each settled by themselves.
        and case
              when f.reason = 'refund_returned'
                then s.reason in ('refund_returned', 'refund_stuck', 'origin_unknown') and s.settled_at >= f.since
              when f.reason = 'part_refund_returned'
                then s.reason in ('part_refund_returned', 'refund_returned', 'refund_stuck') and s.settled_at >= f.since
              -- A date can come back and be dropped again.
              when f.reason = 'date_dropped' then s.reason = f.reason and s.settled_at >= f.since
              -- Nothing refunds it again once the money went back another way.
              when f.reason = 'refund_stuck' then s.reason in ('refund_stuck', 'refund_returned')
              else s.reason = f.reason end)
   order by f.since
$$;

create or replace function public.settle_payment_problem(p_problem_id uuid, p_reason text, p_note text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_listed text[] := array(
    select p.reason from public.payment_problems() p where p.problem_id = p_problem_id);
begin
  if p_reason = any (v_listed) then
    insert into public.payment_problem_settlements (problem_id, reason, note)
    values (p_problem_id, p_reason, p_note);
  elsif p_reason = 'refund_returned' and 'date_dropped' = any (v_listed) then
    -- The money for a dropped date went back another way. Both rows: one takes the
    -- entry off, the other keeps every later refund off the payment.
    insert into public.payment_problem_settlements (problem_id, reason, note)
    values (p_problem_id, 'date_dropped', p_note), (p_problem_id, 'refund_returned', p_note);
  elsif p_reason = 'refund_returned'
    and exists (select 1 from public.payment_problem_settlements s
                 where s.problem_id = p_problem_id and s.reason = 'date_dropped')
    and not private.refund_settled_by_hand(p_problem_id) then
    -- Settled as moved to another date first, then paid back in cash.
    insert into public.payment_problem_settlements (problem_id, reason, note)
    values (p_problem_id, 'refund_returned', p_note);
  else
    raise exception 'payment_problem_not_found' using errcode = 'P0002';
  end if;
end;
$$;

comment on function public.settle_payment_problem(uuid, text, text) is
  'Take one entry off payment_problems() with a note of what was done. The same '
  'payment is listed again if a different problem follows (decisions § 3422). A '
  'date_dropped entry whose money went back outside Stripe is settled as '
  'refund_returned; settled as date_dropped it is still refunded if the date is '
  'called off later (decisions § 3467).';
