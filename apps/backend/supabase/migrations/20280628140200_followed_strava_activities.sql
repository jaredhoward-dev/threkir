-- What Strava last said about a run it sent us, and what happens when the
-- runner deletes or edits the activity there (decisions § 3412).
--
--   1. private.followed_strava_activities holds one row per run the Strava link
--      imported: the name, type and figures as Strava last gave them. A field
--      of the run that still equals its value here was not edited here, so an
--      edit made on Strava may replace it; any other field is the runner's.
--      Filled by a trigger on runs (20280628140300), only for a run the server
--      wrote. A run read from the runner's own Strava archive is theirs, not
--      Strava's API data, and a run recorded here has no row at all, so neither
--      is ever removed or changed. An import from before this table gets a row
--      with the fields empty (20280628140400): it follows a deletion, and an
--      edit is left alone because nothing says what Strava had sent.
--   2. take_strava_edit applies an edit field by field.
--   3. remove_run_deleted_on_strava puts a run deleted there in Recently
--      deleted and tells the runner. Strava's API Policy § 6.3 gives 48 hours
--      to stop showing it, so it does not get the usual 28 days.
--   4. An hourly sweep erases it when that time is up, restored or not.
--   5. The strava-webhook Edge Function writes each deletion to
--      private.reported_strava_deletions before it queues the job. A worker
--      older than remove_run_deleted_on_strava ends such a job having done
--      nothing, so the report stays until a worker makes that call, and the
--      sweep queues the job again while it does.
--
-- `strava_deletes` in private.feature_flags starts off (absent), and a run also
-- needs both Recently deleted switches, or its removal could not be undone. A
-- deletion that arrives before they are on is remembered and acted on by the
-- sweep once they are.
--
-- Lock order in every function here: the profile, the runner's achievements
-- lock, this table, then the run. It is the order put_in_trash and a run save
-- take them in.
--
-- Locks (docs/backend/migration_locks.md): two new tables, empty. Functions and
-- cron rows otherwise.

create table private.followed_strava_activities (
  user_id uuid not null references auth.users (id) on delete cascade,
  activity_id bigint not null,
  imported_at text,
  name text,
  -- Null, with the three below, on a run imported before this table.
  activity_type text,
  started_at timestamptz,
  distance_m numeric,
  duration_s numeric,
  deleted_on_strava_at timestamptz,
  erase_after timestamptz,
  -- Set when the run stays although it is gone on Strava: its fundraiser took
  -- money, so its records have to be kept.
  kept_at timestamptz,
  primary key (user_id, activity_id)
);
create index followed_strava_activities_deleted
  on private.followed_strava_activities (user_id)
  where deleted_on_strava_at is not null and kept_at is null;
alter table private.followed_strava_activities enable row level security;
revoke all on private.followed_strava_activities from public, anon, authenticated, service_role;

comment on table private.followed_strava_activities is
  'What Strava last said about each run its link imported, to tell a field edited here from one edited there, and when the activity was deleted there. The server''s own; erased with the run (decisions § 3412).';

create table private.reported_strava_deletions (
  user_id uuid not null references auth.users (id) on delete cascade,
  activity_id bigint not null,
  athlete_id bigint not null,
  event_time bigint not null,
  reported_at timestamptz not null default now(),
  primary key (user_id, activity_id)
);
alter table private.reported_strava_deletions enable row level security;
revoke all on private.reported_strava_deletions from public, anon, authenticated, service_role;

comment on table private.reported_strava_deletions is
  'Deletions Strava told us of that no worker has taken up yet; 30 days at most (decisions § 3412).';

-- A restore puts back a run the runner may have changed since, so its values
-- are not what Strava said: they replace nothing held, and with nothing held
-- the fields stay empty.
create or replace function private.follow_strava_activity()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if current_setting('threkir.restoring_run', true) = 'on' then
    insert into private.followed_strava_activities (user_id, activity_id, imported_at)
    values (new.user_id, substring(new.external_id from '^strava:([0-9]{1,18})$')::bigint, new.metadata ->> 'imported_at')
    on conflict (user_id, activity_id) do nothing;
    return null;
  end if;
  insert into private.followed_strava_activities as a
    (user_id, activity_id, imported_at, name, activity_type, started_at, distance_m, duration_s)
  values (new.user_id, substring(new.external_id from '^strava:([0-9]{1,18})$')::bigint,
          new.metadata ->> 'imported_at', new.metadata ->> 'title', new.activity_type,
          new.started_at, new.distance_m, new.duration_s)
  on conflict (user_id, activity_id) do update
    set imported_at = excluded.imported_at, name = excluded.name, activity_type = excluded.activity_type,
        started_at = excluded.started_at, distance_m = excluded.distance_m, duration_s = excluded.duration_s,
        deleted_on_strava_at = null, erase_after = null, kept_at = null
    where a.imported_at is distinct from excluded.imported_at;
  return null;
