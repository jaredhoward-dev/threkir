-- The erasure half of 20280716100000 (decisions § 3487). On auth.users, so it
-- runs whichever way the account is deleted: the delete-account function, the
-- dashboard or direct SQL.
--
-- An error here is not trapped. It fails the deletion, which can be retried;
-- a swallowed one would leave the address behind with nothing to find it by.
--
-- Alone in its file: CREATE TRIGGER takes SHARE ROW EXCLUSIVE on auth.users for
-- the catalog write, and must not wait for another table while it holds it.

set local lock_timeout = '5s';

create trigger auth_users_forget_safety_contact
  after delete on auth.users
  for each row
  execute function private.forget_erased_safety_contact();
