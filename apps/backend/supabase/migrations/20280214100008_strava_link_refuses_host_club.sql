-- A Strava club cannot be linked to a host club (issue #1623, decisions
-- § 2982, docs/features/clubless_group_runs.md).
--
-- freeze_club_managed_columns keeps a host club's row for anon and
-- authenticated, but set_club_strava_link is SECURITY DEFINER, so its update
-- runs as the function owner and passes the freeze untouched. The strava-clubs
-- Edge Function calls it with the service role after checking the caller is a
-- Strava admin of the club, and the SQL side only asked that the caller be an
-- active owner/admin of the Threkir club, which a host club's owner is. So a
-- runner who admins a Strava club could stamp its id onto the host club of
-- their posted run, claiming the Strava club for a row that is not a club
-- and blocking the real club from linking it (the column is unique).
--
-- The RPC now answers 'not_club_admin' for a host club, as it does for a club
-- the caller does not run: the Edge Function already maps that outcome to a
-- 403, and no picker offers a host club, so no new outcome is needed.
--
-- ── Locks (docs/backend/migration_locks.md) ──
-- Function DDL only.

-- Body from 20270819001953 plus the host club refusal.
create or replace function set_club_strava_link(
  p_actor uuid,
  p_club_id uuid,
  p_strava_club_id bigint
)
returns text
language plpgsql
security definer
set search_path = public
as $$
begin
  if p_actor is null or p_club_id is null then
    return 'not_club_admin';
  end if;
  if p_strava_club_id is null or p_strava_club_id <= 0 then
    return 'invalid_strava_club';
  end if;
  if private.is_host_club(p_club_id) then
    return 'not_club_admin';
  end if;
  if not exists (
    select 1 from club_members
     where club_id = p_club_id
       and user_id = p_actor
       and status = 'active'
       and role in ('owner', 'admin')
  ) then
    return 'not_club_admin';
  end if;
  update clubs set strava_club_id = p_strava_club_id where id = p_club_id;
  return 'ok';
exception
  when unique_violation then
    return 'already_linked';
end;
$$;

revoke all on function set_club_strava_link(uuid, uuid, bigint) from public, anon, authenticated;
grant execute on function set_club_strava_link(uuid, uuid, bigint) to service_role;
