-- A paid order or donation that is erased leaves its payment behind for 180 days
-- (decisions § 3440). Follows 20280701100000 (§ 3431).
--
-- A refund of part of a payment made from the Stripe dashboard seconds before the
-- erasure, and any refund made after it, had no row to be recorded on. If the bank
-- then sent the refund back, `refund.failed` names a payment and not whose it is,
-- so nobody was told. A part-refunded payment already left a row in
-- unmatched_payments; now one that simply stands does too, in the same columns: the
-- payment id, amount, currency and the deleted row's id, and no user id. It is on
-- no list and nothing refunds it. purge_finished_unmatched_payments() takes it 180
-- days after the erasure, or after the last refund the webhook heard of.
--
-- ── Locks (docs/backend/migration_locks.md) ──
-- Function DDL and a comment: catalogue only.

set local lock_timeout = '5s';

-- Body from 20280701100000; the last kind of payment is any that stands.
create or replace function private.keep_owed_payment()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_buyer_stays boolean;
  v_owed_before boolean;
  v_state text;
  v_refunded_at timestamptz := old.refunded_at;
  v_since timestamptz;
  v_standing boolean := false;
begin
  if old.stripe_payment_intent_id is null then
    return old;
  end if;
  if old.status = 'refund_failed'
     and private.only_parts_returned(old.id, old.amount_cents, old.refunded_at) then
    -- Only a part of it came back, which the row then lists by itself.
    v_standing := true;
    v_state := 'refunded';
  elsif old.status in ('refunded', 'refund_failed') then
    v_state := old.status;
  elsif old.status in ('paid', 'partially_refunded') and exists (
    -- The failure was delivered before the refund it belongs to.
    select 1 from public.payment_refunds r
     where old.id in (r.event_order_id, r.donation_id)
       and r.status in ('failed', 'canceled') and r.amount_cents >= old.amount_cents) then
    v_state := 'refund_failed';
  elsif tg_table_name = 'event_orders' and old.status in ('paid', 'partially_refunded') then
    v_buyer_stays := exists (select 1 from auth.users u where u.id = old.buyer_user_id);
    v_owed_before := old.refund_owed_at is not null or old.refund_initiated_at is not null
      or exists (
        select 1 from public.event_exceptions x
         where x.event_id = old.event_id and x.instance_start = old.instance_start);
    if v_owed_before
       or (v_buyer_stays and old.instance_start > now())
       or (old.seated_at is null
           and not private.payment_settled_by_hand(old.id)
           and not exists (
             select 1 from public.event_attendees a
              where a.order_id = old.id and a.status <> 'waitlisted')) then
      v_state := 'refund_due';
    elsif old.date_dropped_at is not null and not exists (
      select 1 from public.payment_problem_settlements s
       where s.problem_id = old.id and s.reason = 'date_dropped'
         and s.settled_at >= old.date_dropped_at) then
      v_state := 'needs_person';
      v_since := old.date_dropped_at;
    end if;
  end if;
  -- The payment itself stands, refunded in part or not at all. A refund can still
  -- be made from the Stripe dashboard, or have been made with us not told yet, and
  -- the bank can send that one back.
  if v_state is null and old.status in ('paid', 'partially_refunded') then
    v_standing := true;
    v_state := 'refunded';
    v_refunded_at := now();
  end if;
  if v_state is null
     or (v_state = 'refunded' and v_refunded_at < now() - interval '180 days'
         and private.returned_refund_cents(old.id) = 0) then
    return old;
  end if;

  insert into public.unmatched_payments
    (id, stripe_payment_intent_id, reason, state, record_id, amount_cents, currency, state_changed_at, refunded_at, failed_refund_ids, failed_refund_at, failed_refund_cents)
  values (old.id, old.stripe_payment_intent_id, 'record_deleted', v_state, old.id,
          old.amount_cents, old.currency,
          case v_state
            when 'refund_due' then now()
            when 'needs_person' then v_since
            when 'refunded' then coalesce(v_refunded_at, now())
            else coalesce(private.last_refund_failure(old.id), old.refunded_at, now())
          end,
          -- Only a full refund can have replaced one that failed before it.
          case when old.status in ('refunded', 'refund_failed') then old.refunded_at end,
          -- A failure after the refund of a `refunded` row has been recorded and not
          -- acted on yet, so it is still news.
          array(
            select r.stripe_refund_id from public.payment_refunds r
             where old.id in (r.event_order_id, r.donation_id) and r.status in ('failed', 'canceled')
               and (v_state <> 'refunded' or v_standing or coalesce(r.failed_at, r.updated_at) < old.refunded_at)
             order by r.stripe_refund_id),
          array(
            select coalesce(r.failed_at, r.updated_at) from public.payment_refunds r
             where old.id in (r.event_order_id, r.donation_id) and r.status in ('failed', 'canceled')
               and (v_state <> 'refunded' or v_standing or coalesce(r.failed_at, r.updated_at) < old.refunded_at)
             order by r.stripe_refund_id),
          array(
            select r.amount_cents from public.payment_refunds r
             where old.id in (r.event_order_id, r.donation_id) and r.status in ('failed', 'canceled')
               and (v_state <> 'refunded' or v_standing or coalesce(r.failed_at, r.updated_at) < old.refunded_at)
             order by r.stripe_refund_id))
  on conflict (stripe_payment_intent_id) do nothing;

  -- Somebody whose date was called off, or who cancelled, knows already.
  if found and v_state = 'refund_due' then
    if v_buyer_stays and not v_owed_before and old.unseated_reason is null then
      insert into public.notifications (user_id, kind) values (old.buyer_user_id, 'payment_returned');
    end if;
  end if;
  return old;
end;
$$;

comment on table public.unmatched_payments is
  'Stripe payments no event order or donation describes (decisions § 3422, § 3440). '
  'Written by stripe-events-webhook, and by the delete of a paid order or donation. '
  'A `refunded` row with no refunded_at is a payment that stands. Holds no user id: '
  'record_id is the order or donation the payment named, which may be gone, so it '
  'has no FK.';
