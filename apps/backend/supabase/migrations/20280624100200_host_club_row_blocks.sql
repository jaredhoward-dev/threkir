-- A host club's own row follows its host's blocks (decisions § 3382).
--
-- A posted run's page, pin and roster are hidden from a runner blocked either
-- way with its host (20280618100000, § 3367). The hidden club that holds the
-- run was not: `clubs` still answered a direct API read with the host's display
-- name, location_label and location_point, which is the meeting point.
--
-- The club is hidden exactly when every run in it is. The question is put to
-- private.posted_run_blocked_for for each of the club's events, so a runner
-- whose RSVP still keeps the run's page keeps the club row too (the events
-- policy reads this table as the caller, and would otherwise lose the page),
-- and the two cannot drift apart.
--
-- Unchanged: an ordinary club, never hidden by its owner's blocks; the owner
-- and any active member, who read through "members and owners read their own
-- club"; a site admin; a signed-out reader, who has no identity to block.
--
-- Cost: an ordinary club pays one text comparison. A host club pays one call
-- with an indexed user_blocks probe, and more only when that finds a block.
--
-- Lock: ALTER POLICY takes ACCESS EXCLUSIVE on clubs for a catalogue change; no
-- scan, no rewrite (docs/backend/migration_locks.md). No column changes, so no
-- generated type moves.

set local lock_timeout = '5s';

create or replace function private.viewer_blocked_from_host_club(
  p_club_id uuid,
  p_host_id uuid
)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select auth.uid() is not null
     and public.is_blocked_either_way(auth.uid(), p_host_id)
     and not exists (
       select 1
         from public.events e
        where e.club_id = p_club_id
          and not private.posted_run_blocked_for(e.id, p_host_id, auth.uid())
     );
$$;

revoke execute on function private.viewer_blocked_from_host_club(uuid, uuid) from public;
grant execute on function private.viewer_blocked_from_host_club(uuid, uuid)
  to anon, authenticated, service_role;

alter policy "public clubs are readable by anyone" on public.clubs
  using (
    is_public = true
    and shadow_hidden = false
    and (kind = 'club' or not private.viewer_blocked_from_host_club(id, owner_id))
  );
