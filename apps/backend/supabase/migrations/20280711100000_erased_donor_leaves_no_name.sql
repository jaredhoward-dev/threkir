-- An erased donor's name and message leave the public donation feed
-- (decisions § 3478).
--
-- donations.donor_user_id is `on delete set null`, so erasing an account took
-- the link off what it gave and left the display_name and message it had typed.
-- fundraiser_feed went on showing both to anyone, and with the link gone nothing
-- could find them again.
--
-- The one place every erasure passes is the foreign key's own update of the
-- row, whichever session deletes the account, so lock_donation_status clears
-- both there. Amount, status and dates stay: the totals and the number of
-- donors do not change, and both apps already show a donation without a name as
-- "Anonymous".
--
-- No backfill. A donor who gave without an account has a null donor_user_id
-- too, and no column, log or Stripe id tells the two apart, so clearing old
-- rows would take the name off donations whose donors never asked.
--
-- Lock profile: CREATE OR REPLACE FUNCTION only; no relation lock, no scan
-- (migration_locks.md).

-- From 20280628110000_paid_records_outlive_deletes.sql, clearing what the donor
-- typed and asking about erasure before the trusted roles return.
create or replace function public.lock_donation_status()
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
  v_only_the_donor boolean;
begin
  -- The account of whoever gave is going: its foreign key takes the id off the
  -- donation, in GoTrue's own session or in whichever one deleted the account.
  if tg_op = 'UPDATE' and old.donor_user_id is not null and new.donor_user_id is null
     and not exists (select 1 from auth.users u where u.id = old.donor_user_id) then
    v_only_the_donor := to_jsonb(new) - 'donor_user_id' = to_jsonb(old) - 'donor_user_id';
    new.display_name := null;
    new.message := null;
    if v_only_the_donor then
      return new;
    end if;
  end if;

  if v_role = 'service_role'
     or (v_role = '' and session_user in ('postgres', 'supabase_admin')) then
    return new;
  end if;

  if tg_op = 'INSERT' then
    raise exception 'donations is service-role-only (the donation webhook is the sole writer)'
      using errcode = '42501';
  end if;

  if old.status is distinct from new.status then
    raise exception 'donations.status is read-only for non-service-role callers'
      using errcode = '42501';
  end if;

  if old.refunded_cents is distinct from new.refunded_cents then
    raise exception 'donations.refunded_cents is read-only for non-service-role callers'
      using errcode = '42501';
  end if;

  -- The allowlist is empty: no client write path to this ledger exists.
  if to_jsonb(new) is distinct from to_jsonb(old) then
    raise exception 'donations is service-role-only (the donation webhook is the sole writer)'
      using errcode = '42501';
  end if;
  return new;
end;
$$;

revoke execute on function public.lock_donation_status() from public, anon, authenticated;

comment on column public.donations.donor_user_id is
  'The account that gave, or null: given without one, or erased since. Erasure '
  'also clears display_name and message (lock_donation_status, decisions § 3478).';
