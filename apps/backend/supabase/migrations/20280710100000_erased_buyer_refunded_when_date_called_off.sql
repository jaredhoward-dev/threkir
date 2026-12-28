-- A date called off after a buyer erased their account still pays them back, and so
-- does one whose missing seat a person had settled (decisions § 3477).
--
--   1. The delete of an order leaves its payment in unmatched_payments (§ 3440)
--      and did not say which date it paid for, so a later cancel could not find
--      it. The row now keeps the event and the date, and still nothing about the
--      person. Both are dropped once the money goes back, or a person says it has.
--   2. Calling the date off, or deleting the event before it, marks the payment
--      owed. events-cancel refunds it in the same request and the sweep does
--      otherwise. An edit moves it or lists it as it does an order.
--   3. Settling a payment as `paid_without_seat` no longer keeps a refund off it
--      when the date is called off later. Money already back another way is
--      settled as `refund_returned`, as for a dropped date (§ 3467).
--   4. An order whose dropped date a person had settled is kept as a dropped date
--      too, since the drop. Kept as a payment that stands, the next edit of the
--      schedule marked it again and listed it as owed (§ 3503).
--   5. A partial refund heard while the date is dropped is remembered, so the
--      record is kept 180 days from it once the date is back (§ 3503).
--
-- Rows from before this migration name no date. No live payment exists yet.
--
-- ── Locks (docs/backend/migration_locks.md) ──
-- Three nullable ADD COLUMNs and an index on unmatched_payments, a small table with
-- no live payment in it. CREATE TRIGGER takes SHARE ROW EXCLUSIVE on
-- event_exceptions, events and unmatched_payments for a catalogue change. The rest
-- is function DDL; no signature changes.

set local lock_timeout = '5s';

-- ─────────────── 1. the date a payment was for ───────────────

alter table public.unmatched_payments
  add column event_id uuid,
  add column instance_start timestamptz,
  add column part_refunded_at timestamptz;

create index unmatched_payments_event_date
  on public.unmatched_payments (event_id, instance_start) where event_id is not null;

comment on column public.unmatched_payments.event_id is
  'The event a deleted order paid for, while its payment could still be owed back '
  'because the date is called off. NULL once it went back. No FK: the event can go '
  'in the same statement as the order (decisions § 3477).';
comment on column public.unmatched_payments.instance_start is
  'The date of event_id the deleted order paid for (decisions § 3477).';
comment on column public.unmatched_payments.part_refunded_at is
  'When the last partial refund of this payment was made. The bank can send that '
  'part back, so the record is kept 180 days from here (decisions § 3503).';
comment on table public.unmatched_payments is
  'Stripe payments no event order or donation describes (decisions § 3422, § 3440). '
  'Written by stripe-events-webhook, and by the delete of a paid order or donation. '
  'A `refunded` row with no refunded_at is a payment that stands. Holds no user id: '
  'record_id is the order or donation the payment named, which may be gone, so it '
  'has no FK, and event_id and instance_start say only which date it was for '
  '(decisions § 3477).';

create function private.forget_returned_payment_date()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  -- A standing payment is `refunded` too, so having left `refund_due` or having a
  -- refund time is what says the money went.
  if new.state = 'refund_failed'
     or (new.state = 'refunded' and (old.state = 'refund_due' or new.refunded_at is not null)) then
    new.event_id := null;
    new.instance_start := null;
  end if;
  return new;
end;
$$;

revoke execute on function private.forget_returned_payment_date() from public, anon, authenticated, service_role;

create trigger unmatched_payments_forget_date
  before update on public.unmatched_payments
  for each row
  when (old.event_id is not null)
  execute function private.forget_returned_payment_date();

