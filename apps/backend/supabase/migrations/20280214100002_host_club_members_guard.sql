-- Nobody joins a host club (issue #1623, decisions § 2982).
--
-- A host club (clubs.kind = 'host') exists only to hold one posted group run.
-- Its one member is its owner, enrolled by enroll_club_owner. A host club is
-- created with join_policy 'invite', which already keeps the two self-join
-- policies on club_members shut, but other paths write club_members too:
-- join_club_by_token (SECURITY DEFINER, accepts any club's token), an admin
-- approving a request, invites, and the owner changing join_policy on their
-- own club. Rather than adding the rule to each path, one trigger on the
-- table refuses every row in a host club other than the owner's own owner
-- row, whoever writes it. RSVPs (event_attendees) are not club membership,
-- so attending a host run is unaffected.
--
-- ── Locks (docs/backend/migration_locks.md) ──
-- CREATE TRIGGER takes SHARE ROW EXCLUSIVE on club_members for a catalog
-- change only; it scans no rows. club_members is not in the guarded set.

create or replace function private.refuse_host_club_members()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if exists (
    select 1 from public.clubs c
     where c.id = new.club_id
       and c.kind = 'host'
       and not (new.role = 'owner' and new.user_id = c.owner_id)
  ) then
    raise exception 'host_club_not_joinable'
      using errcode = '42501',
            hint = 'A posted group run has no members; RSVP to the run instead.';
  end if;
  return new;
end;
$$;

revoke execute on function private.refuse_host_club_members() from public, anon, authenticated;

create trigger club_members_refuse_host_club
  before insert or update of club_id, user_id, role on public.club_members
  for each row execute function private.refuse_host_club_members();
