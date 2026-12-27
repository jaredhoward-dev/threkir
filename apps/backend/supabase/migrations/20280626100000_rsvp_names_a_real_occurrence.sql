-- An RSVP names a date its event has, and a block reaches the checkout
-- (decisions § 3386).
--
-- `event_attendees.instance_start` took any instant. A direct API insert for
-- 2099-01-01 03:17 on a one-off was accepted, and since a runner with an RSVP
-- ahead keeps a posted run's page after a block (20280618100000), one planted
-- before the block kept it open for as long as they liked.
--
-- ── 1. The guard ──
--
-- `event_attendees_occurrence_guard` raises `event_occurrence_not_found`
-- (P0001) for a row whose instant is not an occurrence of its event, whoever
-- writes it: a client, a definer function or the service role. The answer is
-- `private.is_event_occurrence`: recurrence_is_occurrence for a series with a
-- timezone, plus the UTC-clock instants old builds send while that transition
-- is open (§ 1918), and for a series with none the bounds and whole-day rule,
-- or section 5's for a monthly one.
--
--   * AFTER, not BEFORE. Row security has refused by then, so a stranger
--     cannot read a hidden event's dates off which error comes back, and an
--     upsert onto a row on file runs only the update arm. Raising undoes the
--     seat, the notice and the promotion the statement caused.
--   * Rows on file are not checked. On a date the event has since dropped a
--     row can be declined, deleted, re-sent unchanged and marked for
--     attendance; a changed answer other than declined is refused. That is
--     the rule for a called-off date (20280331100000).
--   * A called-off date is still one of the event's dates; that guard answers
--     for it.
--   * The reschedule mover carries every upcoming row, including one planted
--     on no date of the event, which it moves by the start's delta. It is let
--     through on the flag it already sets for the order ledger, or one bad
--     row would refuse every edit of the event.
--   * A seat bought on that date is let through. `event_orders` refused any
--     date the event did not have when it was sold; refusing the seat after
--     an edit would keep the money and give nothing.
--   * An insert takes the event row FOR SHARE first, a bought seat included:
--     its order may be moving under the same edit. The mover cannot see an
--     RSVP still being written, so one racing an edit would be left behind on
--     the old date: now the edit waits for it, or it waits and is refused.
--     Updates do not take it: they already hold their own row, which the
--     mover wants while it holds the event.
--
-- ── 2. Waitlist promotion ──
--
-- private.fill_event_seats leaves a date the event no longer has alone, as it
-- does a called-off one. The guard would otherwise refuse the promotion, and
-- with it the decline or delete that freed the seat.
--
-- ── 3. RSVPs planted before this ──
--
-- private.posted_run_blocked_for counts an RSVP only on a date the run has, so
-- a planted row no longer keeps a posted run open to a blocked runner. The
-- runner still reads and deletes the row through the own-row policy.
--
-- ── 4. A block at the checkout ──
--
-- A host owns their hidden host club and so can price a posted run through the
-- API once their payout account can charge. `events-checkout` asked only
-- whether the event was visible, which a held RSVP makes true, and the webhook
-- seats with the service role past the RSVP policies: a blocked runner could
-- buy the dates they were refused. The RSVP rule moves into a named-user
-- predicate the policies, the checkout and the order row all ask. The date the
-- runner already holds can still be paid for.
--
-- ── 5. A monthly series with no timezone ──
--
-- private.is_event_occurrence passed any instant inside the bounds of one, so
-- an RSVP for 2099-01-01 03:17 was still taken. Clients expand such a series in
-- each reader's own zone: starts_at's local day of month, clamped to the
-- month's end, at its local time of day. The day of month depends on the zone
-- only through which side of midnight the start falls, so
-- private.legacy_monthly_is_occurrence tries the up to three local dates it can
-- be somewhere on earth and allows the hour a clock change moves it, as the
-- weekly rule does. recurrence_count holds, as it does in every client. The
-- photo, race and order checks that ask the same function follow.
--
-- ── Locks (docs/backend/migration_locks.md) ──
-- CREATE TRIGGER takes SHARE ROW EXCLUSIVE on event_attendees for a catalogue
-- change: no scan, no rewrite, and existing rows are not checked. The rest is
-- function DDL. Per RSVP written: one row lock and one primary-key read of
-- events. No table changes; the one new public function adds an entry to the
-- generated TypeScript types and nothing to the Dart ones.

set local lock_timeout = '5s';

create function private.legacy_monthly_is_occurrence(
  p_starts_at timestamptz,
  p_count     int,
  p_instance  timestamptz
)
returns boolean
language plpgsql
immutable
set search_path = ''
as $$
declare
  v_start  timestamp := date_trunc('second', p_starts_at) at time zone 'UTC';
  v_at     timestamp := p_instance at time zone 'UTC';
  v_tod    interval := v_start - date_trunc('day', v_start);
  v_months int;