-- Body from 20280705100000 plus the date. An order that goes with its event before
-- its date is owed back even when its buyer goes in the same statement.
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
  v_event_stays boolean;
  v_event_id uuid;
  v_instance_start timestamptz;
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
    v_event_stays := exists (select 1 from public.events e where e.id = old.event_id);
    v_owed_before := old.refund_owed_at is not null or old.refund_initiated_at is not null
      or exists (
        select 1 from public.event_exceptions x
         where x.event_id = old.event_id and x.instance_start = old.instance_start);
    if v_owed_before
       or ((v_buyer_stays or not v_event_stays) and old.instance_start > now())
       or (old.seated_at is null
           and not private.payment_settled_by_hand(old.id)
           and not exists (
             select 1 from public.event_attendees a
              where a.order_id = old.id and a.status <> 'waitlisted')) then
      v_state := 'refund_due';
    elsif old.date_dropped_at is not null then
      -- One a person settled stays off the list by its settlement.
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
  -- Which date it paid for, while calling that date off would still owe it back.
  if tg_table_name = 'event_orders'
     and v_state in ('refunded', 'needs_person')
     and old.status in ('paid', 'partially_refunded') then
    if v_event_stays and not exists (
      select 1 from public.payment_problem_settlements s
       where s.problem_id = old.id and s.reason in ('refund_stuck', 'refund_returned')) then
      v_event_id := old.event_id;
      v_instance_start := old.instance_start;
    end if;
  end if;

  insert into public.unmatched_payments
    (id, stripe_payment_intent_id, reason, state, record_id, amount_cents, currency, state_changed_at, refunded_at, failed_refund_ids, failed_refund_at, failed_refund_cents, event_id, instance_start)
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
             order by r.stripe_refund_id),
          v_event_id, v_instance_start)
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

-- ─────────────── 2. what calls a date off ───────────────

-- Marks what an erased buyer paid for a date that is called off. The sweep asks
-- for every event, because an erasure and a cancel under way together cannot see
-- each other.
create function private.owe_retained_payments(p_event_id uuid)
returns void
language sql
volatile
security definer
set search_path = ''
as $$
  update public.unmatched_payments u
     set state = 'refund_due', state_changed_at = now()
   where u.event_id is not null
     and (p_event_id is null or u.event_id = p_event_id)
     and u.state in ('refunded', 'needs_person')
     and exists (
       select 1 from public.event_exceptions x
        where x.event_id = u.event_id and x.instance_start = u.instance_start)
$$;

revoke execute on function private.owe_retained_payments(uuid) from public, anon, authenticated, service_role;

create function private.owe_retained_payments_of_date()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform private.owe_retained_payments(new.event_id);
  return null;
end;
$$;

revoke execute on function private.owe_retained_payments_of_date() from public, anon, authenticated, service_role;

create trigger event_exceptions_owe_retained_payments
  after insert on public.event_exceptions
  for each row execute function private.owe_retained_payments_of_date();

-- As keep_owed_payment does for an order the event takes with it.
create function private.owe_retained_payments_of_deleted_event()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  update public.unmatched_payments u
     set state = 'refund_due', state_changed_at = now()
   where u.event_id = old.id
     and u.instance_start > now()
     and u.state in ('refunded', 'needs_person');
  update public.unmatched_payments u
     set event_id = null, instance_start = null
   where u.event_id = old.id;
  return old;
end;
$$;

revoke execute on function private.owe_retained_payments_of_deleted_event() from public, anon, authenticated, service_role;

create trigger events_owe_retained_payments
  before delete on public.events
  for each row execute function private.owe_retained_payments_of_deleted_event();

-- Body from 20280708110000 after marking what a cancel could not see.
create or replace function public.unmatched_refunds_due(p_limit integer)
returns table (record_id uuid, stripe_payment_intent_id text)
language sql
volatile
security definer
set search_path = ''
as $$
  select private.owe_retained_payments(null);
  select coalesce(u.record_id, u.id), u.stripe_payment_intent_id
    from public.unmatched_payments u
   where u.state = 'refund_due'
     and not private.refund_settled_by_hand(u.id)
   order by random()
   limit greatest(least(coalesce(p_limit, 0), 100), 0)
$$;

-- Body from 20280628100000 plus the payments of erased buyers.
create or replace function private.move_rescheduled_event_rows()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_now       timestamptz := now();
  v_delta     interval := new.starts_at - old.starts_at;
  v_same_rule boolean :=
        old.recurrence_freq  is not distinct from new.recurrence_freq
    and old.recurrence_byday is not distinct from new.recurrence_byday
    and old.recurrence_until is not distinct from new.recurrence_until
    and old.recurrence_count is not distinct from new.recurrence_count
    and old.timezone         is not distinct from new.timezone;
  v_keys      timestamptz[];
  v_old       timestamptz[] := '{}';
  v_new       timestamptz[] := '{}';
  v_old_first int;
  v_new_first int;
  v_shift     int := 0;
  v_from      timestamptz[] := '{}';
  v_to        timestamptz[] := '{}';
  v_pair      record;
  v_refused   text[] := '{}';
