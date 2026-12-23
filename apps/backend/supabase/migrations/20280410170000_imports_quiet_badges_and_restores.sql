-- An import of old runs earns its badges without announcing them, and a run
-- brought back from a backup counts as an import (issue #1638, decisions
-- § 3209).
--
-- Badges are awarded per statement, the top tier of each kind at a time. An
-- import arrives one run or one small batch per statement, so years of history
-- climbed every tier in turn: bronze, silver, gold and platinum for the longest
-- run, lifetime distance and streak, and three for records, each with its own
-- notification, push and email job. A personal record from more than seven days
-- ago already raises nothing (20271104000002); badges now follow the same line.
-- The badge itself is still awarded and still shows on the badges page.
--
-- trigger_award_achievements_runs runs before trigger_refresh_personal_records
-- (triggers of one event fire in name order), so what it decides about the
-- statement also covers the record badges awarded further down the same write.
--
-- A restore writes runs with their first source, so one recorded here in the
-- last day told followers and safety contacts again that a run had finished,
-- took today's default shoe, and queued its matching jobs ahead of everyone
-- else's. The restore stamps metadata.restored_at and run_is_import reads it.
--
-- Bodies are the live ones written out whole with the change added: 20280217100000
-- (run_is_import), 20270401_001 (notify_run_completed), 20270514_001
-- (trigger_award_achievements_runs), 20270208_001 (notify_achievement_earned).
--
-- Locks (docs/backend/migration_locks.md): CREATE OR REPLACE FUNCTION takes no
-- table lock and every trigger stays bound. No column, constraint or signature
-- changes, so no type regeneration.

create or replace function private.run_is_import(p_source text, p_metadata jsonb)
returns boolean
language sql
immutable
set search_path = pg_catalog
as $$
  select coalesce(p_source in ('strava', 'garmin', 'healthkit', 'healthconnect', 'parkrun', 'race'), false)
      or coalesce(p_metadata ?| array['imported_from', 'restored_at'], false);
$$;

create or replace function notify_run_completed()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if coalesce(new.metadata->>'in_progress', '') = 'true' then
    return new;
  end if;
  if tg_op = 'UPDATE'
     and coalesce(old.metadata->>'in_progress', '') <> 'true' then
    return new;
  end if;

  if new.is_public is not true
     or new.started_at < now() - interval '24 hours' then
    return new;
  end if;

  if new.metadata ? 'restored_at' then
    return new;
  end if;

  insert into notifications (user_id, actor_id, kind, run_id, activity_kind, activity_id)
  select f.follower_id, new.user_id, 'run_completed', new.id, 'run', new.id
  from user_follows f
  where f.followee_id = new.user_id
  on conflict do nothing;

  return new;
end;
$$;

create or replace function trigger_award_achievements_runs()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user_id uuid;
  v_quiet boolean := false;
begin
  -- Quiet when the statement holds only imports and at least one is old. A
  -- run recorded here in the same statement keeps its announcement.
  if tg_op <> 'DELETE' then
    select coalesce(
             bool_and(private.run_is_import(n.source, n.metadata))
             and bool_or(n.started_at < now() - interval '7 days'),
             false)
      into v_quiet
      from new_runs n;
  end if;
  perform set_config('threkir.quiet_achievements', case when v_quiet then 'on' else '' end, true);

  if tg_op = 'INSERT' then
    for v_user_id in select distinct user_id from new_runs loop
      perform award_achievements_for_user(v_user_id);
    end loop;
  elsif tg_op = 'UPDATE' then
    for v_user_id in
      select u.user_id
      from (
        select n.user_id
        from new_runs n
        join old_runs o on o.id = n.id
        where (n.distance_m, n.source, n.is_dnf, n.user_id, n.activity_type)
          is distinct from (o.distance_m, o.source, o.is_dnf, o.user_id, o.activity_type)
        union
        select o.user_id
        from old_runs o
        join new_runs n on n.id = o.id
        where (n.distance_m, n.source, n.is_dnf, n.user_id, n.activity_type)
          is distinct from (o.distance_m, o.source, o.is_dnf, o.user_id, o.activity_type)
      ) u
    loop
      perform award_achievements_for_user(v_user_id);
    end loop;
  else
    for v_user_id in select distinct user_id from old_runs loop
      perform award_achievements_for_user(v_user_id);
    end loop;
  end if;
  return null;
end;
$$;

create or replace function notify_achievement_earned()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if current_setting('threkir.quiet_achievements', true) = 'on' then
    return new;
  end if;
  insert into notifications (user_id, kind, achievement_id)
    values (new.user_id, 'achievement', new.id);
  return new;
end;
$$;
