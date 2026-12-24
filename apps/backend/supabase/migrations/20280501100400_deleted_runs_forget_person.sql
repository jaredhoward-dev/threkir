-- Runs in Recently deleted (decisions § 3224): someone else's rows go from the
-- trash with their account.
-- Alone in its file, so it holds a lock on no other table
-- (docs/backend/migration_locks.md § One table per migration).

create trigger user_profiles_forget_in_trash
  after delete on public.user_profiles
  for each row execute function private.forget_person_in_trash();
