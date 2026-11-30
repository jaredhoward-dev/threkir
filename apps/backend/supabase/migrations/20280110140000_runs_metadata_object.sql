-- runs.metadata is a JSON object or SQL NULL (decisions § 2638; follows
-- § 2623 and 20280109210003_runs_keep_import_provenance).
--
-- runs_keep_import_provenance merges the stored import_provenance back into
-- an owner's write with `||`, and private.run_counts_on_boards reads it with
-- `metadata ->> 'import_provenance'`. Both assume an object. Nothing forced
-- one since 20261207_001 dropped runs_metadata_activity_type_check (whose
-- `->>` made every row an object as a side effect): on an array `||` appends
-- instead of merging, and `->>` on an array or a scalar reads NULL, which the
-- board rule takes as `recorded`. So a non-object written by the owner put a
-- server-marked run back on the boards.
--
-- 1. The trigger function refuses a metadata value that is neither an object
--    nor SQL NULL (22023), before it merges anything. Every writer is refused,
--    not only the owner: a server write of a non-object would trip the
--    constraint below anyway, and the trigger's own `-` errors on a scalar.
--    Otherwise 20280109210003's body unchanged.
--
-- 2. runs_metadata_is_object: `metadata is null or jsonb_typeof(metadata) =
--    'object'`, so the invariant holds even if the trigger is ever replaced.
--    JSON `null` (jsonb_typeof 'null') is refused too; a run with no bag is
--    SQL NULL. Every writer checked when this landed writes an object or
--    omits the column (decisions § 2638 lists them).
--
-- ── Online safety (docs/backend/migration_locks.md) ──
-- CREATE OR REPLACE FUNCTION takes no lock on runs (the trigger already
-- exists and is not re-created). The constraint is added NOT VALID: an
-- instant catalog change under ACCESS EXCLUSIVE, no scan; new and updated
-- rows are checked from here on. 20280110140001 normalizes any stray row and
-- validates it in its own transaction.

-- ─── 1. the trigger refuses a non-object ──────────────────────────────────

create or replace function public.runs_keep_import_provenance()
returns trigger
language plpgsql
set search_path = public
as $$
declare
  v_client boolean := (select auth.uid()) is not null
                      or current_user in ('anon', 'authenticated');
  v_new jsonb;
  v_old jsonb;
  v_old_server boolean;
begin
  if new.metadata is not null and jsonb_typeof(new.metadata) <> 'object' then
    raise exception 'runs.metadata must be a JSON object'
      using errcode = '22023';
  end if;

  v_new := coalesce(new.metadata, '{}'::jsonb);
  v_old := case when tg_op = 'UPDATE' and jsonb_typeof(old.metadata) = 'object'
                then old.metadata else '{}'::jsonb end;
  v_old_server := v_old ->> 'import_provenance_by' = 'server';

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

-- ─── 2. the constraint ────────────────────────────────────────────────────

alter table public.runs
  add constraint runs_metadata_is_object
  check (metadata is null or jsonb_typeof(metadata) = 'object')
  not valid;
