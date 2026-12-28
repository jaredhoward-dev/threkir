-- An order keeps the refund policy it was sold under (decisions § 3504).
--
-- events-cancel read the policy from event_pricing at the moment a buyer
-- cancelled, so a host who changed it changed what people who had already paid
-- were owed, and one who removed the price left it reading as no_refund.
--
-- events-checkout writes the policy with the price. The trigger fills it for an
-- insert that names none: migrations are applied before the functions are
-- deployed, and an order sold in between would otherwise never have one.
--
-- NULL means the policy is not known, which is not no_refund: events-cancel then
-- refuses and sends the buyer to the host. Clients cannot write the column;
-- lock_event_order_status permits a list of columns and this is not on it.
--
-- Locks (docs/backend/migration_locks.md): ACCESS EXCLUSIVE on event_orders for
-- a nullable column with no default, its CHECK and a trigger. The CHECK scans a
-- small table. The backfill is the next file.

set local lock_timeout = '5s';

alter table public.event_orders
  add column refund_policy text,
  add constraint event_orders_refund_policy_check
    check (refund_policy in ('full_until_start', 'full_until_24h', 'no_refund'));

comment on column public.event_orders.refund_policy is
  'The refund policy this order was sold under. Later changes to event_pricing do '
  'not change it. NULL: not known, and never to be read as no_refund (decisions § 3504).';

create function private.event_order_refund_policy()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  new.refund_policy := (
    select p.refund_policy
      from public.event_pricing p
     where p.event_id = new.event_id
       and (p.instance_start = new.instance_start or p.instance_start is null)
     order by p.instance_start nulls last
     limit 1);
  return new;
end;
$$;

revoke execute on function private.event_order_refund_policy() from public, anon, authenticated;

create trigger event_orders_keep_refund_policy
  before insert on public.event_orders
  for each row
  when (new.refund_policy is null)
  execute function private.event_order_refund_policy();
