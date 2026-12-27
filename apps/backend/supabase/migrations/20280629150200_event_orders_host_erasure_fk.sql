-- A host's erasure leaves the orders they sold (decisions § 3422).
--
-- Dropping a foreign key takes ACCESS EXCLUSIVE on the table it points at too, so
-- while this file runs nobody can sign in. It does nothing else and reads no rows:
-- 20280629150300 validates (docs/backend/migration_locks.md § Foreign keys to
-- auth.users).

set local lock_timeout = '3s';

alter table public.event_orders
  alter column host_user_id drop not null,
  drop constraint event_orders_host_user_id_fkey,
  add constraint event_orders_host_user_id_fkey
    foreign key (host_user_id) references auth.users (id) on delete set null not valid;

comment on column public.event_orders.host_user_id is
  'Who the ticket was sold for. NULL once that account is erased: the order is '
  'the buyer''s record too (decisions § 3422).';
