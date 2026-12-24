-- Water connected apps added is erased when health-data consent is withdrawn
-- (decisions § 3227). Alone in its file, so it holds a lock on user_profiles
-- and no other table (docs/backend/migration_locks.md § One table per migration).

create trigger water_app_additions_forget_on_withdrawal
  after update of health_data_consent_at on public.user_profiles
  for each row when (old.health_data_consent_at is not null and new.health_data_consent_at is null)
  execute function private.water_app_additions_forget_on_withdrawal();
