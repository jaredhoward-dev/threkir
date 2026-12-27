-- No payment is unknown to us, and a buyer is told why theirs came back
-- (decisions § 3422). Follows 20280628100000 (§ 3406).
--
--   1. unmatched_payments. A second payment on one order, or one whose order or
--      donation went with an erased account, has no ledger row. The webhook
--      writes one here before it does anything else with it.
--   2. event_orders.unseated_reason and seated_at. Why a payment bought no
--      seat, and that one did.
--   3. payment_problems(): every payment a person has to look at, from both
--      ledgers and the table above. payment-problems-alert fails its run while
--      the list is not empty, as every alert job does (§ 3114), and
--      settle_payment_problem takes an entry off with a note.
--   4. A host can erase their account. event_orders.host_user_id cascaded, so
--      the erasure deleted the buyers' orders, which took the order off a paid
--      seat, which enforce_paid_order_for_priced_event refuses: nobody who had
--      sold a place at another person's club could be erased. 20280629150200
--      makes it SET NULL, as events.host_user_id is; the guard on order writes
--      lets that through here.
--   5. An order deleted while its money is owed back, before its date has
--      happened, or paid and never seated, leaves a row in unmatched_payments.
--      That is what an erased club owner's events do to the people who paid for
--      them. A refunded one leaves a `refunded` row for 180 days, because the
--      bank can still send the refund back.
--   6. guard_paid_event_delete counts orders as fundraiser_took_money counts
--      donations (§ 3407): a late payment can still make a given-up one `paid`.
--   7. my_returned_payment(): what the event page tells the buyer, and one
--      `payment_returned` notification when it happens.
--
-- ── Locks (docs/backend/migration_locks.md) ──
-- Two nullable ADD COLUMNs on event_orders: catalogue only. The CHECK on
-- unseated_reason and the seated_at backfill scan event_orders once each, a small
-- table with no live payment in it. notifications is a high-volume table, so its
-- widened CHECK is NOT VALID here and validated alone in 20280629150100. The host
-- foreign key locks auth.users, so it is in a file of its own (20280629150200).
-- The rest is new objects.

set local lock_timeout = '5s';

-- ─────────────── 1. payments no ledger describes ───────────────

create table public.unmatched_payments (
  id                       uuid primary key default gen_random_uuid(),
  stripe_payment_intent_id text not null unique,
  reason                   text not null
    check (reason in ('second_payment', 'unknown_order', 'unknown_donation', 'record_deleted')),
  state                    text not null
    check (state in ('refund_due', 'needs_person', 'refunded', 'refund_failed')),
  record_id               uuid,
  amount_cents             integer check (amount_cents >= 0),
  currency                 text check (length(currency) <= 10),
  created_at               timestamptz not null default now(),
  state_changed_at         timestamptz not null default now(),
  refunded_at              timestamptz,
  failed_refund_ids        text[] not null default '{}'
);

comment on table public.unmatched_payments is
  'Stripe payments no event order or donation describes (decisions § 3422). '
  'Written by stripe-events-webhook, and by the delete of an order or donation '
  'whose money is still owed. Holds no user id: record_id is the '
  'order or donation the payment named, which may be gone, so it has no FK.';

alter table public.unmatched_payments enable row level security;
revoke all on public.unmatched_payments from public, anon, authenticated;
grant select, insert, update on public.unmatched_payments to service_role;

create table public.payment_problem_settlements (
  problem_id uuid not null,
  reason     text not null check (length(reason) <= 40),
  note       text not null check (length(btrim(note)) between 1 and 1000),
  settled_at timestamptz not null default now(),
  primary key (problem_id, reason, settled_at)
);

comment on table public.payment_problem_settlements is
  'Payment problems a person has dealt with, and how (decisions § 3422). Written '
  'by settle_payment_problem only.';

