-- Drop integrations.external_first_name / external_last_name (decisions
-- § 2467). They held the name an UltraSignup person link was found under;
-- 20271216170001 deleted every such row and narrowed the provider vocabulary,
-- so both are NULL on every row, and no reader is left: the export stopped
-- selecting them in the releases that carried that migration, which are live
-- on the backend, the job worker and the web.
--
-- The length and pair CHECKs are dropped by name first; DROP COLUMN would
-- take them with the column. Each column goes in a statement of its own, the
-- one drop-column form scripts/gen_dart_models.dart reads.
--
-- Lock profile (migration_locks.md): one table, catalogue-only. integrations
-- is small (one row per user per provider), and DROP COLUMN marks the
-- attribute dropped without rewriting the heap.

alter table public.integrations
  drop constraint if exists integrations_external_name_pair_chk,
  drop constraint if exists integrations_external_first_name_len_chk,
  drop constraint if exists integrations_external_last_name_len_chk;

alter table public.integrations drop column external_first_name;
alter table public.integrations drop column external_last_name;