begin
  if not isfinite(p_instance) then
    return false;
  end if;
  v_months := (extract(year from v_at)::int - extract(year from v_start)::int) * 12
            + extract(month from v_at)::int - extract(month from v_start)::int;
  -- k: the reader's local date of the start, in days from the UTC one. Zones
  -- run from UTC-12 to UTC+14.
  for k in -1..1 loop
    continue when (k = -1 and v_tod >= interval '12 hours')
               or (k = 1 and v_tod < interval '10 hours');
    for n in greatest(v_months - 1, 0)..v_months + 1 loop
      continue when p_count is not null and n >= p_count;
      if v_at between
           (v_start::date + k + make_interval(months => n)) - make_interval(days => k) + v_tod - interval '1 hour'
         and
           (v_start::date + k + make_interval(months => n)) - make_interval(days => k) + v_tod + interval '1 hour'
      then
        return true;
      end if;
    end loop;
  end loop;
  return false;
end;
$$;

revoke execute on function private.legacy_monthly_is_occurrence(timestamptz, int, timestamptz)
  from public, anon, authenticated;

-- Body from 20270808000011 with the monthly rule of a series with no timezone.
create or replace function private.is_event_occurrence(
  p_event_id     uuid,
  p_instance     timestamptz,
  p_allow_legacy boolean default true
)
returns boolean
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  e           record;
  v_start_sec timestamptz;
  v_rem       numeric;
  v_zone      text;
begin
  if p_event_id is null or p_instance is null then
    return false;
  end if;

  select starts_at, recurrence_freq, recurrence_byday, recurrence_until,
         recurrence_count, timezone
    into e
    from public.events
   where id = p_event_id;
  if not found then
    return false;
  end if;

  if e.recurrence_freq is null then
    return p_instance = e.starts_at;
  end if;

  if e.timezone is null then
    v_start_sec := date_trunc('second', e.starts_at);
    if p_instance < v_start_sec
       or (e.recurrence_until is not null and p_instance > e.recurrence_until) then
      return false;
    end if;
    if e.recurrence_freq = 'monthly' then
      return private.legacy_monthly_is_occurrence(e.starts_at, e.recurrence_count, p_instance);
    end if;
    v_rem := mod(extract(epoch from (p_instance - v_start_sec)), 86400);
    return v_rem <= 3600 or v_rem >= 82800;
  end if;

  v_zone := private.recurrence_zone(e.timezone);
  if private.recurrence_is_occurrence(e.starts_at, e.recurrence_freq, e.recurrence_byday,
       e.recurrence_until, e.recurrence_count, v_zone, p_instance) then
    return true;
  end if;
  return p_allow_legacy
     and v_zone <> 'UTC'
     and private.recurrence_utc_clock_accepted()
     and private.recurrence_is_occurrence(e.starts_at, e.recurrence_freq, e.recurrence_byday,
           e.recurrence_until, e.recurrence_count, 'UTC', p_instance);
end;
$$;

create or replace function private.event_attendees_occurrence_guard()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if tg_op = 'UPDATE' and new.event_id = old.event_id then
    if new.instance_start = old.instance_start then
      if new.status = 'declined' or new.status is not distinct from old.status then
        return null;
      end if;
    elsif coalesce(current_setting('threkir.event_reschedule', true), '') = new.event_id::text then
      return null;
    end if;
  end if;

  if tg_op = 'INSERT' then
    perform 1 from public.events e where e.id = new.event_id for share;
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

revoke execute on function private.event_attendees_occurrence_guard() from public, anon, authenticated;

create trigger event_attendees_occurrence_guard
  after insert or update of event_id, instance_start, status on public.event_attendees
  for each row execute function private.event_attendees_occurrence_guard();

-- Body from 20270726000002 plus the occurrence check.
create or replace function private.fill_event_seats(
  p_event_id uuid,
  p_instance_start timestamptz
)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  cap integer;
  held integer;
  v_priced boolean;
  v_close_at timestamptz;
  v_deadline timestamptz;
  v_next_user uuid;
  v_next_order uuid;
