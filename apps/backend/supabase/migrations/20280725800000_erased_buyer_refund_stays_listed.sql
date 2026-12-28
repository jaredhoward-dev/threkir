-- A refund owed to a buyer who erased their account stays on the organiser's
-- Refunds list until the money is back (decisions § 3529).
--
--   1. event_refund_marks counted an erased buyer's payment only while its dropped
--      date waited for the organiser. One Refund now had started, and Stripe
--      refused, is `refund_due` and left the list; one the bank sent back is
--      `refund_failed` and named no date at all. Both are counted now.
--   2. unmatched_payments.paid_event_id and paid_instance_start are the date the
--      deleted order paid for, for as long as the row is there. event_id and
--      instance_start go on being cleared once the money goes back: they are what a
--      cancel refunds by, so keeping those would refund a payment twice.
--   3. A payment already owed when its buyer erased their account has event_id too,
--      so the organiser's Refund now reaches it. It is the sweep's refund: the same
--      key, after asking Stripe.
--
-- ── Locks (docs/backend/migration_locks.md) ──
-- Two nullable ADD COLUMNs and an index on unmatched_payments, a small table with no
-- live payment in it, and no backfill: the columns this one is copied from are not
-- released yet either. The rest is function DDL. event_refund_marks is dropped and
-- made again because its columns change.

set local lock_timeout = '5s';

alter table public.unmatched_payments
  add column paid_event_id uuid,
  add column paid_instance_start timestamptz;

create index unmatched_payments_paid_date
  on public.unmatched_payments (paid_event_id, paid_instance_start) where paid_event_id is not null;

comment on column public.unmatched_payments.paid_event_id is
  'The event a deleted order paid for, for as long as the row and the event are '
  'there. Only event_refund_marks reads it: nothing refunds by it, because it is '
  'still here once the money went back. No FK, as event_id (decisions § 3529).';
comment on column public.unmatched_payments.paid_instance_start is
  'The date of paid_event_id the deleted order paid for (decisions § 3529).';

-- Body from 20280710100000 plus the date for the organiser's list, and event_id for
-- a payment owed already.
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
  v_paid_event_id uuid;
  v_paid_instance_start timestamptz;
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
     and v_state in ('refunded', 'needs_person', 'refund_due')
     and old.status in ('paid', 'partially_refunded') then
    if v_event_stays and not exists (
      select 1 from public.payment_problem_settlements s
       where s.problem_id = old.id and s.reason in ('refund_stuck', 'refund_returned')) then
      v_event_id := old.event_id;
      v_instance_start := old.instance_start;
    end if;
  end if;

  if tg_table_name = 'event_orders' then
    select e.id, old.instance_start into v_paid_event_id, v_paid_instance_start
      from public.events e where e.id = old.event_id;
  end if;

  insert into public.unmatched_payments
    (id, stripe_payment_intent_id, reason, state, record_id, amount_cents, currency, state_changed_at, refunded_at, failed_refund_ids, failed_refund_at, failed_refund_cents, event_id, instance_start, paid_event_id, paid_instance_start)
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
          v_event_id, v_instance_start,
          v_paid_event_id, v_paid_instance_start)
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

-- Body from 20280710100000 plus the date for the organiser's list.
create or replace function private.owe_retained_payments_of_deleted_event()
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
  update public.unmatched_payments u
     set paid_event_id = null, paid_instance_start = null
   where u.paid_event_id = old.id;
  return old;
end;
$$;

-- Body from 20280710100000 plus the date for the organiser's list.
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
    union all select paid_instance_start from public.unmatched_payments where paid_event_id = new.id and paid_instance_start >= v_now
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

-- Body from 20280710100000 plus the date for the organiser's list.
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
    update public.unmatched_payments u set paid_instance_start = p_to
     where u.paid_event_id = p_event_id and u.paid_instance_start = p_from;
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

drop function public.event_refund_marks(uuid);

-- Body from 20280720100000 plus what is owed to an erased buyer or was sent back.
create function public.event_refund_marks(p_event_id uuid)
returns table (
  instance_start timestamptz,
  settled_order_ids uuid[],
  erased_dropped integer,
  erased_owed integer,
  erased_returned integer
)
language sql
stable
security definer
set search_path = ''
as $$
  with marks as (
    select o.instance_start, o.id as order_id, null::text as erased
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
    select u.instance_start, null, 'dropped'
      from public.unmatched_payments u
     where u.event_id = p_event_id
       and u.state = 'needs_person'
       and u.instance_start is not null
       and not private.dropped_payment_settled(u.id, u.state_changed_at)
    union all
    -- As payment_problems() reads both, without the wait before one is stuck.
    select u.paid_instance_start, null, case u.state when 'refund_due' then 'owed' else 'returned' end
      from public.unmatched_payments u
     where u.paid_event_id = p_event_id
       and u.state in ('refund_due', 'refund_failed')
       and not exists (
         select 1 from public.payment_problem_settlements s
          where s.problem_id = u.id
            and case u.state
                  when 'refund_due' then s.reason in ('refund_stuck', 'refund_returned')
                  else s.reason in ('refund_returned', 'refund_stuck', 'origin_unknown')
                       and s.settled_at >= u.state_changed_at end)
  )
  select m.instance_start,
         coalesce(array_agg(m.order_id) filter (where m.order_id is not null), '{}'),
         (count(*) filter (where m.erased = 'dropped'))::integer,
         (count(*) filter (where m.erased = 'owed'))::integer,
         (count(*) filter (where m.erased = 'returned'))::integer
    from marks m
   where public.can_cancel_event_occurrence(p_event_id)
   group by m.instance_start
   order by m.instance_start
$$;

revoke execute on function public.event_refund_marks(uuid) from public, anon;
grant execute on function public.event_refund_marks(uuid) to authenticated;

comment on function public.event_refund_marks(uuid) is
  'For an organiser''s Refunds list, per date: the ids of orders whose payment a '
  'person has settled, and for buyers who erased their account how many payments '
  'wait on a dropped date, how many are owed back, and how many refunds the bank '
  'sent back. Neither the reason, the note nor the payment. No rows for anyone who '
  'may not cancel the event''s dates (decisions § 3503, § 3529).';
