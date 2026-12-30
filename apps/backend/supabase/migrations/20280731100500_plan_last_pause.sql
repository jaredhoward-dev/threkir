-- A plan keeps the dates of its last pause after it is resumed (issue #1753,
-- decisions § 3600).
--
-- training_plans.paused_at is null whenever the plan is not paused, and
-- readers rely on that (`paused_at is not null` is read as "paused" by the
-- connector's goal reads; the admin completion metric leaves out a plan's
-- days from paused_at on). So a resume cleared the only record of the pause,
-- and the plan that adjusts itself could ease the week back only on the
-- device that resumed it, during that visit.
--
-- paused_at keeps its meaning. Two new columns hold the pause that ended
-- last: when it began (the paused_at the resume cleared) and when the plan
-- went back to active. The status trigger writes them, so every way of
-- resuming (resume_training_plan from web and mobile, the connector's
-- resume, a plain status update) records the same thing with no caller
-- change. Leaving pause for abandoned or completed is no return and records
-- nothing. A plan paused before paused_at existed has no start to keep, so
-- its resume clears both rather than leave an older pause standing as the
-- last one.
--
-- Lock: two ADD COLUMN, nullable with no default, on one table: a catalogue
-- change with no rewrite and no scan (docs/backend/migration_locks.md). No
-- backfill: pauses already resumed left nothing to copy. The function is a
-- CREATE OR REPLACE of the trigger function of 20270918000004; the trigger
-- itself is unchanged.

alter table training_plans add column last_pause_started_at timestamptz;
alter table training_plans add column last_pause_ended_at timestamptz;

comment on column training_plans.last_pause_started_at is
  'When the pause the plan was last resumed from began; null until a plan has been '
  'resumed. Maintained by training_plans_stamp_paused_at.';
comment on column training_plans.last_pause_ended_at is
  'When the plan was last resumed (paused to active); null until then. Set together '
  'with last_pause_started_at by training_plans_stamp_paused_at.';

create or replace function private.stamp_plan_paused_at()
returns trigger
language plpgsql
set search_path = public, pg_catalog
as $$
begin
  if new.status = 'paused' and old.status is distinct from 'paused' then
    new.paused_at := now();
  elsif new.status is distinct from 'paused' then
    if old.status = 'paused' and new.status = 'active' then
      new.last_pause_started_at := old.paused_at;
      new.last_pause_ended_at := case when old.paused_at is null then null else now() end;
    end if;
    new.paused_at := null;
  end if;
  return new;
end;
$$;
