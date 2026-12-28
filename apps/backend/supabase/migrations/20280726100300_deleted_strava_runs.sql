-- A run the runner had already erased here still hears that its activity was
-- deleted on Strava (decisions § 3532, over § 3425).
--
-- run_deletions.gone_on_strava stops a phone that kept a copy from saving the
-- run again. It could only be set while the run was here or in Recently
-- deleted: after that nothing said which activity a deleted run id came from.
--
--   1. private.deleted_strava_runs names the activity beside the run_deletions
--      row, for a run the link imported. It goes with that row: after a year, or
--      as soon as the run is back. The runner's own archive runs have none.
--   2. remove_run_deleted_on_strava asks and acts for those runs too. It sets
--      the mark and nothing else: a run here now under the same activity, read
--      from the runner's own archive, is not touched.
--   3. With strava_deletes off the time is kept, and the hourly sweep sets the
--      mark once it is on.
--   4. export_deleted_strava_runs puts the rows in the subject's data export.
--
-- Runs erased before this cannot be told apart and stay unmarked. Those now in
-- Recently deleted get their row in 20280726100400.
--
-- Locks (docs/backend/migration_locks.md): a new table, whose foreign key takes
-- SHARE ROW EXCLUSIVE on run_deletions for an instant and scans nothing.
-- Functions otherwise.

create table private.deleted_strava_runs (
  user_id uuid not null,
  run_id uuid not null,
  activity_id bigint not null,
  deleted_on_strava_at timestamptz,
  primary key (user_id, run_id),
  foreign key (user_id, run_id) references public.run_deletions (user_id, run_id) on delete cascade
);
create index deleted_strava_runs_activity on private.deleted_strava_runs (user_id, activity_id);
create index deleted_strava_runs_due on private.deleted_strava_runs (user_id) where deleted_on_strava_at is not null;
alter table private.deleted_strava_runs enable row level security;
revoke all on private.deleted_strava_runs from public, anon, authenticated, service_role;

comment on table private.deleted_strava_runs is
  'The Strava activity a deleted run was imported from, kept beside its run_deletions row until that activity is deleted on Strava too (decisions § 3532).';

-- From 20280629140100_run_gone_on_strava_stays_gone.sql, with the second insert.
create or replace function private.record_run_deletions()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into public.run_deletions as g (user_id, run_id, deleted_at, gone_on_strava)
  select o.user_id, o.id, clock_timestamp(),
         o.source = 'strava' and exists (
           select 1 from private.followed_strava_activities s
            where s.user_id = o.user_id
              and s.activity_id = substring(o.external_id from '^strava:([0-9]{1,18})$')::bigint
              and s.erase_after is not null and s.kept_at is null)
    from old_runs o
   where exists (select 1 from auth.users u where u.id = o.user_id)
  on conflict (user_id, run_id) do update
    set deleted_at = excluded.deleted_at, gone_on_strava = g.gone_on_strava or excluded.gone_on_strava;

  insert into private.deleted_strava_runs (user_id, run_id, activity_id, deleted_on_strava_at)
  select o.user_id, o.id, s.activity_id, s.deleted_on_strava_at
    from old_runs o
    join private.followed_strava_activities s
      on s.user_id = o.user_id
     and s.activity_id = substring(o.external_id from '^strava:([0-9]{1,18})$')::bigint
    join public.run_deletions g on g.user_id = o.user_id and g.run_id = o.id and not g.gone_on_strava
   where o.source = 'strava' and o.metadata ->> 'import_provenance_by' = 'server'
  on conflict (user_id, run_id) do update
    set activity_id = excluded.activity_id, deleted_on_strava_at = excluded.deleted_on_strava_at;
  return null;
end;
$$;

revoke execute on function private.record_run_deletions() from public, anon, authenticated;

-- The run_deletions row is locked first, the order a run saved again takes them
-- in; one held by someone else waits for the next sweep.
create or replace function private.mark_deleted_runs_gone_on_strava(p_user_id uuid)
returns void
language sql
volatile
security definer
set search_path = ''
as $$
  with due as materialized (
    select g.user_id, g.run_id
      from private.deleted_strava_runs e
      join public.run_deletions g on g.user_id = e.user_id and g.run_id = e.run_id
     where e.deleted_on_strava_at is not null
       and (p_user_id is null or e.user_id = p_user_id)
       and private.strava_deletes_on_for(e.user_id)
     order by g.user_id, g.run_id
       for update of g skip locked
  ), marked as (
    update public.run_deletions g set gone_on_strava = true
      from due where g.user_id = due.user_id and g.run_id = due.run_id
  )
  delete from private.deleted_strava_runs e
   using due where e.user_id = due.user_id and e.run_id = due.run_id;
$$;

revoke execute on function private.mark_deleted_runs_gone_on_strava(uuid) from public, anon, authenticated, service_role;

-- From 20280628140200_followed_strava_activities.sql, with the runs erased here.
-- For those alone, 'ask_strava' is asked as for a run that is here, and the
-- answers after it are 'waiting' and 'not_here'.
create or replace function public.remove_run_deleted_on_strava(
  p_user_id uuid, p_activity_id bigint, p_deleted_at timestamptz, p_confirmed boolean)
