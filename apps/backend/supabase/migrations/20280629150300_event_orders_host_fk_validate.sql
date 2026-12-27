-- Validates the foreign key 20280629150200 added NOT VALID, in its own file so the
-- scan runs under SHARE UPDATE EXCLUSIVE on event_orders and ROW SHARE on
-- auth.users, which blocks no sign-in.

alter table public.event_orders validate constraint event_orders_host_user_id_fkey;