begin
  select array_agg(distinct k order by k) into v_keys from (
              select instance_start k from public.event_pricing where event_id = new.id and instance_start >= v_now
    union all select instance_start from public.event_orders where event_id = new.id and instance_start >= v_now
    union all select instance_start from public.unmatched_payments where event_id = new.id and instance_start >= v_now
    union all select instance_start from public.event_exceptions where event_id = new.id and instance_start >= v_now
    union all select instance_start from public.race_sessions where event_id = new.id and instance_start >= v_now
    union all select instance_start from public.event_attendees where event_id = new.id and instance_start >= v_now
    union all select instance_start from public.event_results where event_id = new.id and instance_start >= v_now
    union all select instance_start from public.checkpoint_crossings where event_id = new.id and instance_start >= v_now
    union all select instance_start from public.race_pings where event_id = new.id and instance_start >= v_now
    union all select event_instance_start from public.run_photos where event_id = new.id and event_instance_start >= v_now
    union all select event_instance_start from public.club_posts where event_id = new.id and event_instance_start >= v_now
    union all select event_instance_start from public.notifications where event_id = new.id and event_instance_start >= v_now
  ) s;
  if v_keys is null then
    return null;
  end if;

  if old.recurrence_freq is not null and old.timezone is null and new.timezone is null then
    select coalesce(array_agg(m.from_at), '{}'), coalesce(array_agg(m.to_at), '{}')
      into v_from, v_to
      from private.legacy_series_moves(old, new, v_keys, v_now) m
     where m.from_at <> m.to_at;
  else
    if old.recurrence_freq is null then
      v_old := array[old.starts_at];
      v_new := array[new.starts_at];
    elsif old.timezone is not null and (new.recurrence_freq is null or new.timezone is not null) then
      v_old := array(select private.recurrence_occurrences(
        old.starts_at, old.recurrence_freq, old.recurrence_byday, old.recurrence_until,
        old.recurrence_count, private.recurrence_zone(old.timezone),
        '-infinity', v_keys[cardinality(v_keys)]));
      v_new := array(select private.recurrence_occurrences(
        new.starts_at, new.recurrence_freq, new.recurrence_byday, new.recurrence_until,
        new.recurrence_count, private.recurrence_zone(coalesce(new.timezone, old.timezone)),
        '-infinity',
        greatest(v_keys[cardinality(v_keys)], new.starts_at)
          + greatest(v_delta, -v_delta) + interval '400 days'));

      select min(o.i) into v_old_first
        from unnest(v_old) with ordinality as o(at, i) where o.at >= v_now;
      select min(o.i) into v_new_first
        from unnest(v_new) with ordinality as o(at, i) where o.at >= v_now;

      select c.k into v_shift
        from (values (0, 0), (v_new_first - v_old_first, 1)) as c(k, pref)
       where c.k is not null
       order by (select sum(case when o.i + c.k between 1 and cardinality(v_new)
                                 then abs(extract(epoch from v_new[o.i + c.k] - o.at))
                                 else 31 * 86400 end)
                   from unnest(v_old) with ordinality as o(at, i)
                  where o.at = any (v_keys)),
                c.pref desc
       limit 1;
    end if;

    select coalesce(array_agg(p.from_at), '{}'), coalesce(array_agg(p.to_at), '{}')
      into v_from, v_to
      from (
        select o.at as from_at, v_new[o.i + v_shift] as to_at
          from unnest(v_old) with ordinality as o(at, i)
         where o.at = any (v_keys)
           and o.i + v_shift between 1 and cardinality(v_new)
        union all
        select k, k + v_delta
          from unnest(v_keys) k
         where v_same_rule
           and not (k = any (v_old))
      ) p
     where p.from_at <> p.to_at;
  end if;

  if cardinality(v_from) = 0 then
    return null;
  end if;

  perform set_config('threkir.event_reschedule', new.id::text, true);
  -- Up-moves from the latest down, down-moves from the earliest up, as the
  -- § 1918 remap orders them: a key's rows only ever move onto a key whose own
  -- rows have already left it.
  for v_pair in
    select f.at as from_at, v_to[f.i] as to_at
      from unnest(v_from) with ordinality as f(at, i)
     order by (v_to[f.i] > f.at) desc,
              case when v_to[f.i] > f.at then f.at end desc,
              f.at asc
  loop
    v_refused := private.recurrence_move_key(new.id, v_pair.from_at, v_pair.to_at, v_refused);
  end loop;
  perform set_config('threkir.event_reschedule', '', true);

  if cardinality(v_refused) > 0 then
    raise exception 'event % cannot move: % of its upcoming rows could not follow it (%)',
      new.id, cardinality(v_refused), array_to_string(v_refused, '; ')
      using errcode = 'check_violation';
  end if;
  return null;
end;
$$;

