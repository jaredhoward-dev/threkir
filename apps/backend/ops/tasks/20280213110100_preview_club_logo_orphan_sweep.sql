-- Preview the club-logo orphan sweep before it is armed (decisions § 2979).
-- WRITES NOTHING: it reads private.club_logo_orphan_names, the ungated list
-- behind club_logo_orphan_paths, so the release's step summary and
-- private.ops_task_runs carry what the first nightly run would erase while
-- the club_logo_orphan_sweep flag is still off. The owner reads it before
-- setting the flag in prod_config.json (docs/ops/deployment.md § Club-logo
-- orphan sweep).
--
-- would_erase is the object count, clubs the deleted clubs they belong to,
-- sample the first 20 names. Every name should be
-- clubs/<uuid>/logo.{jpg,png,webp} for a club the owner knows is deleted.
--
-- It reads the function migration 20280213110000 creates, so on a database
-- that migration has not reached the task fails, rolls back and stays pending.
select private.set_ops_task_result(jsonb_build_object(
  'dry_run', true,
  'would_erase', (select count(*) from private.club_logo_orphan_names()),
  'clubs', (
    select count(distinct private.club_logo_object_club(t.name))
      from private.club_logo_orphan_names() as t(name)
  ),
  'sample', (
    select coalesce(jsonb_agg(s.name order by s.name), '[]'::jsonb)
      from (
        select t.name from private.club_logo_orphan_names() as t(name)
         order by t.name
         limit 20
      ) s
  )
));
