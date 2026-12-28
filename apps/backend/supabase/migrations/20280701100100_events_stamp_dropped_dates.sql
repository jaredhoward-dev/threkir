-- An edit that drops a date says so on the orders paid for it (decisions § 3431).
--
-- Runs after events_move_rescheduled_rows (triggers of one kind fire in name
-- order), so an order that followed its date to a new one is not on a dropped one.
-- A date that comes back clears the stamp. A date already past when the series
-- was edited is left alone: it was held.
--
-- ── Locks (docs/backend/migration_locks.md) ──
-- CREATE TRIGGER takes SHARE ROW EXCLUSIVE on events for a catalogue change. The
-- backfill reads event_orders once, a small table with no live payment in it.

set local lock_timeout = '5s';

create function private.stamp_orders_of_dropped_dates()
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
  return null;
end;
$$;

revoke execute on function private.stamp_orders_of_dropped_dates() from public, anon, authenticated, service_role;

create trigger events_stamp_dropped_dates
  after update of starts_at, timezone, recurrence_freq, recurrence_byday,
                  recurrence_until, recurrence_count on public.events
  for each row
  when (old.starts_at        is distinct from new.starts_at
     or old.timezone         is distinct from new.timezone
     or old.recurrence_freq  is distinct from new.recurrence_freq
     or old.recurrence_byday is distinct from new.recurrence_byday
     or old.recurrence_until is distinct from new.recurrence_until
     or old.recurrence_count is distinct from new.recurrence_count)
  execute function private.stamp_orders_of_dropped_dates();

update public.event_orders o
   set date_dropped_at = now()
 where o.status in ('paid', 'partially_refunded')
   and o.instance_start > now()
   and not private.is_event_occurrence(o.event_id, o.instance_start);
