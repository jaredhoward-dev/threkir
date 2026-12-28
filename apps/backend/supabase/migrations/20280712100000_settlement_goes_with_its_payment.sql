-- An operator's note about a payment goes when the record of that payment does
-- (decisions § 3479). Follows 20280708110000 (§ 3467).
--
-- payment_problem_settlements has no foreign key, because the id it names is an
-- order, a donation or a row of unmatched_payments, and moves from the first two to
-- the third when an account is erased. So nothing ever deleted a settlement, and its
-- free-text note outlived the payment, 180 days and all.
--
-- A trigger on each of the three now deletes the settlements of an id once none of
-- them holds it. Not the note alone: a settlement is what stops a second refund, and
-- everything that asks it starts from one of those rows, so with the row gone it
-- stops nothing. While any of them is left, the settlement stays whole.
--
-- ── Locks (docs/backend/migration_locks.md) ──
-- CREATE TRIGGER on event_orders, donations and unmatched_payments: catalogue only.
-- The DELETE reads payment_problem_settlements, which holds one row per problem a
-- person has settled, and no payment is live yet.

set local lock_timeout = '5s';

create function private.forget_payment_settlements()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  -- keep_owed_payment has already written the row that takes over from an order.
  delete from public.payment_problem_settlements s
   where s.problem_id = old.id
     and not exists (select 1 from public.unmatched_payments u where u.id = old.id)
     and not exists (select 1 from public.event_orders o where o.id = old.id)
     and not exists (select 1 from public.donations d where d.id = old.id);
  return null;
end;
$$;

revoke execute on function private.forget_payment_settlements() from public, anon, authenticated, service_role;

create trigger event_orders_forget_settlements
  after delete on public.event_orders
  for each row execute function private.forget_payment_settlements();
create trigger donations_forget_settlements
  after delete on public.donations
  for each row execute function private.forget_payment_settlements();
create trigger unmatched_payments_forget_settlements
  after delete on public.unmatched_payments
  for each row execute function private.forget_payment_settlements();

delete from public.payment_problem_settlements s
 where not exists (select 1 from public.unmatched_payments u where u.id = s.problem_id)
   and not exists (select 1 from public.event_orders o where o.id = s.problem_id)
   and not exists (select 1 from public.donations d where d.id = s.problem_id);

comment on table public.payment_problem_settlements is
  'Payment problems a person has dealt with, and how (decisions § 3422). Written '
  'by settle_payment_problem only, and deleted with the last record of the payment '
  '(decisions § 3479).';
