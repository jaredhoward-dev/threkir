-- A host club holds exactly its one posted run, the run stays public with a
-- meeting point, the club's pin follows that point, and the club goes when
-- the run goes (issue #1623, decisions § 2982,
-- docs/features/clubless_group_runs.md).
--
-- The host is their host club's owner, so is_event_organiser passes for them
-- and the ordinary event paths (createEvent, updateEvent, deleteEvent) work on
-- their run. The host club's own columns are frozen for client writes
-- (20280214100000), so the run is edited through its event, and these rules
-- apply there:
--
--   * Insert / move. A client may not create a second event in a host club,
--     nor move an event into or out of one. The only event a host club holds
--     is the one post_group_run creates (SECURITY DEFINER, so not a client
--     role here). Refused with 42501.
--   * Public with a point. A host run is public by definition and its pin is
--     its meeting point, so its event cannot be made members-only, and its
--     meeting point (place name and pin) cannot be cleared. The place name is
--     also the host club's location_label, so it keeps that column's 80
--     characters. Refused with 42501 / 22023, whoever writes.
--   * The pin follows. When the meeting point changes, the host club's
--     location_point and location_label are set to it, so the discovery pin
--     (always the club's point) and the event's point never drift apart.
--     SECURITY DEFINER: it writes columns the freeze keeps from the host.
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
-- definer function would see as its owner. private.is_host_club is a
-- definer helper executable by both client roles.
create or replace function private.guard_host_club_events()
returns trigger
language plpgsql
set search_path = ''
as $$
declare
  v_new_club boolean := true;
begin
  if tg_op = 'UPDATE' then
    v_new_club := new.club_id is distinct from old.club_id;
    if v_new_club and private.is_host_club(old.club_id) then
      raise exception 'host_run_club_fixed'
        using errcode = '42501',
              hint = 'A posted group run cannot move to another club.';
    end if;
  end if;
  if not private.is_host_club(new.club_id) then
    return new;
  end if;
  if v_new_club and current_user in ('anon', 'authenticated') then
    raise exception 'host_club_one_run'
      using errcode = '42501',
            hint = 'A posted group run holds one event; post another run instead.';
  end if;
  if not new.is_public then
    raise exception 'host_run_public'
      using errcode = '42501',
            hint = 'A posted group run is public; delete it instead.';
  end if;
  if new.meet_lat is null or new.meet_lng is null
     or new.meet_label is null or char_length(btrim(new.meet_label)) < 1
     or char_length(new.meet_label) > 80 then
    raise exception 'host_run_meeting_point_required'
      using errcode = '22023',
            hint = 'A posted group run keeps a meeting place name (up to 80 characters) and a pin.';
  end if;
  return new;
end;
$$;

revoke execute on function private.guard_host_club_events() from public, anon, authenticated;

create trigger events_guard_host_club
  before insert or update of club_id, is_public, meet_label, meet_lat, meet_lng on public.events
  for each row execute function private.guard_host_club_events();

create or replace function private.sync_host_club_point()
returns trigger
language plpgsql
security definer
set search_path = public, extensions
as $$
begin
  update public.clubs c
     set location_point = ST_SetSRID(ST_MakePoint(new.meet_lng, new.meet_lat), 4326)::geography,
         location_label = new.meet_label
   where c.id = new.club_id
     and c.kind = 'host';
  return null;
end;
$$;

revoke execute on function private.sync_host_club_point() from public, anon, authenticated;

create trigger events_sync_host_club_point
  after update of meet_label, meet_lat, meet_lng on public.events
  for each row
  when (old.meet_label is distinct from new.meet_label
        or old.meet_lat is distinct from new.meet_lat
        or old.meet_lng is distinct from new.meet_lng)
  execute function private.sync_host_club_point();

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
