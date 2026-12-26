-- A run erased because its activity was deleted on Strava is not saved again by
-- a phone that still holds a copy (decisions § 3425).
--
-- A phone keeps a run deleted elsewhere when it has a change not sent yet, and
-- its Keep saves the run again under the same id. By then the 46 hours of
-- 20280628140200 are over and what was held about the activity is erased, so
-- the run came back for good, against § 6.3 of Strava's API Policy.
-- run_deletions already says for a year that the id was deleted; it now also
-- says when Strava was why, and a client's insert of such an id is skipped, as
-- one in the trash is and for its reason. A restore from Recently deleted in
-- the time that is left still works, and clears the record as it did.
--
-- The runner's own Strava archive gives its runs other ids, so it is untouched.
--
-- Locks (docs/backend/migration_locks.md): ADD COLUMN with a constant default
-- rewrites nothing. Functions otherwise.

alter table public.run_deletions
  add column if not exists gone_on_strava boolean not null default false;

comment on column public.run_deletions.gone_on_strava is
  'The run was removed because its activity was deleted on Strava, so a client may not save it again (decisions § 3425).';

create or replace function private.record_run_gone_on_strava(p_user_id uuid, p_run_id uuid)
returns void
language sql
volatile
security definer
set search_path = ''
as $$
  insert into public.run_deletions (user_id, run_id, deleted_at, gone_on_strava)
  values (p_user_id, p_run_id, clock_timestamp(), true)
  on conflict (user_id, run_id) do update set gone_on_strava = true;
$$;

revoke execute on function private.record_run_gone_on_strava(uuid, uuid) from public, anon, authenticated, service_role;

-- From 20280329100000_run_deletions.sql. A run restored for the time it has left
-- loses its row with the insert; deleted here again, it is still gone on Strava,
-- which is what list_deleted_items says of it.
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
  return null;
end;
$$;

revoke execute on function private.record_run_deletions() from public, anon, authenticated;

-- From 20280628140200_followed_strava_activities.sql, for ended links too: the
-- runs one imported are still here, and the worker acts on their deletion. An
-- athlete no account was ever linked to still leaves nothing.
create or replace function public.report_strava_deletion(p_athlete_id bigint, p_activity_id bigint, p_event_time bigint)
returns void
language sql
volatile
security definer
set search_path = ''
as $$
  insert into private.reported_strava_deletions (user_id, activity_id, athlete_id, event_time)
  select distinct i.user_id, p_activity_id, p_athlete_id, p_event_time
    from public.integrations i
   where i.provider = 'strava' and i.external_id = p_athlete_id::text
  on conflict (user_id, activity_id) do nothing;
$$;

revoke execute on function public.report_strava_deletion(bigint, bigint, bigint) from public, anon, authenticated;
grant execute on function public.report_strava_deletion(bigint, bigint, bigint) to service_role;

-- From 20280628140200_followed_strava_activities.sql, recording why.
create or replace function private.trash_run_deleted_on_strava(p_user_id uuid, p_activity_id bigint)
returns text
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_run_id uuid;
  v_deleted_at timestamptz;
begin
  select a.deleted_on_strava_at into v_deleted_at from private.followed_strava_activities a
   where a.user_id = p_user_id and a.activity_id = p_activity_id;
  select r.id into v_run_id from public.runs r
   where r.user_id = p_user_id and r.source = 'strava' and r.external_id = 'strava:' || p_activity_id;
  if v_run_id is not null then
    begin
      perform private.put_in_trash(p_user_id, 'run', v_run_id);
    exception when object_in_use then
      update private.followed_strava_activities a set kept_at = now()
       where a.user_id = p_user_id and a.activity_id = p_activity_id;
      return 'kept';
    end;
    -- Nobody else may see it if it is restored for the time that is left.
    perform public.narrow_trashed_strava_run(p_user_id, v_run_id, false, false, 'only_me');
  else
    perform public.narrow_trashed_strava_run(p_user_id, d.item_id, false, false, 'only_me')
       from public.deleted_items d
      where d.user_id = p_user_id and d.item_kind = 'run' and d.links ->> 'external_id' = 'strava:' || p_activity_id;
    if not found then
      delete from private.followed_strava_activities a where a.user_id = p_user_id and a.activity_id = p_activity_id;
      return 'not_here';
    end if;
  end if;

  update private.followed_strava_activities a
     set erase_after = greatest(v_deleted_at + interval '46 hours', now() + interval '12 hours')
   where a.user_id = p_user_id and a.activity_id = p_activity_id;
  perform private.record_run_gone_on_strava(p_user_id, d.item_id)
     from public.deleted_items d
    where d.user_id = p_user_id and d.item_kind = 'run' and d.links ->> 'external_id' = 'strava:' || p_activity_id;
  if v_run_id is null then
    return 'already_deleted';
  end if;
  begin
    insert into public.notifications (user_id, kind) values (p_user_id, 'strava_run_removed');
  exception when others then
    raise warning 'trash_run_deleted_on_strava: activity % not announced: %', p_activity_id, sqlerrm;
  end;
  return 'removed';
end;
$$;

revoke execute on function private.trash_run_deleted_on_strava(uuid, bigint) from public, anon, authenticated, service_role;

-- From 20280628140200_followed_strava_activities.sql, recording why.
create or replace function private.erase_run_deleted_on_strava(p_user_id uuid, p_activity_id bigint)
returns void
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_run_id uuid;
  v_item record;
begin
  select r.id into v_run_id from public.runs r
   where r.user_id = p_user_id and r.source = 'strava' and r.external_id = 'strava:' || p_activity_id;
  if v_run_id is not null then
    begin
      perform private.put_in_trash(p_user_id, 'run', v_run_id);
    exception when object_in_use then
      update private.followed_strava_activities a set kept_at = now()
       where a.user_id = p_user_id and a.activity_id = p_activity_id;
      return;
    end;
  end if;
  for v_item in
    delete from public.deleted_items d
     where d.user_id = p_user_id and d.item_kind = 'run' and d.links ->> 'external_id' = 'strava:' || p_activity_id
    returning d.item_id, d.internal -> 'photo_paths' as photo_paths
  loop
    perform private.erase_run_files(p_user_id, v_item.item_id, v_item.photo_paths);
    perform private.record_run_gone_on_strava(p_user_id, v_item.item_id);
  end loop;
  delete from private.followed_strava_activities a where a.user_id = p_user_id and a.activity_id = p_activity_id;
end;
$$;

revoke execute on function private.erase_run_deleted_on_strava(uuid, bigint) from public, anon, authenticated, service_role;

-- From 20280501100000_deleted_runs.sql, with the second reason to skip.
create or replace function private.runs_skip_trashed()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if exists (
       select 1 from public.deleted_items d
        where d.user_id = new.user_id and d.item_kind = 'run'
          and (d.item_id = new.id or d.links ->> 'external_id' = new.external_id)
          and d.deleted_at > now() - private.deleted_item_lifetime())
     and private.feature_flag_on_for('recently_deleted', new.user_id)
     and not exists (select 1 from public.runs r where r.id = new.id) then
    return null;
  end if;
  if new.source = 'strava'
     and coalesce(current_setting('threkir.restoring_run', true), '') = ''
     and exists (
       select 1 from public.run_deletions g
        where g.user_id = new.user_id and g.run_id = new.id and g.gone_on_strava) then
    return null;
  end if;
  return new;
end;
$$;

revoke execute on function private.runs_skip_trashed() from public, anon, authenticated, service_role;
