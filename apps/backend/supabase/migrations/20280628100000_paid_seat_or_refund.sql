-- A buyer who paid ends with a seat on the order's date or a refund
-- (decisions § 3406). Follows 20280626100000 (§ 3386).
--
--   1. webhook_events.processing_until. A webhook that reserves its event row
--      before the work loses the event if it dies in between: every retry is a
--      duplicate. stripe-events-webhook now reserves with a lease; NULL is
--      "done", which is what every other writer of the table still inserts.
--   2. event_orders.refund_owed_at. Written before every refund is tried,
--      whoever decided it: the sweep then lists the order until the money is
--      back, and it can never be given a seat. A called-off date is not enough
--      to list one by, because the host can put the date back on.
--      refund_attempt numbers the tries, because Stripe replays a saved error
--      under a used key for a day.
--   3. The seat guard. An order put on a seat must be live and for that date,
--      read under a lock: a reschedule or a refund landing mid-seat used to
--      leave the seat on the old date, or a seat with its money returned.
--      A seat another live order paid for is not taken over.
--   4. The order guard. An order written while the event is being moved waits
--      for the move; a buyer has one open checkout, or one live paid order,
--      per date.
--   5. No client writes event_orders. The buyer's refund stamp was the one
--      column they could (20270303_001); events-cancel writes it as the service
--      role and no released app ever wrote it, while a buyer who did would be
--      left paid with no seat.
--   6. A payment that arrives on an order already given up is told about a
--      called-off date like one that arrives on a pending order.
--   7. A series with no timezone moves by occurrence, not by adding the
--      start's delta. A monthly one from Jan 15 to Feb 15 moves 31 days, and
--      Feb 15 plus 31 days is no date of it, so the edit was refused; a weekly
--      one on Saturdays whose start moves to a Sunday is still on Saturdays.
--
-- ── Locks (docs/backend/migration_locks.md) ──
-- Three ADD COLUMNs, nullable or with a constant default: ACCESS EXCLUSIVE for
-- a catalogue change, no rewrite. refund_attempt's CHECK scans event_orders, a
-- small table, once. DROP POLICY takes the same lock on it. Replacing the
-- triggers takes SHARE ROW EXCLUSIVE on event_attendees and event_orders. The
-- rest is function DDL.

set local lock_timeout = '5s';

alter table public.webhook_events add column processing_until timestamptz;

comment on column public.webhook_events.processing_until is
  'While set, a worker holds this event until then and a retry must be told to '
  'come back; past it, the worker is presumed dead and the retry takes over. '
  'NULL: handled (decisions § 3406).';

alter table public.event_orders add column refund_owed_at timestamptz;

comment on column public.event_orders.refund_owed_at is
  'Set when it is decided that this order''s money goes back, before the refund '
  'is tried. event_orders_owed_refund lists the order until it lands '
  '(decisions § 3406).';

alter table public.event_orders
  add column refund_attempt integer not null default 0 check (refund_attempt >= 0);

comment on column public.event_orders.refund_attempt is
  'Which Stripe idempotency key the next refund uses. Moves on only after Stripe '
  'answered the last one with an error it saved (decisions § 3406).';

drop policy "buyer initiates refund on own paid order" on public.event_orders;

-- Body from 20271111000001 without the buyer's stamp: the organiser's move of an
-- order's date is now the one write a client request can cause.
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

create or replace trigger notify_event_cancel_late_payer
  after update of status on public.event_orders
  for each row
  when (old.status in ('pending', 'canceled', 'failed') and new.status = 'paid')
  execute function public.notify_event_cancel_late_payer();

comment on function public.notify_event_cancel_late_payer() is
  'Tell a buyer whose payment completed on an already-cancelled occurrence that '
  'it is being refunded: one refunded event_cancel row per buyer per '
  'occurrence, when an unpaid order becomes paid. decisions § 1852, § 3406.';

-- Body from 20270726000001 plus refund_owed_at.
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
  order by random()
  limit greatest(least(coalesce(p_limit, 0), 100), 0)
$$;

comment on function public.event_orders_owed_refund(integer) is
  'The refund reconciliation worklist (decisions 1839, 3406): charged event '
  'orders on a host-cancelled occurrence, or marked refund_owed_at, with no '
  'refund stamp or a stamp over a day old. Random order, capped at 100. '
  'Service-role only; events-refund-sweep reads it.';

