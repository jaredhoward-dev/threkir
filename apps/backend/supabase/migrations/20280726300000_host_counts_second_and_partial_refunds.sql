-- The organiser's Refunds list counts second payments, and parts of a refund the
-- bank sent back (decisions § 3537).
--
--   1. A second payment for a registration belongs to no order the organiser can
--      read, so only payment_problems() knew it was owed. Its row now names the date
--      the order is for, in paid_event_id and paid_instance_start: the pair a
--      reschedule moves, a deleted event clears and nothing refunds by. event_id
--      stays empty, so no cancel and no Refund now can reach a second payment. The
--      refund sweep sends it back, as before.
--   2. Only one we know is ours names its date. One whose origin nobody could tell
--      may be another project's, and stays with an operator.
--   3. A part of a refund the bank sent back leaves the payment's own state alone,
--      so event_refund_marks passed over it, for a live order as for a deleted one.
--      It counts both now, until a person settles them as payment_problems() reads
--      that.
--
-- ── Locks (docs/backend/migration_locks.md) ──
-- CREATE TRIGGER on unmatched_payments: catalogue only, on a small table with no live
-- payment in it, which is also why nothing is backfilled. event_refund_marks is
-- dropped and made again because its columns change. No table is scanned.

set local lock_timeout = '5s';

create function private.date_second_payment()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  select o.event_id, o.instance_start into new.paid_event_id, new.paid_instance_start
    from public.event_orders o
   where o.id = new.record_id;
  return new;
end;
$$;

revoke execute on function private.date_second_payment() from public, anon, authenticated, service_role;

create trigger unmatched_payments_date_second_payment
  before insert on public.unmatched_payments
  for each row
  when (new.reason = 'second_payment' and new.state = 'refund_due')
  execute function private.date_second_payment();

comment on column public.unmatched_payments.paid_event_id is
  'The event a deleted order paid for, or a second payment was made for, for as long '
  'as the row and the event are there. Only event_refund_marks reads it: nothing '
  'refunds by it, because it is still here once the money went back. No FK, as '
  'event_id (decisions § 3529, § 3537).';
comment on column public.unmatched_payments.paid_instance_start is
  'The date of paid_event_id that payment was for (decisions § 3529, § 3537).';

drop function public.event_refund_marks(uuid);

-- Body from 20280725800000 plus second payments and the parts sent back.
create function public.event_refund_marks(p_event_id uuid)
returns table (
  instance_start timestamptz,
  settled_order_ids uuid[],
  erased_dropped integer,
  erased_owed integer,
  second_owed integer,
  other_returned integer
)
language sql
stable
security definer
set search_path = ''
as $$
  with marks as (
    select o.instance_start, o.id as order_id, null::text as kind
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
    -- A payment that stands, with a refund of it sent back. `refund_failed` says so
    -- by itself. As payment_problems(): while all of it is owed, the part is in that.
    select o.instance_start, null, 'returned'
      from public.event_orders o
     where o.event_id = p_event_id
       and o.status in ('paid', 'partially_refunded')
       and exists (
         select 1 from public.payment_refunds r
          where r.event_order_id = o.id and r.status in ('failed', 'canceled'))
       and private.returned_refund_cents(o.id) > 0
       and (exists (
              select 1 from public.payment_problem_settlements s
               where s.problem_id = o.id and s.reason in ('refund_stuck', 'refund_returned'))
            or (o.refund_owed_at is null
                and not exists (
                  select 1 from public.event_exceptions x
                   where x.event_id = o.event_id and x.instance_start = o.instance_start)))
    union all
    select u.instance_start, null, 'dropped'
      from public.unmatched_payments u
     where u.event_id = p_event_id
       and u.state = 'needs_person'
       and u.instance_start is not null
       and not private.dropped_payment_settled(u.id, u.state_changed_at)
    union all
    -- As payment_problems() reads them, without the wait before one is stuck. Each
    -- payment counts once here. A second one is apart, because Refund now does not
    -- reach it.
    select u.paid_instance_start, null, k.kind
      from public.unmatched_payments u
     cross join lateral (
       select case
         when exists (select 1 from private.unmatched_returned_parts(u.id)) then 'returned'
         when u.state not in ('refund_due', 'refund_failed') then null
         when exists (
           select 1 from public.payment_problem_settlements s
            where s.problem_id = u.id
              and case u.state
                    when 'refund_due' then s.reason in ('refund_stuck', 'refund_returned')
                    else s.reason in ('refund_returned', 'refund_stuck', 'origin_unknown')
                         and s.settled_at >= u.state_changed_at end) then null
         when u.state = 'refund_failed' then 'returned'
         when u.reason = 'second_payment' then 'second'
         else 'owed' end as kind) k
     where u.paid_event_id = p_event_id
       and k.kind is not null
  )
  select m.instance_start,
         coalesce(array_agg(m.order_id) filter (where m.order_id is not null), '{}'),
         (count(*) filter (where m.kind = 'dropped'))::integer,
         (count(*) filter (where m.kind = 'owed'))::integer,
         (count(*) filter (where m.kind = 'second'))::integer,
         (count(*) filter (where m.kind = 'returned'))::integer
    from marks m
   where public.can_cancel_event_occurrence(p_event_id)
   group by m.instance_start
   order by m.instance_start
$$;

revoke execute on function public.event_refund_marks(uuid) from public, anon;
grant execute on function public.event_refund_marks(uuid) to authenticated;

comment on function public.event_refund_marks(uuid) is
  'For an organiser''s Refunds list, per date: the ids of orders whose payment a '
  'person has settled; for buyers who erased their account, how many payments wait on '
  'a dropped date and how many are owed back; how many second payments are owed back, '
  'which Refund now does not reach; and how many refunds, whole or in part, the bank '
  'sent back beside the orders that are refund_failed. Neither the reason, the note, '
  'the amount nor the payment. No rows for anyone who may not cancel the event''s '
  'dates (decisions § 3503, § 3529, § 3537).';