alter table public.payment_problem_settlements enable row level security;
revoke all on public.payment_problem_settlements from public, anon, authenticated;
grant select, insert, update on public.payment_problem_settlements to service_role;

comment on column public.unmatched_payments.refunded_at is
  'When Stripe says the refund was made, from charge.refunded. A failure older '
  'than this is of a refund that has been replaced (decisions § 3422).';
comment on column public.unmatched_payments.failed_refund_ids is
  'Stripe refunds of this payment the bank sent back. One failure sends several '
  'events, and only the first may list the payment again (decisions § 3422).';

-- When Stripe says a refund failed, from the first event that says so: the ones
-- that follow, for weeks, are not news. Body of lock_payment_refund_writes from
-- 20270630000001 plus that.
alter table public.payment_refunds add column failed_at timestamptz;

create or replace function public.lock_payment_refund_writes()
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
  if tg_op = 'UPDATE' then
    if old.status in ('succeeded', 'failed', 'canceled')
       and new.status not in ('succeeded', 'failed', 'canceled') then
      new.status := old.status;
      new.failure_reason := old.failure_reason;
    end if;
    new.failed_at := least(old.failed_at, new.failed_at);
    new.updated_at := now();
  end if;

  if v_role = 'service_role'
     or (v_role = '' and session_user in ('postgres', 'supabase_admin')) then
    return new;
  end if;

  raise exception 'payment_refunds is service-role-only (the stripe-events webhook is the sole writer)'
    using errcode = '42501';
end;
$$;

-- When the last failed refund of an order or donation failed.
create function private.last_refund_failure(p_id uuid)
returns timestamptz
language sql
stable
security definer
set search_path = ''
as $$
  select greatest(
    (select max(coalesce(r.failed_at, r.updated_at)) from public.payment_refunds r
      where r.event_order_id = p_id and r.status in ('failed', 'canceled')),
    (select max(coalesce(r.failed_at, r.updated_at)) from public.payment_refunds r
      where r.donation_id = p_id and r.status in ('failed', 'canceled')))
$$;

revoke execute on function private.last_refund_failure(uuid) from public, anon, authenticated, service_role;

-- ─────────────── 2. what became of an order's payment ───────────────

alter table public.event_orders
  add column unseated_reason text
    check (unseated_reason in ('full', 'called_off', 'already_paid')),
  add column seated_at timestamptz;

comment on column public.event_orders.unseated_reason is
  'Why this order''s payment bought no seat and goes back. NULL for an order '
  'that had its seat (decisions § 3422).';
comment on column public.event_orders.seated_at is
  'When the webhook wrote the seat. The seat row can be deleted by the buyer; '
  'this stays (decisions § 3422).';

-- A NULL means the payment never bought a place, so the ones that did say so.
update public.event_orders o
   set seated_at = coalesce(o.paid_at, o.created_at)
 where o.status in ('paid', 'partially_refunded')
   and exists (
     select 1 from public.event_attendees a
      where a.order_id = o.id and a.status <> 'waitlisted');

-- ─────────────── 3. the list, its alert, and settling an entry ───────────────