-- Body from 20280626100000 plus the locked order check.
--
-- An insert may wait: it holds nothing the mover or a refund wants. An update
-- already holds its attendee row, which the mover wants while it holds the
-- order, so it does not wait: the statement fails and the webhook is retried.
create or replace function private.event_attendees_occurrence_guard()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_new_order boolean := new.order_id is not null;
begin
  if tg_op = 'UPDATE' then
    v_new_order := new.order_id is not null and new.order_id is distinct from old.order_id;
    if new.event_id = old.event_id then
      if new.instance_start = old.instance_start then
        if not v_new_order
           and (new.status = 'declined' or new.status is not distinct from old.status) then
          return null;
        end if;
      elsif coalesce(current_setting('threkir.event_reschedule', true), '') = new.event_id::text then
        return null;
      end if;
    end if;
  end if;

  if tg_op = 'INSERT' then
    perform 1 from public.events e where e.id = new.event_id for share;
  end if;

  if v_new_order then
    if tg_op = 'INSERT' then
      perform 1 from public.event_orders o where o.id = new.order_id for share;
    else
      perform 1 from public.event_orders o where o.id = new.order_id for share nowait;
      if old.order_id is not null and exists (
        select 1 from public.event_orders o
         where o.id = old.order_id
           and o.status in ('paid', 'partially_refunded')
           and o.refund_initiated_at is null
           and o.refund_owed_at is null
      ) then
        raise exception 'event_seat_already_paid'
          using errcode = 'check_violation';
      end if;
    end if;
    if not exists (
      select 1 from public.event_orders o
       where o.id = new.order_id
         and o.event_id = new.event_id
         and o.instance_start = new.instance_start
         and o.buyer_user_id = new.user_id
         and o.status in ('paid', 'partially_refunded')
         and o.refund_initiated_at is null
         and o.refund_owed_at is null
    ) then
      raise exception 'event_order_backs_no_seat_here'
        using errcode = 'check_violation',
              hint = 'The order is for another date, or its money is going back.';
    end if;
    return null;
  end if;

  if new.order_id is not null and exists (
    select 1 from public.event_orders o
     where o.id = new.order_id
       and o.event_id = new.event_id
       and o.instance_start = new.instance_start
       and o.buyer_user_id = new.user_id
  ) then
    return null;
  end if;

  if not private.is_event_occurrence(new.event_id, new.instance_start) then
    raise exception 'event_occurrence_not_found'
      using errcode = 'P0001',
            hint = 'The event has no occurrence at this time. Read it again for its current dates.';
  end if;
  return null;
end;
$$;

create or replace trigger event_attendees_occurrence_guard
  after insert or update of event_id, instance_start, status, order_id on public.event_attendees
  for each row execute function private.event_attendees_occurrence_guard();

-- Body from 20280626100000 plus the event lock and the one-open-order rule.
-- Only a hold (`pending` with a reserved_until) is held to that rule: it is
-- what checkout writes.
create or replace function private.enforce_event_order_occurrence()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if tg_op = 'INSERT' then
    perform 1 from public.events e where e.id = new.event_id for share;
  end if;
  if not private.is_event_occurrence(new.event_id, new.instance_start, false) then
    raise exception 'event order instance_start is not an occurrence of its event'
      using errcode = 'check_violation',
            constraint = 'event_orders_instance_is_occurrence';
  end if;
  if tg_op = 'INSERT' and private.rsvp_refused_by_block_for(
       new.event_id, new.instance_start, 'going', new.buyer_user_id) then
    raise exception 'event order buyer is blocked from this run'
      using errcode = 'insufficient_privilege';
  end if;
  if tg_op = 'INSERT' and new.status = 'pending' and new.reserved_until is not null then
    perform pg_advisory_xact_lock(hashtextextended(
      'event_order_open|' || new.event_id::text || '|' || new.buyer_user_id::text, 0));
    if exists (
      select 1 from public.event_orders o
       where o.event_id = new.event_id
         and o.buyer_user_id = new.buyer_user_id
         and o.instance_start = new.instance_start
         and ((o.status = 'pending' and o.reserved_until > clock_timestamp())
              or (o.status in ('paid', 'partially_refunded')
                  and o.refund_initiated_at is null
                  and o.refund_owed_at is null))
    ) then
      raise exception 'buyer already has an open or paid order for this date'
        using errcode = 'unique_violation',
              constraint = 'event_orders_one_open_per_buyer';
    end if;
  end if;
  return new;
end;
$$;