returns text
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_row private.followed_strava_activities;
begin
  -- Whoever calls this knows deletions, and its own job is retried from here on.
  delete from private.reported_strava_deletions d where d.user_id = p_user_id and d.activity_id = p_activity_id;
  v_row := private.lock_followed_strava_activity(p_user_id, p_activity_id);
  if v_row.user_id is null and not exists (
       select 1 from private.deleted_strava_runs e
        where e.user_id = p_user_id and e.activity_id = p_activity_id and e.deleted_on_strava_at is null) then
    return 'not_followed';
  end if;
  if v_row.deleted_on_strava_at is not null then
    return 'already_known';
  end if;
  if not p_confirmed then
    return 'ask_strava';
  end if;
  update private.deleted_strava_runs e
     set deleted_on_strava_at = least(p_deleted_at, now())
   where e.user_id = p_user_id and e.activity_id = p_activity_id and e.deleted_on_strava_at is null;
  update private.followed_strava_activities a
     set deleted_on_strava_at = least(p_deleted_at, now())
   where a.user_id = p_user_id and a.activity_id = p_activity_id;
  if not private.strava_deletes_on_for(p_user_id) then
    return 'waiting';
  end if;
  perform private.mark_deleted_runs_gone_on_strava(p_user_id);
  if v_row.user_id is null then
    return 'not_here';
  end if;
  return private.trash_run_deleted_on_strava(p_user_id, p_activity_id);
end;
$$;

revoke execute on function public.remove_run_deleted_on_strava(uuid, bigint, timestamptz, boolean) from public, anon, authenticated;
grant execute on function public.remove_run_deleted_on_strava(uuid, bigint, timestamptz, boolean) to service_role;

-- From 20280628140200_followed_strava_activities.sql, setting the marks that
-- waited for the switch.
create or replace function private.sweep_strava_deletions(p_limit integer default 200)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_due record;
  v_row private.followed_strava_activities;
  v_count integer := 0;
begin
  begin
    perform private.requeue_reported_strava_deletions();
  exception when others then
    raise warning 'sweep_strava_deletions: reports not queued again: % (%)', sqlerrm, sqlstate;
  end;
  begin
    perform private.mark_deleted_runs_gone_on_strava(null);
  exception when others then
    raise warning 'sweep_strava_deletions: deleted runs not marked: % (%)', sqlerrm, sqlstate;
  end;
  for v_due in
    select a.user_id, a.activity_id from private.followed_strava_activities a
     where a.deleted_on_strava_at is not null and a.kept_at is null
       and case when a.erase_after is null then private.strava_deletes_on_for(a.user_id) else a.erase_after <= now() end
     order by a.user_id, a.activity_id
     limit p_limit
  loop
    -- One run that cannot be removed must not hold up the rest.
    begin
      v_row := private.lock_followed_strava_activity(v_due.user_id, v_due.activity_id);
      if v_row.user_id is null or v_row.kept_at is not null then
        continue;
      end if;
      if v_row.erase_after is null then
        perform private.trash_run_deleted_on_strava(v_due.user_id, v_due.activity_id);
      elsif v_row.erase_after <= now() then
        perform private.erase_run_deleted_on_strava(v_due.user_id, v_due.activity_id);
      end if;
      v_count := v_count + 1;
    exception when others then
      raise warning 'sweep_strava_deletions: activity % not removed: % (%)', v_due.activity_id, sqlerrm, sqlstate;
    end;
  end loop;
  return v_count;
end;
$$;

revoke execute on function private.sweep_strava_deletions(integer) from public, anon, authenticated, service_role;

-- From 20280628140200_followed_strava_activities.sql, with the former links.
create or replace function private.forget_gone_strava_activities()
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_count integer;
begin
  delete from private.followed_strava_activities a
   where not exists (
           select 1 from public.runs r
            where r.user_id = a.user_id and r.external_id = 'strava:' || a.activity_id)
     and not exists (
           select 1 from public.deleted_items d
            where d.user_id = a.user_id and d.item_kind = 'run' and d.links ->> 'external_id' = 'strava:' || a.activity_id);
  get diagnostics v_count = row_count;
  delete from private.former_strava_links l
   where l.ended_at < now() - interval '1 day'
     and not exists (select 1 from private.followed_strava_activities a where a.user_id = l.user_id)
     and not exists (select 1 from private.deleted_strava_runs e where e.user_id = l.user_id);
  return v_count;
end;
$$;

revoke execute on function private.forget_gone_strava_activities() from public, anon, authenticated, service_role;

create or replace function public.export_deleted_strava_runs(p_user_id uuid)
returns table (run_id uuid, activity_id bigint, deleted_on_strava_at timestamptz)
language sql
stable
security definer
set search_path = ''
as $$
  select e.run_id, e.activity_id, e.deleted_on_strava_at
    from private.deleted_strava_runs e
   where e.user_id = p_user_id;
$$;

revoke execute on function public.export_deleted_strava_runs(uuid) from public, anon, authenticated;
grant execute on function public.export_deleted_strava_runs(uuid) to service_role;