end;
$$;

revoke execute on function private.follow_strava_activity() from public, anon, authenticated, service_role;

create or replace function private.lock_followed_strava_activity(p_user_id uuid, p_activity_id bigint)
returns private.followed_strava_activities
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_row private.followed_strava_activities;
begin
  perform 1 from public.user_profiles p where p.id = p_user_id for share;
  perform pg_advisory_xact_lock(hashtext('achievements:' || p_user_id::text));
  select a.* into v_row from private.followed_strava_activities a
   where a.user_id = p_user_id and a.activity_id = p_activity_id
     for update;
  return v_row;
end;
$$;

revoke execute on function private.lock_followed_strava_activity(uuid, bigint) from public, anon, authenticated, service_role;

create or replace function public.follows_strava_activity(p_user_id uuid, p_activity_id bigint)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1 from private.followed_strava_activities a
     where a.user_id = p_user_id and a.activity_id = p_activity_id and a.deleted_on_strava_at is null);
$$;

revoke execute on function public.follows_strava_activity(uuid, bigint) from public, anon, authenticated;
grant execute on function public.follows_strava_activity(uuid, bigint) to service_role;

-- ─────────────────────────── An edit on Strava ───────────────────────────

-- Called twice for a crop. The first call takes the name and the type and
-- answers 'track_changed' when the figures moved on Strava and nobody has
-- changed them here; the worker then stores the new track, which queues the
-- matching and scoring every rewritten track gets, and calls again with
-- p_track_stored to take the figures. Until then what is held stays as it was,
-- so a worker that dies in between does the crop on its next attempt.
--
-- 'done'           nothing more to do
-- 'track_changed'  store the new track, then call again
-- 'gone'           the run is not here
create or replace function public.take_strava_edit(
  p_user_id uuid,
  p_activity_id bigint,
  p_name text,
  p_activity_type text,
  p_sport text,
  p_started_at timestamptz,
  p_distance_m numeric,
  p_duration_s numeric,
  p_elevation_m numeric default null,
  p_avg_bpm integer default null,
  p_track_stored boolean default false,
  p_track_url text default null,
  p_bests jsonb default '{}'::jsonb
)
returns text
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_seen private.followed_strava_activities;
  v_run public.runs;
  v_name text := nullif(p_name, '');
  v_meta jsonb;
  v_moved boolean;
