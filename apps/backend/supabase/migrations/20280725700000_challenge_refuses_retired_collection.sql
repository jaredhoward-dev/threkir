-- A new challenge, or one moved to another collection, may not name a retired
-- park collection (decisions § 3528).
--
-- The create forms offer active collections only, but a form left open while a
-- release retires one could still send its id: the foreign key accepts it, and
-- since § 3510 the challenge would count. It is refused with P0001
-- 'park_collection_retired', which both forms say beside the picker.
--
-- An update is checked only when the collection changes, so a challenge whose
-- collection was retired later can still be edited, and the catalogue loader
-- can go on writing the boards it has. An id that names no collection is left
-- to the foreign key. SECURITY DEFINER because the select policy hides a
-- retired collection from the client whose write this checks.
--
-- ── Locks (docs/backend/migration_locks.md) ──
-- CREATE TRIGGER takes SHARE ROW EXCLUSIVE on `challenges`, a small table, for
-- a catalog change and scans no rows.

set local lock_timeout = '5s';

create function private.refuse_retired_park_collection()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if tg_op = 'UPDATE' and new.park_collection_id is not distinct from old.park_collection_id then
    return new;
  end if;
  if exists (
    select 1 from public.park_collections pc
     where pc.id = new.park_collection_id
       and not pc.is_active
  ) then
    raise exception 'park_collection_retired'
      using errcode = 'P0001',
            hint = 'This park collection is no longer offered. Pick another one, or none.';
  end if;
  return new;
end;
$$;

revoke execute on function private.refuse_retired_park_collection() from public, anon, authenticated;

comment on function private.refuse_retired_park_collection() is
  'Refuses a challenge that is created with, or moved to, a retired park collection (P0001 '
  '''park_collection_retired''), whoever writes it. A challenge already on a collection when it is retired is left '
  'alone (decisions § 3528).';

create trigger challenges_refuse_retired_collection
  before insert or update of park_collection_id on public.challenges
  for each row execute function private.refuse_retired_park_collection();
