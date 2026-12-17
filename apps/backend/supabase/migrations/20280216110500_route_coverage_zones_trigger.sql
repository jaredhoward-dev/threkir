-- Attach user_settings_zones_rescore_routes (20280216110000): when a runner's
-- privacy zones change, their routes with someone else's run on them are
-- queued, because those runs are scored on the line outside the zones (issue
-- #1636 § 11, decisions § 3011). The WHEN clauses keep every other settings
-- write from calling the function.
--
-- Locks (docs/backend/migration_locks.md): CREATE TRIGGER takes SHARE ROW
-- EXCLUSIVE on user_settings for an instant, catalogue-only. Its own file so
-- no other table's lock is held with it.

drop trigger if exists user_settings_zones_rescore_routes_ins on public.user_settings;
create trigger user_settings_zones_rescore_routes_ins
  after insert on public.user_settings
  for each row
  when (new.prefs ? 'privacy_zones')
  execute function public.user_settings_zones_rescore_routes();

drop trigger if exists user_settings_zones_rescore_routes_upd on public.user_settings;
create trigger user_settings_zones_rescore_routes_upd
  after update of prefs on public.user_settings
  for each row
  when (old.prefs -> 'privacy_zones' is distinct from new.prefs -> 'privacy_zones')
  execute function public.user_settings_zones_rescore_routes();
