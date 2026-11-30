-- A server-written runs.metadata.import_provenance survives the owner's
-- writes (issue #1455, decisions § 2623 and § 2631; docs/backend/metadata.md).
--
-- private.run_counts_on_boards keeps a run off every board unless its
-- import_provenance is absent or `recorded` (20280108141455). The Strava
-- importers (the strava-import / strava-webhook Edge Functions and the job
-- worker's strava_event handler) write it as the service role, from what
-- Strava says (`flagged`, `manual`, `trainer`), but the owner can PATCH their
-- own runs row (the `users own their runs` policy, full UPDATE grant), so
-- dropping the key or setting it to `recorded` put a flagged or hand-typed
-- Strava activity back on the boards.
--
-- The value alone cannot say who wrote it: `manual` and `trainer` come from
-- the Strava importers and from the phone's Health Connect / HealthKit
-- importer alike, and `source` is owner-writable too. So the trigger records
-- the writer in a marker it alone maintains: metadata.import_provenance_by =
-- 'server' when a server write (no end-user JWT, not a client role) inserts
-- the run with a provenance or changes it. Then, on a client write:
--   - a run whose marker says `server` keeps the stored provenance and the
--     marker, whatever the write sends (a dropped key, `recorded`, null);
--   - otherwise the marker cannot be set or kept by the client (stripped), so
--     a phone-written value stays owner-editable as metadata.md says.
-- A server write that leaves the provenance unchanged keeps the stored
-- marker (a worker that copies an old metadata bag cannot drop it), and a
-- server write that removes the provenance removes the marker.
--
-- Not covered: deleting the run and inserting a fresh row as the client is a
-- client-written run like any phone import (self-reported); closing that is
-- import attestation, not this trigger. No backfill: a Strava run imported
-- before this migration has no marker, and gets one on the next server write
-- that sets its provenance.
--
-- ── Online safety (docs/backend/migration_locks.md) ──
-- Function DDL plus CREATE TRIGGER (SHARE ROW EXCLUSIVE on runs for an
-- instant, no scan, no rewrite, no backfill).

create or replace function public.runs_keep_import_provenance()
returns trigger
language plpgsql
set search_path = public
as $$
declare
  v_client boolean := (select auth.uid()) is not null
                      or current_user in ('anon', 'authenticated');
  v_new jsonb := coalesce(new.metadata, '{}'::jsonb);
  v_old jsonb := case when tg_op = 'UPDATE' then coalesce(old.metadata, '{}'::jsonb) else '{}'::jsonb end;
  v_old_server boolean := v_old ->> 'import_provenance_by' = 'server';
begin
  if v_client then
    if v_old_server then
      v_new := v_new || jsonb_build_object(
        'import_provenance', v_old -> 'import_provenance',
        'import_provenance_by', 'server');
    else
      v_new := v_new - 'import_provenance_by';
    end if;
  elsif not (v_new ? 'import_provenance') or jsonb_typeof(v_new -> 'import_provenance') = 'null' then
    v_new := v_new - 'import_provenance_by';
  elsif tg_op = 'INSERT'
        or (v_new -> 'import_provenance') is distinct from (v_old -> 'import_provenance')
        or v_old_server then
    v_new := v_new || jsonb_build_object('import_provenance_by', 'server');
  else
    v_new := v_new - 'import_provenance_by';
  end if;

  if v_new is distinct from coalesce(new.metadata, '{}'::jsonb) then
    new.metadata := v_new;
  end if;
  return new;
end;
$$;

revoke execute on function public.runs_keep_import_provenance() from public, anon, authenticated;

drop trigger if exists runs_keep_import_provenance on public.runs;
create trigger runs_keep_import_provenance
  before insert or update on public.runs
  for each row
  execute function public.runs_keep_import_provenance();