begin
  v_seen := private.lock_followed_strava_activity(p_user_id, p_activity_id);
  if v_seen.user_id is null or v_seen.deleted_on_strava_at is not null then
    return 'gone';
  end if;
  select r.* into v_run from public.runs r
   where r.user_id = p_user_id and r.source = 'strava' and r.external_id = 'strava:' || p_activity_id
     for update;
  if not found then
    return 'gone';
  end if;
  v_meta := coalesce(v_run.metadata, '{}'::jsonb);

  if v_seen.activity_type is null then
    return 'done';
  end if;
  if v_name is not null and v_name is distinct from v_seen.name
     and (v_meta ->> 'title') is not distinct from v_seen.name then
    v_meta := v_meta || jsonb_build_object('title', v_name);
    v_seen.name := v_name;
  end if;
  if p_activity_type is not null and p_activity_type <> v_seen.activity_type
     and v_run.activity_type = v_seen.activity_type then
    v_run.activity_type := p_activity_type;
    v_meta := v_meta || jsonb_build_object('strava_activity_type', p_sport);
    v_seen.activity_type := p_activity_type;
  end if;

  v_moved := (p_started_at, p_distance_m, p_duration_s)
               is distinct from (v_seen.started_at, v_seen.distance_m, v_seen.duration_s)
         and (v_run.started_at, v_run.distance_m::numeric, v_run.duration_s::numeric)
               is not distinct from (v_seen.started_at, v_seen.distance_m, v_seen.duration_s);
  if v_moved and p_track_stored then
    v_run.started_at := p_started_at;
    v_run.distance_m := p_distance_m;
    v_run.duration_s := p_duration_s;
    v_run.fastest_5k_s := (p_bests ->> 'fastest_5k_s')::integer;
    v_run.fastest_10k_s := (p_bests ->> 'fastest_10k_s')::integer;
    v_run.fastest_half_marathon_s := (p_bests ->> 'fastest_half_marathon_s')::integer;
    v_run.fastest_marathon_s := (p_bests ->> 'fastest_marathon_s')::integer;
    if p_track_url is not null then
      v_run.track_url := p_track_url;
      v_meta := v_meta - 'strava_track';
    end if;
    if p_elevation_m is not null then
      v_run.elevation_gain_m := p_elevation_m;
      v_meta := v_meta || jsonb_build_object('elevation_m', p_elevation_m);
    end if;
    if p_avg_bpm > 0 and v_meta ? 'avg_bpm' then
      v_meta := v_meta || jsonb_build_object('avg_bpm', p_avg_bpm);
    end if;
    v_seen.started_at := p_started_at;
    v_seen.distance_m := p_distance_m;
    v_seen.duration_s := p_duration_s;
    v_moved := false;
  end if;

  update public.runs r
     set metadata = v_meta,
         activity_type = v_run.activity_type,
         started_at = v_run.started_at,
         distance_m = v_run.distance_m,
         duration_s = v_run.duration_s,
         elevation_gain_m = v_run.elevation_gain_m,
         track_url = v_run.track_url,
         fastest_5k_s = v_run.fastest_5k_s,
         fastest_10k_s = v_run.fastest_10k_s,
         fastest_half_marathon_s = v_run.fastest_half_marathon_s,
         fastest_marathon_s = v_run.fastest_marathon_s
   where r.id = v_run.id
     and (r.metadata, r.activity_type, r.started_at, r.distance_m, r.duration_s)
           is distinct from (v_meta, v_run.activity_type, v_run.started_at, v_run.distance_m, v_run.duration_s);
  update private.followed_strava_activities a
     set name = v_seen.name, activity_type = v_seen.activity_type, started_at = v_seen.started_at,
         distance_m = v_seen.distance_m, duration_s = v_seen.duration_s
   where a.user_id = p_user_id and a.activity_id = p_activity_id;
  return case when v_moved then 'track_changed' else 'done' end;
end;
$$;

revoke execute on function public.take_strava_edit(uuid, bigint, text, text, text, timestamptz, numeric, numeric, numeric, integer, boolean, text, jsonb) from public, anon, authenticated;
grant execute on function public.take_strava_edit(uuid, bigint, text, text, text, timestamptz, numeric, numeric, numeric, integer, boolean, text, jsonb) to service_role;

-- ─────────────────────────── A deletion on Strava ───────────────────────────

