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
-- private.is_host_club(uuid) is the one test every host-club rule uses
-- (this trigger, the events rules in 20280214100003 and the club-scoped
-- features in 20280214100006). SECURITY DEFINER so a rule reads the club
-- whatever the caller's RLS; executable by anon and authenticated because
-- the events rule runs as the caller. It answers only what clubs.kind, a
-- column both roles may already read, says.
--
-- ── Locks (docs/backend/migration_locks.md) ──
-- CREATE TRIGGER takes SHARE ROW EXCLUSIVE on club_members for a catalog
-- change only; it scans no rows. club_members is not in the guarded set.

create or replace function private.is_host_club(p_club_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(
    (select c.kind = 'host' from public.clubs c where c.id = p_club_id),
    false
  );
$$;

revoke execute on function private.is_host_club(uuid) from public;
grant execute on function private.is_host_club(uuid) to anon, authenticated, service_role;

create or replace function private.refuse_host_club_members()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if private.is_host_club(new.club_id)
     and not (
       new.role = 'owner'
       and new.user_id = (select c.owner_id from public.clubs c where c.id = new.club_id)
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
