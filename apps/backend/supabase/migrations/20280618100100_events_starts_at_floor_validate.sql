-- Validates events_starts_at_floor, added NOT VALID by 20280618100000
-- (decisions § 3367).
--
-- A row that already breaks it would make a plain VALIDATE fail and stop the
-- release, and a migration cannot know what date its organiser meant. So the
-- rows are counted first: with none the constraint is validated; with any it
-- stays NOT VALID (new and edited rows are still held to it) and the release
-- log says how many to look at. Finish by hand once they are fixed:
--   alter table public.events validate constraint events_starts_at_floor;
--
-- ── Locks (docs/backend/migration_locks.md) ──
-- The count reads events. VALIDATE CONSTRAINT takes SHARE UPDATE EXCLUSIVE on
-- events (reads and writes pass) for one scan; events is not in the guarded set.

do $$
declare
  v_below bigint;
begin
  select count(*) into v_below
    from public.events
   where starts_at < timestamptz '1999-12-31 00:00:00+00' or starts_at = 'infinity';
  if v_below > 0 then
    raise warning 'events_starts_at_floor left NOT VALID: % event(s) break it', v_below;
    return;
  end if;
  alter table public.events validate constraint events_starts_at_floor;
end;
$$;