create or replace function private.strava_deletes_on_for(p_user_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (select 1 from private.feature_flags where name = 'strava_deletes' and enabled)
     and private.feature_flag_on_for('recently_deleted', p_user_id)
     and private.feature_flag_on_for('recently_deleted_runs', p_user_id);
$$;

revoke execute on function private.strava_deletes_on_for(uuid) from public, anon, authenticated, service_role;

-- The caller holds the locks and has written deleted_on_strava_at.
--
-- 46 hours after Strava's event, so an hourly sweep is inside the 48. Never
-- less than 12 from now: an event that waited out a long outage would
-- otherwise erase the run the moment it was put in the trash.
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

-- Asked first with p_confirmed false, so a deletion of something not here costs
-- no request to Strava, and again once Strava has answered that the activity is
-- gone.
--
-- 'not_followed'     no run here came from this activity over the link
-- 'already_known'    acted on, or remembered, before
-- 'ask_strava'       (not confirmed) a run is here
-- 'removed'          in Recently deleted now, and the runner is told
-- 'already_deleted'  the runner had deleted it here; it is erased sooner now
-- 'not_here'         the run was erased before this
-- 'kept'             its fundraiser took money, or it is still being recorded
-- 'waiting'          a switch is off; the sweep acts once it is on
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
  if v_row.user_id is null then
    return 'not_followed';
  end if;
  if v_row.deleted_on_strava_at is not null then
    return 'already_known';
  end if;
  if not p_confirmed then
    return 'ask_strava';
  end if;
  update private.followed_strava_activities a
     set deleted_on_strava_at = least(p_deleted_at, now())
   where a.user_id = p_user_id and a.activity_id = p_activity_id;
  if not private.strava_deletes_on_for(p_user_id) then
    return 'waiting';
  end if;
  return private.trash_run_deleted_on_strava(p_user_id, p_activity_id);
end;
$$;

revoke execute on function public.remove_run_deleted_on_strava(uuid, bigint, timestamptz, boolean) from public, anon, authenticated;
grant execute on function public.remove_run_deleted_on_strava(uuid, bigint, timestamptz, boolean) to service_role;

-- The Edge Function's record of a deletion, one row per runner the athlete is
-- linked to. None linked: nothing here may be read or removed for the athlete.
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
   where i.provider = 'strava' and i.external_id = p_athlete_id::text and i.disconnected_at is null
  on conflict (user_id, activity_id) do nothing;
$$;

revoke execute on function public.report_strava_deletion(bigint, bigint, bigint) from public, anon, authenticated;
grant execute on function public.report_strava_deletion(bigint, bigint, bigint) to service_role;

-- An hour is long past the job the Edge Function queued for the report, and
-- 12 attempts is what that job has (STRAVA_EVENT_MAX_ATTEMPTS).
create or replace function private.requeue_reported_strava_deletions()
returns void
language plpgsql
volatile
security definer
set search_path = ''
as $$
begin
  delete from private.reported_strava_deletions d where d.reported_at < now() - interval '30 days';
  insert into public.jobs (kind, payload, max_attempts)
  select distinct on (d.athlete_id, d.activity_id) 'strava_event', jsonb_build_object(
           'object_type', 'activity', 'object_id', d.activity_id, 'aspect_type', 'delete',
           'owner_id', d.athlete_id, 'event_time', d.event_time), 12
    from private.reported_strava_deletions d
   where d.reported_at < now() - interval '1 hour'
     and not exists (
       select 1 from public.jobs j
        where j.kind = 'strava_event' and j.status in ('queued', 'running')
          and j.payload ->> 'aspect_type' = 'delete' and j.payload ->> 'object_id' = d.activity_id::text)
   order by d.athlete_id, d.activity_id, d.event_time;
end;
$$;

revoke execute on function private.requeue_reported_strava_deletions() from public, anon, authenticated, service_role;

-- The run and its files for good. One restored meanwhile goes through the trash
-- again, which gathers its files and refuses a run whose fundraiser has taken
-- money since.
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
  end loop;
  delete from private.followed_strava_activities a where a.user_id = p_user_id and a.activity_id = p_activity_id;
end;
$$;

revoke execute on function private.erase_run_deleted_on_strava(uuid, bigint) from public, anon, authenticated, service_role;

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

-- What is held about a run goes once the run is neither here nor in the trash.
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
  return v_count;
end;
$$;

revoke execute on function private.forget_gone_strava_activities() from public, anon, authenticated, service_role;

select cron.schedule('sweep-strava-deletions', '23 * * * *', $$select private.sweep_strava_deletions()$$);
select cron.schedule('forget-gone-strava-activities', '41 5 * * *', $$select private.forget_gone_strava_activities()$$);

-- From 20280422110000_deleted_items.sql, showing the earlier end a run deleted
-- on Strava has, and that restoring it does not keep it. Dropped first because
-- its return columns change.
drop function public.list_deleted_items(timestamptz, integer);
create function public.list_deleted_items(p_before timestamptz default null, p_limit integer default 100)
returns table (
  item_kind text,
  item_id uuid,
  name text,
  item_date timestamptz,
  deleted_at timestamptz,
  expires_at timestamptz,
  gone_on_strava boolean
)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
begin
  perform private.require_recently_deleted();
  return query
  select d.item_kind, d.item_id, d.name, d.item_date, d.deleted_at,
         least(d.deleted_at + private.deleted_item_lifetime(), s.erase_after), s.erase_after is not null
    from public.deleted_items d
    left join private.followed_strava_activities s
      on s.user_id = v_uid and d.item_kind = 'run' and s.kept_at is null
     and d.links ->> 'external_id' = 'strava:' || s.activity_id
   where d.user_id = v_uid
     and d.deleted_at > now() - private.deleted_item_lifetime()
     and (p_before is null or d.deleted_at < p_before)
   order by d.deleted_at desc, d.item_id
   limit least(greatest(coalesce(p_limit, 100), 1), 200);
end;
$$;

revoke execute on function public.list_deleted_items(timestamptz, integer) from public, anon;
grant execute on function public.list_deleted_items(timestamptz, integer) to authenticated;
