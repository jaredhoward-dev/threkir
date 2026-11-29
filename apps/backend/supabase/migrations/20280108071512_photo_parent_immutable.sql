-- Fix a club photo's club and a route photo's route at upload.
--
-- The UPDATE policies "club photo owner updates caption" (20270301_001) and
-- "photo owner updates caption" on route_photos (20270114_001) check only
-- `auth.uid() = owner_id`, and UPDATE is granted on the whole table
-- (20270408_001). Nothing held `club_id` / `route_id` still, so a photo owner
-- could move their row into any club's gallery (a public club then shows it to
-- everyone) or onto anyone's route, walking past the INSERT policies' club
-- membership and route ownership checks. run_photos closed the same hole in
-- 20270807000001 (`run_photos_event_integrity`: "a photo's run and event
-- occurrence are fixed at upload"); this is that rule for the two siblings.
--
-- A client UPDATE may no longer change:
--   * the parent id (`club_id` / `route_id`);
--   * `owner_id` (the RLS WITH CHECK already pins it to the caller; the
--     trigger makes the rule independent of the policy);
--   * a `storage_path` that is already set. The one legitimate path write is
--     the mobile placeholder fill: insert with `storage_path = ''`, upload,
--     then PATCH the real path (packages/api_client `addClubPhoto` /
--     `addRoutePhoto`). That stays allowed. Clearing a set path is still
--     refused by the existing `*_block_storage_path_clear` triggers, which
--     fire first (trigger names sort before these) and keep their own message.
--
-- Captions and `position_idx` stay editable. The service role and the
-- database owner roles are exempt, as in run_photos: invoker rights on
-- purpose, so `current_user` tells a client UPDATE from a privileged one.
--
-- Locks (docs/backend/migration_locks.md): two CREATE TRIGGERs, SHARE ROW
-- EXCLUSIVE on club_photos and route_photos, catalogue-only, held to commit.

-- ── club_photos ─────────────────────────────────────────────────────────────

create or replace function public.club_photos_parent_immutable()
returns trigger
language plpgsql
set search_path = public
as $$
declare
  v_privileged boolean := current_user in ('postgres', 'supabase_admin', 'service_role');
begin
  if v_privileged then
    return new;
  end if;

  if new.club_id is distinct from old.club_id
     or new.owner_id is distinct from old.owner_id then
    raise exception 'a club photo''s club and owner are fixed at upload'
      using errcode = '42501';
  end if;

  if new.storage_path is distinct from old.storage_path
     and old.storage_path is not null and old.storage_path <> ''
     and new.storage_path is not null and new.storage_path <> '' then
    raise exception 'club_photos.storage_path is fixed once set; upload a new photo instead'
      using errcode = '42501';
  end if;

  return new;
end;
$$;

revoke execute on function public.club_photos_parent_immutable() from public, anon, authenticated;

create trigger club_photos_parent_immutable_trigger
  before update of club_id, owner_id, storage_path
  on public.club_photos
  for each row execute function public.club_photos_parent_immutable();

-- ── route_photos ────────────────────────────────────────────────────────────

create or replace function public.route_photos_parent_immutable()
returns trigger
language plpgsql
set search_path = public
as $$
declare
  v_privileged boolean := current_user in ('postgres', 'supabase_admin', 'service_role');
begin
  if v_privileged then
    return new;
  end if;

  if new.route_id is distinct from old.route_id
     or new.owner_id is distinct from old.owner_id then
    raise exception 'a route photo''s route and owner are fixed at upload'
      using errcode = '42501';
  end if;

  if new.storage_path is distinct from old.storage_path
     and old.storage_path is not null and old.storage_path <> ''
     and new.storage_path is not null and new.storage_path <> '' then
    raise exception 'route_photos.storage_path is fixed once set; upload a new photo instead'
      using errcode = '42501';
  end if;

  return new;
end;
$$;

revoke execute on function public.route_photos_parent_immutable() from public, anon, authenticated;

create trigger route_photos_parent_immutable_trigger
  before update of route_id, owner_id, storage_path
  on public.route_photos
  for each row execute function public.route_photos_parent_immutable();
