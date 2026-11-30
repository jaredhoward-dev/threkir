-- Validates runs_metadata_is_object, which 20280110140000 added NOT VALID, in
-- this file's own transaction (docs/backend/migration_locks.md).
--
-- Every row was an object or SQL NULL while runs_metadata_activity_type_check
-- stood (its `->>` reads NULL on a non-object, which its length test refused), and 20261207_001's `metadata -
-- 'activity_type' - 'is_dnf'` keeps an object an object. A non-object can only
-- have been written since then, by an owner's own PATCH; such a bag holds no
-- key any reader understands, so it becomes the empty object first, so the
-- scan below cannot fail the release on one stray row. The UPDATE runs as the
-- migration role, so runs_keep_import_provenance treats it as a server write
-- and adds nothing to `{}`.
--
-- Locks: the UPDATE scans under ROW EXCLUSIVE and the VALIDATE under SHARE
-- UPDATE EXCLUSIVE; neither blocks the app's reads or writes on runs, and the
-- UPDATE touches no row on a database where every bag is already an object.

update public.runs
   set metadata = '{}'::jsonb
 where metadata is not null
   and jsonb_typeof(metadata) <> 'object';

alter table public.runs validate constraint runs_metadata_is_object;
