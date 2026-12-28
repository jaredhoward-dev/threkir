-- An operator's note about a payment goes when the record of that payment does
-- (decisions § 3479), and that record lasts until its date is over. Follows
-- 20280711100000 (§ 3478).
--
-- payment_problem_settlements has no foreign key, because the id it names is an
-- order, a donation or a row of unmatched_payments, and moves from the first two to
-- the third when an account is erased. So nothing ever deleted a settlement, and its
-- free-text note outlived the payment, 180 days and all.
--
-- A trigger on each of the three now deletes the settlements of an id once none of
-- them holds it. Not the note alone: a settlement is what stops a second refund, and
-- everything that asks it starts from one of those rows, so with the row gone it
-- stops nothing. While any of them is left, the settlement stays whole.
--
-- purge_finished_unmatched_payments() took the payment an erased buyer left 180 days
-- after the erasure, so a date called off later than that had nothing to refund
-- (§ 3477). One that still names its date now also waits for the end of the day after
-- it, UTC, and so does one whose dropped date a person settled: calling the date off
-- refunds that too (§ 3503). A payment that went back, or that a person said did,
-- names no date.
--
-- ── Locks (docs/backend/migration_locks.md) ──
-- CREATE TRIGGER on event_orders, donations and unmatched_payments: catalogue only.
-- The DELETE reads payment_problem_settlements, which holds one row per problem a
-- person has settled, and no payment is live yet.

set local lock_timeout = '5s';

create function private.forget_payment_settlements()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  -- keep_owed_payment has already written the row that takes over from an order.
  delete from public.payment_problem_settlements s
   where s.problem_id = old.id
     and not exists (select 1 from public.unmatched_payments u where u.id = old.id)
     and not exists (select 1 from public.event_orders o where o.id = old.id)
     and not exists (select 1 from public.donations d where d.id = old.id);
  return null;
end;
$$;

revoke execute on function private.forget_payment_settlements() from public, anon, authenticated, service_role;

create trigger event_orders_forget_settlements
  after delete on public.event_orders
  for each row execute function private.forget_payment_settlements();
create trigger donations_forget_settlements
  after delete on public.donations
  for each row execute function private.forget_payment_settlements();
create trigger unmatched_payments_forget_settlements
  after delete on public.unmatched_payments
  for each row execute function private.forget_payment_settlements();

delete from public.payment_problem_settlements s
 where not exists (select 1 from public.unmatched_payments u where u.id = s.problem_id)
   and not exists (select 1 from public.event_orders o where o.id = s.problem_id)
   and not exists (select 1 from public.donations d where d.id = s.problem_id);

comment on table public.payment_problem_settlements is
  'Payment problems a person has dealt with, and how (decisions § 3422). Written '
  'by settle_payment_problem only, and deleted with the last record of the payment '
  '(decisions § 3479).';

-- Body from 20280701100000 plus the date of a payment not returned yet, and the
-- last partial refund. A settled dropped date also counts from the erasure, and only
-- by a settlement made since the date was dropped, as payment_problems() reads it.
create or replace function public.purge_finished_unmatched_payments()
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_count integer;
begin
  delete from public.unmatched_payments u
   where not exists (select 1 from private.unmatched_returned_parts(u.id))
     and not exists (
       select 1 from public.payment_problem_settlements s
        where s.problem_id = u.id and s.reason = 'part_refund_returned'
          and s.settled_at >= now() - interval '180 days')
     and (u.instance_start is null
          or date_trunc('day', u.instance_start at time zone 'UTC') + interval '2 days' <= now() at time zone 'UTC')
     and (u.part_refunded_at is null or u.part_refunded_at < now() - interval '180 days')
     and ((u.state = 'refunded' and u.state_changed_at < now() - interval '180 days')
      or (u.state <> 'refunded' and exists (
        -- Settled as payment_problems() reads it: this problem, and this bounce.
        select 1 from public.payment_problem_settlements s
         where s.problem_id = u.id
           and s.settled_at < now() - interval '180 days'
           and case u.state
                 when 'refund_failed' then s.settled_at >= u.state_changed_at
                   and s.reason in ('refund_returned', 'refund_stuck', 'origin_unknown')
                 when 'needs_person' then s.reason = 'origin_unknown'
                   or (s.reason = 'date_dropped' and s.settled_at >= u.state_changed_at
                       and u.created_at < now() - interval '180 days')
                 -- Paid back by hand while the date was dropped, then called off.
                 else s.reason in ('refund_stuck', 'refund_returned') end)));
  get diagnostics v_count = row_count;
  return v_count;
end;
$$;

comment on function public.purge_finished_unmatched_payments() is
  'Forget payments without an order 180 days after they were refunded, erased or '
  'settled by a person (decisions § 3422, § 3440), and one that still names its date '
  'not before the end of the day after it, UTC, while calling it off would refund it '
  '(decisions § 3479, § 3503). Daily, service-role only.';