-- Three days is how long Stripe retries a delivery, and how long the hourly
-- sweep gets before a refund counts as stuck. A bank debit can stay pending for
-- up to 14 days and is not a problem until then.
create function public.payment_problems()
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
           case u.state
             when 'needs_person' then 'origin_unknown'
             when 'refund_failed' then 'refund_returned'
             else 'refund_stuck'
           end as reason,
           u.stripe_payment_intent_id, null::text as session_id,
           u.amount_cents, u.currency, u.state_changed_at as since
      from public.unmatched_payments u
     where u.state in ('needs_person', 'refund_failed')
        or (u.state = 'refund_due' and u.created_at < now() - interval '3 days')
    union all
    select o.id,
           case
             when o.status = 'refund_failed' then 'refund_returned'
             when o.status = 'pending' then 'no_outcome'
             when o.refund_owed_at is not null or x.event_id is not null then 'refund_stuck'
             else 'paid_without_seat'
           end,
           o.stripe_payment_intent_id, o.stripe_checkout_session_id,
           o.amount_cents, o.currency,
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
           case d.status when 'pending' then 'no_outcome' else 'refund_returned' end,
           d.stripe_payment_intent_id, d.stripe_checkout_session_id,
           d.amount_cents, d.currency,
           case d.status when 'pending' then d.created_at else coalesce(private.last_refund_failure(d.id), d.refunded_at, d.created_at) end
      from public.donations d
     where d.status = 'refund_failed'
        or (d.status = 'pending'
            and d.stripe_checkout_session_id is not null
            and d.created_at < now() - interval '14 days')
  )
  select f.id, f.reason, f.stripe_payment_intent_id, f.session_id, f.amount_cents, f.currency, f.since
    from found f
   where not exists (
     select 1 from public.payment_problem_settlements s
      where s.problem_id = f.id
        -- Whoever settles has looked at Stripe, so every failure before then is
        -- settled, whatever the entry was called and whenever we heard of it. A
        -- bank can send back a later refund too, and that one is not.
        and case when f.reason = 'refund_returned'
              then s.reason <> 'no_outcome' and s.settled_at >= f.since
              else s.reason = f.reason end)
   order by f.since
$$;

revoke execute on function public.payment_problems() from public, anon, authenticated;
grant execute on function public.payment_problems() to service_role;

comment on function public.payment_problems() is
  'Every payment a person has to look at, oldest first (decisions § 3422): '
  'origin_unknown, refund_stuck, refund_returned, paid_without_seat, no_outcome. '
  'What to do for each is in club_events.md § Payments that need a person. '
  'Service-role only.';

create function public.payment_problems_summary()
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  with b as (
    select p.reason, count(*) as n, min(p.since) as oldest
      from public.payment_problems() p group by p.reason
  )
  select jsonb_build_object(
    'alerting',      count(*) > 0,
    'problem_count', coalesce(sum(b.n), 0),
    'by_reason',     coalesce(jsonb_object_agg(b.reason, b.n), '{}'::jsonb),
    'oldest_age_s',  coalesce(extract(epoch from now() - min(b.oldest))::bigint, 0),
    'checked_at',    now()
  )
  from b;
$$;

revoke execute on function public.payment_problems_summary() from public, anon, authenticated;
grant execute on function public.payment_problems_summary() to service_role;

comment on function public.payment_problems_summary() is
  'Counts of payment_problems() for the observability scraper: numbers and '
  'reasons only. Route the scraper on alerting = true (decisions § 3422).';

