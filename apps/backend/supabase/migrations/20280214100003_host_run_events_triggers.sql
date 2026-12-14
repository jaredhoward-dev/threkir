-- A host club holds exactly its one posted run, and goes when the run goes
-- (issue #1623, decisions § 2982, docs/features/clubless_group_runs.md).
--
-- The host is their host club's owner, so is_event_organiser passes for them
-- and the ordinary event paths (createEvent, updateEvent, deleteEvent) work on
-- their run. Two of those paths need a rule:
--
--   * Insert / move. A client may not create a second event in a host club,
--     nor move an event into or out of one. The only event a host club holds
--     is the one post_group_run creates (SECURITY DEFINER, so not a client
--     role here). Refused with 42501.
--   * Delete. Deleting the run deletes its host club, so no empty host club
--     lingers (it would still own a public point). SECURITY DEFINER because
--     the deleting host's own RLS is not what decides whether the club goes.
--     When the club is already being deleted (its owner's account is, and
--     both cascade), the club row is no longer visible and nothing happens.
--
-- ── Locks (docs/backend/migration_locks.md) ──
-- CREATE TRIGGER takes SHARE ROW EXCLUSIVE on events for a catalog change
-- only; it scans no rows. events is not in the guarded set.

-- Not SECURITY DEFINER: the client-role test reads current_user, which a
-- definer function would see as its owner. The clubs it reads are the
-- caller's own host club or public ones, both visible to the caller.
create or replace function private.guard_host_club_events()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if tg_op = 'UPDATE' then
    if new.club_id is not distinct from old.club_id then
      return new;
    end if;
    if exists (select 1 from public.clubs c where c.id = old.club_id and c.kind = 'host') then
      raise exception 'host_run_club_fixed'
        using errcode = '42501',
              hint = 'A posted group run cannot move to another club.';
    end if;
  end if;
  if current_user in ('anon', 'authenticated')
     and exists (select 1 from public.clubs c where c.id = new.club_id and c.kind = 'host') then
    raise exception 'host_club_one_run'
      using errcode = '42501',
            hint = 'A posted group run holds one event; post another run instead.';
  end if;
  return new;
end;
$$;

revoke execute on function private.guard_host_club_events() from public, anon, authenticated;

create trigger events_guard_host_club
  before insert or update of club_id on public.events
  for each row execute function private.guard_host_club_events();

create or replace function private.delete_emptied_host_club()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  delete from public.clubs c
   where c.id = old.club_id
     and c.kind = 'host'
     and not exists (select 1 from public.events e where e.club_id = c.id);
  return null;
end;
$$;

revoke execute on function private.delete_emptied_host_club() from public, anon, authenticated;

create trigger events_delete_emptied_host_club
  after delete on public.events
  for each row execute function private.delete_emptied_host_club();
