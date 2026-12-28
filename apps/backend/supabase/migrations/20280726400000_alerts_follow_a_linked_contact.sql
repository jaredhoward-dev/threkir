-- A safety alert goes to the address its contact uses now (decisions § 3538).
--
-- safety_contacts.contact_email is what the runner typed. A contact who
-- confirmed in the app is linked to their account, and when that account changed
-- its email the row did not, so every later alert went to the old address: one
-- nobody may read, or that somebody else has since taken.
--
-- The address is settled as an alert is queued, by one BEFORE INSERT trigger on
-- jobs, so the three functions that raise alerts are not re-emitted and a later
-- one is covered.
--   * auth.users.email moves only when a change is confirmed. A new address that
--     is only typed waits in email_change, which nothing here reads.
--   * No confirmed address, one that is not an address, or a lookup that fails:
--     the alert keeps the one it was raised with. Never no alert.
--   * safety_contacts.contact_email is left alone. The runner reads that column,
--     and the new address is the contact's to give.
--   * A contact with no linked account, and a `confirm` request, name no account
--     and go to the address the runner typed, as before.
--
-- decline_safety_contact matched the caller's email only. A linked contact whose
-- email had changed could not withdraw, and whoever took the old address could
-- take them off the runner's list. A linked row now answers to its account, and
-- only one with no account answers to its address.
--
-- Lock (docs/backend/migration_locks.md): CREATE TRIGGER takes SHARE ROW
-- EXCLUSIVE on jobs for the catalog write only. No row is read or rewritten.

set local lock_timeout = '5s';

create function private.address_safety_email_to_account()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_email text;
begin
  select u.email into v_email
    from auth.users u
   where u.id = (new.payload ->> 'contact_user_id')::uuid
     and u.email_confirmed_at is not null
     and u.email ~* '^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$';
  if lower(v_email) is distinct from lower(new.payload ->> 'contact_email')
     and v_email is not null then
    new.payload := new.payload || jsonb_build_object('contact_email', v_email);
  end if;
  return new;
exception when others then
  raise warning 'safety alert kept the address it was raised with (%)', sqlstate;
  return new;
end;
$$;

revoke execute on function private.address_safety_email_to_account() from public, anon, authenticated;

comment on function private.address_safety_email_to_account() is
  'BEFORE INSERT trigger on jobs: a safety_email for a contact linked to an '
  'account goes to that account''s confirmed address. Keeps the address the '
  'alert was raised with when there is none, and never stops the alert '
  '(decisions § 3538).';

create trigger jobs_address_safety_email
  before insert on public.jobs
  for each row
  when (
    new.kind = 'safety_email'
    and new.payload ->> 'contact_user_id' is not null
  )
  execute function private.address_safety_email_to_account();

create or replace function public.decline_safety_contact(p_id uuid)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  v_email text;
  v_count int;
begin
  select email into v_email from auth.users where id = auth.uid();
  delete from safety_contacts
  where id = p_id
    and (
      contact_user_id = auth.uid()
      or (contact_user_id is null and lower(contact_email) = lower(v_email))
    );
  get diagnostics v_count = row_count;
  return v_count > 0;
end;
$$;

revoke execute on function public.decline_safety_contact(uuid) from public, anon;
grant execute on function public.decline_safety_contact(uuid) to authenticated;