-- Body from 20270808000011 plus the payments of erased buyers.
create or replace function private.recurrence_move_key(
  p_event_id uuid,
  p_from     timestamptz,
  p_to       timestamptz,
  inout p_refused text[]
)
language plpgsql
volatile
set search_path = ''
as $$
begin
  begin
    update public.event_pricing p set instance_start = p_to
     where p.event_id = p_event_id and p.instance_start = p_from
       and not exists (select 1 from public.event_pricing q
                        where q.event_id = p_event_id and q.instance_start = p_to);
  exception when others then
    p_refused := p_refused || ('event_pricing: ' || sqlerrm);
  end;

  begin
    update public.event_orders o set instance_start = p_to
     where o.event_id = p_event_id and o.instance_start = p_from;
  exception when others then
    p_refused := p_refused || ('event_orders: ' || sqlerrm);
  end;

  begin
    update public.unmatched_payments u set instance_start = p_to
     where u.event_id = p_event_id and u.instance_start = p_from;
  exception when others then
    p_refused := p_refused || ('unmatched_payments: ' || sqlerrm);
  end;

  begin
    update public.event_exceptions x set instance_start = p_to
     where x.event_id = p_event_id and x.instance_start = p_from
       and not exists (select 1 from public.event_exceptions q
                        where q.event_id = p_event_id and q.instance_start = p_to);
  exception when others then
    p_refused := p_refused || ('event_exceptions: ' || sqlerrm);
  end;

  begin
    update public.race_sessions s set instance_start = p_to
     where s.event_id = p_event_id and s.instance_start = p_from
       and not exists (select 1 from public.race_sessions q
                        where q.event_id = p_event_id and q.instance_start = p_to);
  exception when others then
    p_refused := p_refused || ('race_sessions: ' || sqlerrm);
  end;

  begin
    update public.event_attendees a set instance_start = p_to
     where a.event_id = p_event_id and a.instance_start = p_from
       and not exists (select 1 from public.event_attendees q
                        where q.event_id = p_event_id and q.user_id = a.user_id
                          and q.instance_start = p_to);
  exception when others then
    p_refused := p_refused || ('event_attendees: ' || sqlerrm);
  end;

  begin
    update public.event_results r set instance_start = p_to
     where r.event_id = p_event_id and r.instance_start = p_from
       and not exists (select 1 from public.event_results q
                        where q.event_id = p_event_id and q.instance_start = p_to
                          and ((r.user_id is not null and q.user_id = r.user_id)
                               or (r.bib is not null and q.bib = r.bib)));
  exception when others then
    p_refused := p_refused || ('event_results: ' || sqlerrm);
  end;

  begin
    update public.checkpoint_crossings c set instance_start = p_to
     where c.event_id = p_event_id and c.instance_start = p_from
       and not exists (select 1 from public.checkpoint_crossings q
                        where q.event_id = p_event_id and q.checkpoint_id = c.checkpoint_id
                          and q.instance_start = p_to
                          and ((c.user_id is not null and q.user_id = c.user_id)
                               or (c.bib is not null and q.bib = c.bib)));
  exception when others then
    p_refused := p_refused || ('checkpoint_crossings: ' || sqlerrm);
  end;

  begin
    update public.race_pings g set instance_start = p_to
     where g.event_id = p_event_id and g.instance_start = p_from;
  exception when others then
    p_refused := p_refused || ('race_pings: ' || sqlerrm);
  end;

  begin
    update public.run_photos rp set event_instance_start = p_to
     where rp.event_id = p_event_id and rp.event_instance_start = p_from;
  exception when others then
    p_refused := p_refused || ('run_photos: ' || sqlerrm);
  end;

  begin
    update public.club_posts cp set event_instance_start = p_to
     where cp.event_id = p_event_id and cp.event_instance_start = p_from;
  exception when others then
    p_refused := p_refused || ('club_posts: ' || sqlerrm);
  end;

  begin
    update public.notifications n set event_instance_start = p_to
     where n.event_id = p_event_id and n.event_instance_start = p_from
       and not (n.kind = 'event_reminder' and exists (
         select 1 from public.notifications q
          where q.kind = 'event_reminder' and q.user_id = n.user_id
            and q.event_id = p_event_id and q.event_instance_start = p_to));
  exception when others then
    p_refused := p_refused || ('notifications: ' || sqlerrm);
  end;
end;
$$;

