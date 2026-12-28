-- The erasure half of 20280726400100 (decisions § 3538). On auth.users, so it
-- runs whichever way the account is deleted.
--
-- An error here is not trapped, as in 20280716100100: a failed deletion can be
-- retried, and an id left behind would need finding again.
--
-- Alone in its file: CREATE TRIGGER takes SHARE ROW EXCLUSIVE on auth.users for
-- the catalog write, and must not wait for another table while it holds it.

set local lock_timeout = '5s';

create trigger auth_users_forget_effort_decider
  after delete on auth.users
  for each row
  execute function private.forget_erased_effort_decider();