create function public.settle_payment_problem(p_problem_id uuid, p_reason text, p_note text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if not exists (
    select 1 from public.payment_problems() p
     where p.problem_id = p_problem_id and p.reason = p_reason
  ) then
    raise exception 'payment_problem_not_found' using errcode = 'P0002';
  end if;
  insert into public.payment_problem_settlements (problem_id, reason, note)
  values (p_problem_id, p_reason, p_note);
end;
$$;

revoke execute on function public.settle_payment_problem(uuid, text, text) from public, anon, authenticated;
grant execute on function public.settle_payment_problem(uuid, text, text) to service_role;

comment on function public.settle_payment_problem(uuid, text, text) is
  'Take one entry off payment_problems() with a note of what was done. The same '
  'payment is listed again if a different problem follows (decisions § 3422).';

select cron.schedule(
  'payment-problems-alert',
  '41 * * * *',
  $$select private.raise_when_alerting('payment-problems-alert', s, (s ->> 'alerting')::boolean) from public.payment_problems_summary() s$$
);

-- A person who settled a debt may have paid it another way, so nothing refunds it
-- by itself again. Only `no_outcome` says nothing about money that came later.
create function private.payment_settled_by_hand(p_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1 from public.payment_problem_settlements s
     where s.problem_id = p_id and s.reason <> 'no_outcome')
$$;

revoke execute on function private.payment_settled_by_hand(uuid) from public, anon, authenticated;
grant execute on function private.payment_settled_by_hand(uuid) to service_role;

-- Body from 20280628100000 minus the ones settled by hand.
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
    and not private.payment_settled_by_hand(o.id)
  order by random()
  limit greatest(least(coalesce(p_limit, 0), 100), 0)
$$;

-- What events-refund-sweep refunds besides event_orders_owed_refund.
create function public.unmatched_refunds_due(p_limit integer)
returns table (record_id uuid, stripe_payment_intent_id text)
language sql
volatile
security definer
set search_path = ''
as $$
  select coalesce(u.record_id, u.id), u.stripe_payment_intent_id
    from public.unmatched_payments u
   where u.state = 'refund_due'
     and not private.payment_settled_by_hand(u.id)
   order by random()
   limit greatest(least(coalesce(p_limit, 0), 100), 0)
$$;

revoke execute on function public.unmatched_refunds_due(integer) from public, anon, authenticated;
grant execute on function public.unmatched_refunds_due(integer) to service_role;

comment on function public.unmatched_refunds_due(integer) is
  'Payments with no order row that are still to be refunded, for '
  'events-refund-sweep (decisions § 3422). Service-role only.';

-- Body from 20270726000001 plus the unmatched payments.
create or replace function public.invoke_event_refund_sweep()
returns bigint
language plpgsql
security definer
set search_path = public
as $$
declare
  v_url text;
  v_secret text;
begin
  select decrypted_secret into v_url
  from vault.decrypted_secrets where name = 'event_refund_sweep_url';
  select decrypted_secret into v_secret
  from vault.decrypted_secrets where name = 'cron_secret';
  if v_url is null or v_secret is null then
    return null;
  end if;

  perform 1 from public.event_orders_owed_refund(1);
  if not found then
    perform 1 from public.unmatched_refunds_due(1);
    if not found then
      return null;
    end if;
  end if;

  return net.http_post(
    url := v_url,
    body := '{}'::jsonb,
    headers := jsonb_build_object(
      'Authorization', 'Bearer ' || v_secret,
      'Content-Type', 'application/json'
    ),
    timeout_milliseconds := 150000
  );
end;
$$;

-- ─────────────── 4. erasing an account ───────────────

-- Body from 20280628100000 plus the erasure of the host, whose foreign key takes
-- the id off in GoTrue's own session.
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
     and to_jsonb(new) - 'instance_start' = to_jsonb(old) - 'instance_start' then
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

-- An order goes only with its event or its buyer. Money already owed back stays
-- owed either way, and so does a payment that never bought its place. A place on
-- a date that has not happened is owed back when the event is what went; a buyer
-- who erases their own account is not refunded by that, as leaving the event is
-- not. A refund already made is remembered, so one the bank sends back has
-- something to reopen.
--
-- The new row takes the id of the old one, so a settlement goes with the debt.
create function private.keep_owed_payment()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_buyer_stays boolean;
  v_owed_before boolean;
  v_state text;
begin
  if old.stripe_payment_intent_id is null then
    return old;
  end if;
  if old.status in ('refunded', 'refund_failed') then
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
    end if;
  end if;
  if v_state is null
     or (v_state = 'refunded' and old.refunded_at < now() - interval '180 days') then
    return old;
  end if;

  insert into public.unmatched_payments
    (id, stripe_payment_intent_id, reason, state, record_id, amount_cents, currency, state_changed_at, refunded_at, failed_refund_ids)
  values (old.id, old.stripe_payment_intent_id, 'record_deleted', v_state, old.id,
          old.amount_cents, old.currency,
          case v_state
            when 'refund_due' then now()
            when 'refunded' then coalesce(old.refunded_at, now())
            else coalesce(private.last_refund_failure(old.id), old.refunded_at, now())
          end,
          case when v_state = 'refunded' then old.refunded_at end,
          -- A failure after the refund of a `refunded` row has been recorded and not
          -- acted on yet, so it is still news.
          array(
            select r.stripe_refund_id from public.payment_refunds r
             where old.id in (r.event_order_id, r.donation_id) and r.status in ('failed', 'canceled')
               and (v_state <> 'refunded' or coalesce(r.failed_at, r.updated_at) < old.refunded_at)))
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

revoke execute on function private.keep_owed_payment() from public, anon, authenticated, service_role;

create trigger event_orders_keep_owed_payment
  before delete on public.event_orders
  for each row execute function private.keep_owed_payment();

create trigger donations_keep_owed_payment
  before delete on public.donations
  for each row execute function private.keep_owed_payment();

create function public.purge_finished_unmatched_payments()
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_count integer;
begin
  delete from public.unmatched_payments u
   where (u.state = 'refunded' and u.state_changed_at < now() - interval '180 days')
      or (u.state <> 'refunded' and exists (
        -- Settled as payment_problems() reads it: this problem, and this bounce.
        select 1 from public.payment_problem_settlements s
         where s.problem_id = u.id
           and s.settled_at < now() - interval '180 days'
           and case u.state
                 when 'refund_failed' then s.settled_at >= u.state_changed_at
                 when 'needs_person' then s.reason = 'origin_unknown'
                 else s.reason = 'refund_stuck' end));
  get diagnostics v_count = row_count;
  return v_count;
end;
$$;

revoke execute on function public.purge_finished_unmatched_payments() from public, anon, authenticated;
grant execute on function public.purge_finished_unmatched_payments() to service_role;

comment on function public.purge_finished_unmatched_payments() is
  'Forget payments without an order 180 days after they were refunded, when no '
  'bank can send the refund back any more, or settled by a person (decisions § 3422). Daily, service-role only.';

select cron.schedule(
  'purge-finished-unmatched-payments',
  '33 5 * * *',
  $$select public.purge_finished_unmatched_payments()$$
);

-- Body from 20280628110000 with the orders counted as the donations are.
create or replace function public.guard_paid_event_delete()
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
     or (v_role = '' and session_user in ('postgres', 'supabase_admin', 'supabase_auth_admin')) then
    return old;
  end if;

  perform 1 from fundraisers f where f.event_id = old.id for update;
  if exists (
    select 1 from event_orders o
    where o.event_id = old.id
      and (o.created_at > now() - interval '30 days'
           or (o.status not in ('failed', 'canceled')
               and (o.status <> 'pending' or o.stripe_checkout_session_id is not null)))
  ) or exists (
    select 1 from fundraisers f
    where f.event_id = old.id
      and private.fundraiser_took_money(f.id)
  ) then
    raise exception 'paid_event_has_orders'
      using errcode = 'P0001',
            hint = 'An event that has taken payments keeps its records. Cancel it '
                   'through the events-cancel function instead, which refunds '
                   'its registrants.';
  end if;
  return old;
end;
$$;

-- ─────────────── 5. telling the buyer ───────────────

-- The buyer's latest payment for this date that bought no place, or whose date
-- was called off. Nothing once they hold a place for the date, except a payment
-- they made on top of it. A refund the bank sent back has its own message.
create function public.my_returned_payment(p_event_id uuid, p_instance_start timestamptz)
returns table (reason text, amount_cents integer, currency text)
language sql
stable
security definer
set search_path = ''
as $$
  with mine as (
    select o.*,
           o.status in ('paid', 'partially_refunded')
             and o.refund_owed_at is null and o.refund_initiated_at is null as live
      from public.event_orders o
     where o.buyer_user_id = (select auth.uid())
       and o.event_id = p_event_id
       and o.instance_start = p_instance_start
  ),
  returned as (
    select coalesce(m.unseated_reason, 'called_off') as reason,
           m.amount_cents, m.currency, m.refund_owed_at as at
      from mine m
     where m.refund_owed_at is not null
       and m.status in ('paid', 'partially_refunded', 'refunded')
       and (m.unseated_reason is not null
            -- Refunded by the host's cancel, not by the buyer's own before it.
            -- The function's clock and the database's can differ by a little.
            or exists (
              select 1 from public.event_exceptions x
               where x.event_id = m.event_id
                 and x.instance_start = m.instance_start
                 and m.refund_owed_at >= x.cancelled_at - interval '1 minute'))
    union all
    select 'already_paid', u.amount_cents, u.currency, u.created_at
      from public.unmatched_payments u
      join mine m on m.id = u.record_id
     where u.reason = 'second_payment'
       and u.state in ('refund_due', 'refunded')
       and u.amount_cents is not null and u.currency is not null
  )
  select r.reason, r.amount_cents, r.currency
    from returned r
   where r.reason = 'already_paid' or not exists (select 1 from mine m where m.live)
   order by r.at desc
   limit 1
$$;

revoke execute on function public.my_returned_payment(uuid, timestamptz) from public, anon;
grant execute on function public.my_returned_payment(uuid, timestamptz) to authenticated, service_role;

comment on function public.my_returned_payment(uuid, timestamptz) is
  'Why the caller''s own payment for this date is going back, and how much: '
  'full, called_off or already_paid. At most one row (decisions § 3422).';

alter table public.notifications drop constraint notifications_kind_check;
alter table public.notifications
  add constraint notifications_kind_check
  check (
    kind in (
      'kudos', 'comment', 'comment_reply', 'follow',
      'event_rsvp', 'event_cancel', 'plan_update', 'message',
      'club_post', 'run_completed', 'event_reminder', 'plan_assigned',
      'achievement', 'challenge_complete', 'content_hidden',
      'data_export_ready', 'refund_failed', 'event_waitlist_slot',
      'follow_request',
      'reaction', 'comment_like', 'mention',
      'workout_reminder',
      'plan_ai_edit',
      'personal_record',
      'club_join_request', 'club_join_approved', 'event_updated',
      'plan_change_request', 'plan_change_decision',
      'club_verification',
      'race_starting_soon', 'race_start_moved',
      'course_alert',
      'organiser_dispute',
      'park_course_report',
      'group_invite',
      'park_course_month_closed',
      'effort_off_board', 'effort_back_on_board',
      'data_export_failed',
      'policy_notice',
      'data_export_expired',
      'strava_run_removed',
      'payment_returned'
    )
  )
  not valid;

-- A called-off date already has its message: event_cancel with refunded = true,
-- from notify_event_cancel or notify_event_cancel_late_payer.
create function public.notify_payment_returned_order()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into public.notifications (user_id, kind, event_id, event_instance_start)
  values (new.buyer_user_id, 'payment_returned', new.event_id, new.instance_start);
  return null;
end;
$$;

create trigger notify_payment_returned_order
  after update of unseated_reason on public.event_orders
  for each row
  when (old.unseated_reason is null and new.unseated_reason in ('full', 'already_paid'))
  execute function public.notify_payment_returned_order();

-- Only a second payment we return names an order that still has a buyer.
create function public.notify_payment_returned_unmatched()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into public.notifications (user_id, kind, event_id, event_instance_start)
  select o.buyer_user_id, 'payment_returned', o.event_id, o.instance_start
    from public.event_orders o
   where o.id = new.record_id;
  return null;
end;
$$;

create trigger notify_payment_returned_unmatched
  after insert on public.unmatched_payments
  for each row
  when (new.reason = 'second_payment' and new.state = 'refund_due')
  execute function public.notify_payment_returned_unmatched();

revoke execute on function public.notify_payment_returned_order() from public, anon, authenticated;
revoke execute on function public.notify_payment_returned_unmatched() from public, anon, authenticated;
