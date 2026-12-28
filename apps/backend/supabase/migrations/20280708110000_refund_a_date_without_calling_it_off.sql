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