begin
  select capacity into cap from events where id = p_event_id;
  if cap is null then
    return;  -- unlimited: there can be no waitlist to promote
  end if;

  if not private.is_event_occurrence(p_event_id, p_instance_start) then
    return;  -- a date the event no longer has: nobody is promoted or offered
  end if;

  if exists (
    select 1 from event_exceptions x
    where x.event_id = p_event_id
      and x.instance_start = p_instance_start
  ) then
    return;  -- occurrence cancelled: nobody is promoted or offered (20270725000001)
  end if;

  perform pg_advisory_xact_lock(
    hashtextextended(p_event_id::text || '|' || p_instance_start::text, 0)
  );

  -- The pricing governing this occurrence: its own override row, else the
  -- series row. Sales close is the same instant events-checkout's
  -- isSalesWindowOpen grades against.
  select true,
         p_instance_start - make_interval(mins => p.sales_close_offset_minutes)
    into v_priced, v_close_at
  from event_pricing p
  where p.event_id = p_event_id
    and (p.instance_start = p_instance_start or p.instance_start is null)
  order by p.instance_start nulls last
  limit 1;
  v_priced := coalesce(v_priced, false);

  loop
    select count(*) into held
    from event_attendees a
    where a.event_id = p_event_id
      and a.instance_start = p_instance_start
      and (
        a.status = 'going'
        or (a.status = 'waitlisted'
            and private.event_offer_held(a.event_id, a.instance_start, a.user_id, a.offer_expires_at))
      );
    exit when held >= cap;

    -- A row that has ever been offered is not a candidate again: a live offer
    -- is already counted above, and a lapsed one is waiting for the mover to
    -- take it out of the queue.
    select a.user_id, a.order_id into v_next_user, v_next_order
    from event_attendees a
    where a.event_id = p_event_id
      and a.instance_start = p_instance_start
      and a.status = 'waitlisted'
      and a.offer_expires_at is null
    order by (a.order_id is null), a.joined_at asc, a.user_id asc
    limit 1;
    exit when v_next_user is null;

    if not v_priced or v_next_order is not null then
      update event_attendees
      set status = 'going'
      where event_id = p_event_id
        and instance_start = p_instance_start
        and user_id = v_next_user;
    else
      v_deadline := least(now() + private.event_waitlist_claim_window(), v_close_at);
      exit when v_deadline <= now();  -- sales closed: nobody can pay for it

      update event_attendees
      set offer_expires_at = v_deadline
      where event_id = p_event_id
        and instance_start = p_instance_start
        and user_id = v_next_user;

      insert into notifications (user_id, kind, event_id, event_instance_start)
      values (v_next_user, 'event_waitlist_slot', p_event_id, p_instance_start);
    end if;

    v_next_user := null;
    v_next_order := null;
  end loop;
end;
$$;

-- Body from 20280618100000 plus the occurrence check.
create or replace function private.posted_run_blocked_for(
  p_event_id uuid,
  p_host_id  uuid,
  p_user_id  uuid
)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select private.posted_run_block_covers(p_host_id, p_user_id)
     and not exists (
       select 1
         from public.event_attendees a
        where a.event_id = p_event_id
          and a.user_id = p_user_id
          and a.status in ('going', 'maybe', 'waitlisted')
          and a.instance_start >= now() - interval '24 hours'
          and private.is_event_occurrence(a.event_id, a.instance_start)
     );
$$;

-- Body from viewer_rsvp_refused_by_block (20280618100000), for a named user.
create or replace function private.rsvp_refused_by_block_for(
  p_event_id       uuid,
  p_instance_start timestamptz,
  p_status         text,
  p_user_id        uuid
)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select p_status is distinct from 'declined'
     and exists (
       select 1
         from public.events e
         join public.clubs c on c.id = e.club_id
        where e.id = p_event_id
          and c.kind = 'host'
          and private.posted_run_block_covers(c.owner_id, p_user_id)
     )
     and not exists (
       select 1
         from public.event_attendees a
        where a.event_id = p_event_id
          and a.user_id = p_user_id
          and a.instance_start = p_instance_start
          and a.status in ('going', 'maybe', 'waitlisted')
     );
$$;

revoke execute on function private.rsvp_refused_by_block_for(uuid, timestamptz, text, uuid)
  from public, anon, authenticated;

create or replace function private.viewer_rsvp_refused_by_block(
  p_event_id       uuid,
  p_instance_start timestamptz,
  p_status         text
)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select private.rsvp_refused_by_block_for(p_event_id, p_instance_start, p_status, auth.uid());
$$;

create or replace function public.event_checkout_refused_by_block(
  p_event_id uuid,
  p_instance timestamptz,
  p_buyer_id uuid
)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select private.rsvp_refused_by_block_for(p_event_id, p_instance, 'going', p_buyer_id);
$$;

comment on function public.event_checkout_refused_by_block(uuid, timestamptz, uuid) is
  'Whether a block between a posted run''s host and p_buyer_id refuses them this '
  'date, by the rule their RSVP is held to (decisions § 3386). Service role only, '
  'because it says whether two people are blocked: events-checkout asks it before '
  'opening a Checkout Session.';

revoke execute on function public.event_checkout_refused_by_block(uuid, timestamptz, uuid)
  from public, anon, authenticated;
grant execute on function public.event_checkout_refused_by_block(uuid, timestamptz, uuid)
  to service_role;

-- Body from 20270808000041 plus the block, on INSERT only: an order already
-- open when the block lands settles as it was sold.
create or replace function private.enforce_event_order_occurrence()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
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
  return new;
end;
$$;
