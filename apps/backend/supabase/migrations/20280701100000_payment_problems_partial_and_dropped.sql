-- Two kinds of payment no list showed, and one listed for nothing (decisions
-- § 3431). Follows 20280629150000 (§ 3422).
--
--   1. A partial refund the bank sent back. payment_refunds kept it (§ 823) and
--      payment_problems() did not read it, and an erasure took it with its order
--      or donation. It is listed as `part_refund_returned` with the amount
--      that came back. Not as `refund_returned`: settling that one says the buyer
--      has all of it, and a later cancel then refunds nothing. The erasure
--      leaves a row in unmatched_payments with what each failed refund was worth,
--      and a partial refund still on its way leaves one too, so the part is listed
--      whenever it fails. A part is settled on its own: a person who settles the
--      dropped date of the same order has said nothing about it.
--   2. A payment for a date its event dropped. The webhook seats the buyer
--      (§ 3386) and nobody was told. event_orders.date_dropped_at says so, and it
--      is listed as `date_dropped`. Nothing refunds it by itself: that is the
--      host's decision, or the owner's.
--   3. A payment that is back already, listed because Stripe sent a later event
--      about a failed refund before the first one. unmatched_payments now keeps
--      when each refund failed (failed_refund_at) and its amount
--      (failed_refund_cents), as payment_refunds does.
--
-- date_dropped_at is stored and not worked out when the list is read, because a
-- class held last month can also be on no date of a series that was edited since.
-- Only a date still to come, or one paid for once it was gone, was dropped. The
-- trigger on events that keeps it is in the next file.
--
-- ── Locks (docs/backend/migration_locks.md) ──
-- An ADD COLUMN on event_orders and two on unmatched_payments with a constant
-- default, and a trigger on event_orders: catalogue only. The rest is function DDL;
-- no signature changes.

set local lock_timeout = '5s';

-- ─────────────── 1. a payment for a date that is gone ───────────────

alter table public.event_orders add column date_dropped_at timestamptz;

comment on column public.event_orders.date_dropped_at is
  'When this paid order''s date stopped being a date of its event, or when it was '
  'paid for after that. NULL while the event has the date (decisions § 3431).';

create function private.stamp_order_date_dropped()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.date_dropped_at is null
     and not private.is_event_occurrence(new.event_id, new.instance_start) then
    new.date_dropped_at := now();
  end if;
  return new;
end;
$$;

revoke execute on function private.stamp_order_date_dropped() from public, anon, authenticated, service_role;

-- When the money arrives, and again when the seat is written: an edit can land
-- between the two, and the seat waits for it.
create trigger event_orders_stamp_date_dropped
  before update of status, seated_at on public.event_orders
  for each row
  when (new.status in ('paid', 'partially_refunded')
        and (old.status not in ('paid', 'partially_refunded')
             or (old.seated_at is null and new.seated_at is not null)))
  execute function private.stamp_order_date_dropped();

-- Body from 20280629150000; the organiser's edit may write date_dropped_at too.
create or replace function public.lock_event_order_status()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_role text := coalesce(
    nullif(current_setting('request.jwt.claim.role', true), ''),
    (nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'role'),
    ''
  );
begin
  if v_role = 'service_role'
     or (v_role = '' and session_user in ('postgres', 'supabase_admin')) then
    return new;
  end if;

  if tg_op = 'UPDATE'
     and coalesce(current_setting('threkir.event_reschedule', true), '') = old.event_id::text
     and to_jsonb(new) - array['instance_start', 'date_dropped_at']
       = to_jsonb(old) - array['instance_start', 'date_dropped_at'] then
    return new;
  end if;

  if tg_op = 'UPDATE' and old.host_user_id is not null and new.host_user_id is null
     and to_jsonb(new) - 'host_user_id' = to_jsonb(old) - 'host_user_id'
     and not exists (select 1 from auth.users u where u.id = old.host_user_id) then
    return new;
  end if;

  if tg_op = 'INSERT' then
    raise exception 'event_orders is service-role-only (webhook is the sole writer)'
      using errcode = '42501';
  end if;

  if old.status is distinct from new.status then
    raise exception 'event_orders.status is read-only for non-service-role callers'
      using errcode = '42501';
  end if;

  if to_jsonb(new) is distinct from to_jsonb(old) then
    raise exception 'event_orders is service-role-only'
      using errcode = '42501';
  end if;
  return new;
end;
$$;

-- ─────────────── 2. the list ───────────────

alter table public.unmatched_payments
  add column failed_refund_at timestamptz[] not null default '{}',
  add column failed_refund_cents integer[] not null default '{}';

comment on column public.unmatched_payments.failed_refund_at is
  'When Stripe says each refund in failed_refund_ids failed, in the same order: '
  'the earliest time any of its events gave, since they come in any order '
  '(decisions § 3431).';
comment on column public.unmatched_payments.failed_refund_cents is
  'What each refund in failed_refund_ids was worth, in the same order. One of less '
  'than the payment leaves `state` alone and is listed by itself (decisions § 3431).';

-- When a person last dealt with refunds the bank sent back. Settling anything else
-- about a payment, such as its dropped date, says nothing about them.
create function private.returned_refunds_settled_at(p_id uuid)
returns timestamptz
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(max(s.settled_at), '-infinity')
    from public.payment_problem_settlements s
   where s.problem_id = p_id
     and s.reason in ('part_refund_returned', 'refund_returned', 'refund_stuck')
