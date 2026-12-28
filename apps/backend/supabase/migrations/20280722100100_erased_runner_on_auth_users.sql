-- The erasure half of 20280722100000 (decisions § 3508). On auth.users, so it
-- runs whichever way the account is deleted.
--
-- An error here is not trapped, as in 20280716100100: a failed deletion can be
-- retried, and a name left behind has nothing to find it by.
--
-- Alone in its file: CREATE TRIGGER takes SHARE ROW EXCLUSIVE on auth.users for
-- the catalog write, and must not wait for another table while it holds it.

set local lock_timeout = '5s';

create trigger auth_users_forget_safety_owner
  after delete on auth.users
  for each row
  execute function private.forget_erased_safety_owner();
