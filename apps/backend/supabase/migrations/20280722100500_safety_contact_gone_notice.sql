-- A runner is told when a safety contact's account goes, because they may be
-- counting on them (decisions § 3508).
--
-- safety_contacts goes by cascade when the contact erases their account, and
-- nothing said so. This writes the runner one `safety_contact_gone`
-- notification, which the existing triggers on notifications carry to email and
-- push. The row holds only the runner's own id: no actor, no address and no
-- reason. The address is the erased person's, and keeping it here would undo
-- the erasure; the runner's own list shows who is left.
--
-- Not written when the contact withdrew or the runner removed them (the account
-- is still there), nor when it is the runner who is leaving.
--
-- It must never fail or hold up the contact's deletion. Every error is trapped,
-- and lock_timeout bounds the one wait there can be: the foreign key check on a
-- runner whose own deletion is committing.
--
-- Lock: CREATE TRIGGER takes SHARE ROW EXCLUSIVE on safety_contacts, a small
-- table, for the catalog write only.

set local lock_timeout = '5s';

create function private.notify_safety_contact_gone()
returns trigger
language plpgsql
security definer
set search_path = ''
set lock_timeout = '1s'
as $$
begin
  if not exists (select 1 from auth.users u where u.id = old.contact_user_id)
     and exists (select 1 from auth.users u where u.id = old.owner_id) then
    insert into public.notifications (user_id, kind)
    values (old.owner_id, 'safety_contact_gone');
  end if;
  return null;
exception when others then
  raise warning 'safety_contact_gone notice not written (%)', sqlstate;
  return null;
end;
$$;

revoke execute on function private.notify_safety_contact_gone() from public, anon, authenticated;

comment on function private.notify_safety_contact_gone() is
  'AFTER DELETE trigger on safety_contacts: tells the runner a safety contact '
  'is no longer available, only when that contact''s account is gone and the '
  'runner''s is not. Never fails the deletion (decisions § 3508).';

create trigger safety_contacts_notify_gone
  after delete on public.safety_contacts
  for each row
  when (old.contact_user_id is not null)
  execute function private.notify_safety_contact_gone();