-- Where each upcoming key of a repeating series with no timezone goes when the
-- series is edited. Such a series is expanded in each reader's zone, so what its
-- weekdays and month days mean depends on that zone. It is expanded here in the
-- fixed-offset zone that explains most of the keys (a fixed offset keeps the UTC
-- time of day and only moves the local date), and each key is matched to the
-- nearest old date: an hour off is a clock change, and up to three days a
-- month-end clamp on the other side of midnight. Old dates pair with new ones by
-- index, shifted as private.move_rescheduled_event_rows shifts a series with a
-- timezone, and a key keeps its offset where the new series has that instant.
--
-- private.is_event_occurrence has the last word on every target, because the
-- order and RSVP triggers ask it too: a key with no date to go to is not
-- returned, so its rows stay where they are.
create function private.legacy_series_moves(
  p_old public.events, p_new public.events, p_keys timestamptz[], p_now timestamptz
)
returns table (from_at timestamptz, to_at timestamptz)
language plpgsql
stable
set search_path = ''
as $$
declare
  v_max   timestamptz := (select max(k) from unnest(p_keys) k);
  v_delta interval := p_new.starts_at - p_old.starts_at;
  v_near  numeric := 3600 + 86400 * case when p_old.recurrence_freq = 'monthly' then 3 else 1 end;
  v_zone  text;
  v_old   timestamptz[];
  v_new   timestamptz[];
  v_shift int;
begin
  select z.name into v_zone
    from unnest(array['UTC', 'Etc/GMT+5', 'Etc/GMT+8', 'Etc/GMT+12', 'Etc/GMT-10', 'Etc/GMT-14'])
         with ordinality as z(name, pref)
   order by (select count(*) from unnest(p_keys) key
              where exists (
                select 1 from private.recurrence_occurrences(
                  p_old.starts_at, p_old.recurrence_freq, p_old.recurrence_byday,
                  p_old.recurrence_until, p_old.recurrence_count, z.name,
                  '-infinity', v_max + interval '1 day') o(at)
                 where abs(extract(epoch from o.at - key)) <= 3600)) desc,
            z.pref
   limit 1;

  v_old := array(select private.recurrence_occurrences(
    p_old.starts_at, p_old.recurrence_freq, p_old.recurrence_byday,
    p_old.recurrence_until, p_old.recurrence_count, v_zone,
    '-infinity', v_max + interval '4 days'));
  v_new := array(select private.recurrence_occurrences(
    p_new.starts_at, p_new.recurrence_freq, p_new.recurrence_byday,
    p_new.recurrence_until, p_new.recurrence_count, v_zone,
    '-infinity',
    greatest(v_max, p_new.starts_at) + greatest(v_delta, -v_delta) + interval '400 days'));

  select c.k into v_shift
    from (values
      (0, 0),
      ((select min(o.i) from unnest(v_new) with ordinality as o(at, i) where o.at >= p_now)::int
       - (select min(o.i) from unnest(v_old) with ordinality as o(at, i) where o.at >= p_now)::int, 1)
    ) as c(k, pref)
   where c.k is not null
   order by (select sum(case when n.i + c.k between 1 and cardinality(v_new)
                             then abs(extract(epoch from v_new[n.i + c.k] - n.at))
                             else 31 * 86400 end)
               from unnest(p_keys) key
               cross join lateral (
                 select o.at, o.i from unnest(v_old) with ordinality as o(at, i)
                  order by abs(extract(epoch from o.at - key)) limit 1) n),
            c.pref desc
   limit 1;

  return query
  select k.key, t.at
    from unnest(p_keys) k(key)
    left join lateral (
      select o.at, o.i from unnest(v_old) with ordinality as o(at, i)
       where abs(extract(epoch from o.at - k.key)) <= v_near
       order by abs(extract(epoch from o.at - k.key)) limit 1) n on true
    cross join lateral (
      select c.at
        from (values
          (v_new[n.i + v_shift] + (k.key - n.at), 1),
          (v_new[n.i + v_shift], 2),
          -- A key on no date of the series follows the start, as a stray one
          -- does everywhere else.
          (case when n.i is null
                 and p_old.recurrence_freq  is not distinct from p_new.recurrence_freq
                 and p_old.recurrence_byday is not distinct from p_new.recurrence_byday
                 and p_old.recurrence_until is not distinct from p_new.recurrence_until
                 and p_old.recurrence_count is not distinct from p_new.recurrence_count
                then k.key + v_delta end, 3)
        ) as c(at, pref)
       where c.at is not null
         and private.is_event_occurrence(p_new.id, c.at, false)
       order by c.pref
       limit 1) t;
end;
$$;

revoke execute on function private.legacy_series_moves(
  public.events, public.events, timestamptz[], timestamptz)
  from public, anon, authenticated;

-- Body from 20271111000001 with a repeating series of no timezone split out.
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