$$;

revoke execute on function private.returned_refunds_settled_at(uuid) from public, anon, authenticated, service_role;

-- The parts of a payment with no order that the bank sent back, that no later full
-- refund covers and nobody has settled. While all of it is owed they are in that.
create function private.unmatched_returned_parts(p_id uuid)
returns table (cents integer, since timestamptz)
language sql
stable
security definer
set search_path = ''
as $$
  select sum(f.cents)::integer, max(f.at)
    from public.unmatched_payments u
   cross join lateral unnest(u.failed_refund_at, u.failed_refund_cents) as f(at, cents)
   where u.id = p_id
     and f.cents < u.amount_cents
     and f.at >= coalesce(u.refunded_at, '-infinity')
     and f.at > private.returned_refunds_settled_at(u.id)
     and (u.state in ('needs_person', 'refunded')
          or exists (
            select 1 from public.payment_problem_settlements s
             where s.problem_id = u.id and s.reason in ('refund_stuck', 'refund_returned')))
  having count(*) > 0
$$;

revoke execute on function private.unmatched_returned_parts(uuid) from public, anon, authenticated, service_role;

-- What the bank sent back of an order or donation since a person last settled it.
create function private.returned_refund_cents(p_id uuid)
returns integer
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(sum(r.amount_cents), 0)::integer
    from public.payment_refunds r
   where (r.event_order_id = p_id or r.donation_id = p_id)
     and r.status in ('failed', 'canceled')
     and coalesce(r.failed_at, r.updated_at) > private.returned_refunds_settled_at(p_id)
$$;

revoke execute on function private.returned_refund_cents(uuid) from public, anon, authenticated, service_role;

-- What is owed on a payment whose refund came back: what failed since its last full
-- refund, or all of it when no refund of its own says.
create function private.failed_refund_cents(p_id uuid, p_amount integer, p_refunded_at timestamptz)
returns integer
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(least(sum(r.amount_cents), p_amount), p_amount)::integer
    from public.payment_refunds r
   where (r.event_order_id = p_id or r.donation_id = p_id)
     and r.status in ('failed', 'canceled')
     and coalesce(r.failed_at, r.updated_at) >= coalesce(p_refunded_at, '-infinity')
     and coalesce(r.failed_at, r.updated_at) > private.returned_refunds_settled_at(p_id)
$$;

revoke execute on function private.failed_refund_cents(uuid, integer, timestamptz) from public, anon, authenticated, service_role;

-- Whether every refund that failed since the last full one was of a part. A payment
-- refunded in two goes can have one of them sent back, and only that is owed.
create function private.only_parts_returned(p_id uuid, p_amount integer, p_refunded_at timestamptz)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(bool_and(r.amount_cents < p_amount), false)
    from public.payment_refunds r
   where (r.event_order_id = p_id or r.donation_id = p_id)
     and r.status in ('failed', 'canceled')
     and coalesce(r.failed_at, r.updated_at) >= coalesce(p_refunded_at, '-infinity')
$$;

revoke execute on function private.only_parts_returned(uuid, integer, timestamptz) from public, anon, authenticated, service_role;

-- Body from 20280629150000 plus the last three parts of `found`, and the name of
-- a deleted order that needs a person.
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
              else s.reason = f.reason end)
   order by f.since
$$;

comment on function public.payment_problems() is
  'Every payment a person has to look at, oldest first (decisions § 3422, § 3431): '
  'origin_unknown, refund_stuck, refund_returned, part_refund_returned, '
  'paid_without_seat, no_outcome, date_dropped. One payment can be listed for two '
  'reasons, each settled by itself. What to do for each is in club_events.md § Payments that need a person. Service-role only.';

-- ─────────────── 3. what a deleted order leaves ───────────────

-- Body from 20280629150000 plus a dropped date nobody has settled, a partial
-- refund that came back, and one that still can. `refunded_at` is kept on a
-- `refund_failed` row too, so an early word on an older failure can close it.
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
  -- The payment itself stands, and a part of it was refunded. One the bank sent
  -- back is listed from failed_refund_cents, and it can still send back the rest.
  if v_state is null and old.status in ('paid', 'partially_refunded')
     and (old.status = 'partially_refunded' or private.returned_refund_cents(old.id) > 0) then
    v_standing := true;
    v_state := 'refunded';
    v_refunded_at := greatest(old.refunded_at, (
      select max(greatest(r.created_at, r.failed_at)) from public.payment_refunds r
       where old.id in (r.event_order_id, r.donation_id)));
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

-- Body from 20280629150000 plus date_dropped.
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
     and ((u.state = 'refunded' and u.state_changed_at < now() - interval '180 days')
      or (u.state <> 'refunded' and exists (
        -- Settled as payment_problems() reads it: this problem, and this bounce.
        select 1 from public.payment_problem_settlements s
         where s.problem_id = u.id
           and s.settled_at < now() - interval '180 days'
           and case u.state
                 when 'refund_failed' then s.settled_at >= u.state_changed_at
                   and s.reason in ('refund_returned', 'refund_stuck', 'origin_unknown')
                 when 'needs_person' then s.reason in ('origin_unknown', 'date_dropped')
                 else s.reason = 'refund_stuck' end)));
  get diagnostics v_count = row_count;
  return v_count;
end;
$$;