-- Body from 20280701100100 plus the payments of erased buyers, listed as a dropped
-- date like an order.
create or replace function private.stamp_orders_of_dropped_dates()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  -- The write lock_event_order_status lets an organiser's edit make.
  perform set_config('threkir.event_reschedule', new.id::text, true);
  update public.event_orders o
     set date_dropped_at = case when c.on_schedule then null else now() end
    from (
      select e.id, private.is_event_occurrence(e.event_id, e.instance_start) as on_schedule
        from public.event_orders e
       where e.event_id = new.id
         and e.status in ('paid', 'partially_refunded')
         and (e.instance_start > now() or e.date_dropped_at is not null)
    ) c
   where o.id = c.id
     and c.on_schedule = (o.date_dropped_at is not null);
  perform set_config('threkir.event_reschedule', '', true);
  update public.unmatched_payments u
     set state = case when c.on_schedule then 'refunded' else 'needs_person' end,
         -- Back on, it is kept as long as if the date had never gone.
         state_changed_at = case when c.on_schedule then greatest(u.created_at, u.part_refunded_at) else now() end
    from (
      select e.id, private.is_event_occurrence(e.event_id, e.instance_start) as on_schedule
        from public.unmatched_payments e
       where e.event_id = new.id
         and e.state in ('refunded', 'needs_person')
         and (e.instance_start > now() or e.state = 'needs_person')
    ) c
   where u.id = c.id
     and c.on_schedule = (u.state = 'needs_person');
  return null;
end;
$$;

-- ─────────────── 3. what a person settled ───────────────

-- Mirrors handSettlement in events-cancel/refund.ts.
create or replace function private.refund_settled_by_hand(p_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1 from public.payment_problem_settlements s
     where s.problem_id = p_id and s.reason not in ('no_outcome', 'date_dropped', 'paid_without_seat'))
$$;

-- Body from 20280708110000 minus the seats a person settled.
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
    -- Settled as seated by hand, and refused a seat by a delivery after that: a
    -- person's, until the date is called off.
    and not (o.unseated_reason in ('full', 'already_paid')
             and exists (
               select 1 from public.payment_problem_settlements s
                where s.problem_id = o.id and s.reason = 'paid_without_seat')
             and not exists (
               select 1 from public.event_exceptions x
                where x.event_id = o.event_id and x.instance_start = o.instance_start))
  order by random()
  limit greatest(least(coalesce(p_limit, 0), 100), 0)
$$;

-- Body from 20280708110000; a refund is stuck three days after it is owed, which
-- can now be long after the row was written.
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
        or (u.state = 'refund_due' and u.state_changed_at < now() - interval '3 days')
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
  -- Settled by themselves, these two say the buyer kept the payment.
  v_kept constant text[] := array['date_dropped', 'paid_without_seat'];
  v_listed text[] := array(
    select p.reason from public.payment_problems() p where p.problem_id = p_problem_id);
begin
  if p_reason = any (v_listed) then
    insert into public.payment_problem_settlements (problem_id, reason, note)
    values (p_problem_id, p_reason, p_note);
  elsif p_reason = 'refund_returned' and v_listed && v_kept then
    -- The money went back another way. Both rows: one takes the entry off, the
    -- other keeps every later refund off the payment.
    insert into public.payment_problem_settlements (problem_id, reason, note)
    select p_problem_id, r, p_note from unnest(v_listed || p_reason) r where r = any (v_kept || p_reason);
  elsif p_reason = 'refund_returned'
    and exists (select 1 from public.payment_problem_settlements s
                 where s.problem_id = p_problem_id and s.reason = any (v_kept))
    and not private.refund_settled_by_hand(p_problem_id) then
    -- Settled as kept first, then paid back in cash. A refund already owed is
    -- settled with it, or the purge would keep the row for ever.
    insert into public.payment_problem_settlements (problem_id, reason, note)
    select p_problem_id, p_reason, p_note
    union all
    select u.id, 'refund_stuck', p_note from public.unmatched_payments u
     where u.id = p_problem_id and u.state = 'refund_due';
  else
    raise exception 'payment_problem_not_found' using errcode = 'P0002';
  end if;
  if p_reason in ('refund_stuck', 'refund_returned') then
    update public.unmatched_payments u set event_id = null, instance_start = null
     where u.id = p_problem_id and u.event_id is not null;
  end if;
end;
$$;

comment on function public.settle_payment_problem(uuid, text, text) is
  'Take one entry off payment_problems() with a note of what was done. The same '
  'payment is listed again if a different problem follows (decisions § 3422). A '
  'date_dropped or paid_without_seat entry whose money went back outside Stripe is '
  'settled as refund_returned; settled as itself it is still refunded if the date '
  'is called off later (decisions § 3467, § 3477).';
