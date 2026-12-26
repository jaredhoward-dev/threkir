-- Files no row names, deletes that arrive late, and a workout saved again
-- after it was deleted (decisions § 3408).
--
--   1. Stray files. `runs/{user}/{run}.*` and `run-photos/{user}/{photo}.*`
--      objects that nothing in the database names: left by an app killed
--      between a file and its row, or by a worker writing while its run was
--      being deleted. A nightly pass counts them, and while
--      `run_file_stray_sweep` is on lists up to 200 of them in
--      private.run_file_erasures, which the `run_file_erase` job already works
--      through. That list is read again right before each batch is erased, and
--      Storage refuses its owner any upload to a run that is on it, so a run
--      saved meanwhile keeps its files. Off, a pass only counts.
--   2. move_to_trash and the new delete_run_for_good take the `updated_at` the
--      caller read. A request that arrives after the run was kept and uploaded
--      again finds a newer stamp and does nothing. delete_run_for_good lists
--      the files in the transaction that deletes the row, so none goes while
--      the row stays.
--   3. A gym workout in Recently deleted is not inserted again under its id,
--      as a run is not (20280501100000). Nor, for an hour, is one whose delete
--      arrived before its first save: there was no row to put in the trash.
--
-- Locks (docs/backend/migration_locks.md): CREATE TRIGGER takes SHARE ROW
-- EXCLUSIVE on gym_workouts for an instant, and no other busy table is locked.
-- No rows are read or rewritten.

-- ─────────────────────────── 1. Stray files ───────────────────────────

insert into private.feature_flags (name, enabled)
values ('run_file_stray_sweep', false)
on conflict (name) do nothing;

-- Counts only: no ids and no paths.
create table private.stray_run_file_passes (
  ran_at timestamptz primary key default clock_timestamp(),
  armed boolean not null,
  listed integer not null,
  counts jsonb not null
);
alter table private.stray_run_file_passes enable row level security;
revoke all on private.stray_run_file_passes from public, anon, authenticated, service_role;
comment on table private.stray_run_file_passes is
  'What each nightly pass of private.sweep_stray_run_files found and listed, as counts, kept 90 days. armed false is a dry run (decisions § 3408).';

-- Whose file an object is and what it is named after. `known` is false for a
-- name under those ids that no writer in this repo makes. No row at all when
-- the name does not start with two ids.
create or replace function private.run_file_ids(p_bucket text, p_name text)
returns table (user_id uuid, file_id uuid, known boolean)
language sql
immutable
set search_path = ''
as $$
  select split_part(p_name, '/', 1)::uuid,
         left(split_part(p_name, '/', 2), 36)::uuid,
         case p_bucket
           when 'runs' then p_name ~ '^[^/]{36}/[^/.]{36}(\.hr|\.matched|\.smoothed)?\.json\.gz$'
           when 'run-photos' then p_name ~ '^[^/]{36}/[^/._]{36}(_512)?\.(jpg|jpeg|png|webp)$'
           else false
         end
   where p_name ~ '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}/[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}[._]';
$$;

revoke execute on function private.run_file_ids(text, text) from public, anon, authenticated, service_role;

-- One row per run or photo whose files nothing names. Every file under the id
-- must be one we know and 30 days old: the phone and both watches send a file
-- again on every try, which moves its date, and a run stays in Recently
-- deleted for 28. The age is a constant so that no call can ask for less.
create or replace function private.stray_run_files()
returns table (bucket text, user_id uuid, file_id uuid, paths text[], has_account boolean)
language sql
stable
security definer
set search_path = ''
as $$
  with grouped as materialized (
    select o.bucket_id, i.user_id, i.file_id, array_agg(o.name order by o.name) as paths
      from storage.objects o
      cross join lateral private.run_file_ids(o.bucket_id, o.name) i
     where o.bucket_id in ('runs', 'run-photos')
     group by o.bucket_id, i.user_id, i.file_id
    having bool_and(i.known and coalesce(greatest(o.created_at, o.updated_at) < now() - interval '30 days', false))
  ),
  trashed_photos as materialized (
    select p.value ->> 'id' as photo_id, null::text as path
      from public.deleted_items d
      cross join lateral jsonb_array_elements(
        coalesce(d.content -> 'run_photos', '[]'::jsonb) || coalesce(d.internal -> 'run_photos', '[]'::jsonb)) p
     where d.item_kind = 'run'
    union all
    select null, x.path
      from public.deleted_items d
      cross join lateral jsonb_array_elements_text(coalesce(d.internal -> 'photo_paths', '[]'::jsonb)) x(path)
     where d.item_kind = 'run'
  ),
  -- A job on its way may be about to write the row, or the file, it is for.
  busy as materialized (
    select coalesce(j.payload ->> 'run_id', j.payload ->> 'photo_id') as file_id
      from public.jobs j
     where j.status in ('queued', 'running')
  )
  select g.bucket_id, g.user_id, g.file_id, g.paths,
         exists (select 1 from auth.users u where u.id = g.user_id)
    from grouped g
   where not exists (select 1 from private.run_file_erasures e
                      where e.run_id = g.file_id or e.photo_paths && g.paths)
     and not exists (select 1 from busy b where b.file_id = g.file_id::text)
     and not exists (select 1 from public.data_export_jobs x
                      where x.user_id = g.user_id and x.status in ('queued', 'running'))
     and case g.bucket_id
       when 'runs' then
         not exists (select 1 from public.runs r where r.id = g.file_id)
         and not exists (select 1 from public.deleted_items d where d.item_kind = 'run' and d.item_id = g.file_id)
         -- Put aside, not deleted: private.restore_held_strava_activities needs its map.
         and not exists (select 1 from private.held_strava_activities h where h.run_id = g.file_id)
       else
         -- By id too: the phone makes the row first and names its file last.
         not exists (select 1 from public.run_photos p where p.id = g.file_id)
         and not exists (select 1 from public.run_photos p
                          where p.storage_path = any(g.paths) or p.thumb_512_path = any(g.paths))
         and not exists (select 1 from trashed_photos t
                          where t.photo_id = g.file_id::text or t.path = any(g.paths))
     end;
$$;

revoke execute on function private.stray_run_files() from public, anon, authenticated, service_role;

-- Exports under `runs/{user}/exports/` are the export reap's (decisions § 1144).
create or replace function private.stray_run_file_counts()
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select jsonb_build_object(
    'runs', count(*) filter (where s.has_account and s.bucket = 'runs'),
    'photos', count(*) filter (where s.has_account and s.bucket = 'run-photos'),
    'files', coalesce(sum(cardinality(s.paths)) filter (where s.has_account), 0),
    'accounts', count(distinct s.user_id) filter (where s.has_account),
    'left_no_account', count(*) filter (where not s.has_account),
    'left_unrecognised', (
      select count(*)
        from storage.objects o
        left join lateral private.run_file_ids(o.bucket_id, o.name) i on true
       where o.bucket_id in ('runs', 'run-photos')
         and i.known is not true
         and not (o.bucket_id = 'runs' and o.name like '%/exports/%')))
    from private.stray_run_files() s;
$$;

revoke execute on function private.stray_run_file_counts() from public, anon, authenticated, service_role;

-- A listed photo stands under its own id: private.run_file_erasures is keyed by
-- the id its files are named after.
create or replace function private.sweep_stray_run_files()
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_armed boolean := coalesce(
    (select f.enabled from private.feature_flags f where f.name = 'run_file_stray_sweep'), false);
  v_counts jsonb := private.stray_run_file_counts();
  v_listed integer := 0;
begin
  if v_armed then
    insert into private.run_file_erasures (user_id, run_id, photo_paths)
    select s.user_id, s.file_id, case s.bucket when 'run-photos' then s.paths else '{}' end
      from private.stray_run_files() s
     where s.has_account
     order by s.bucket desc, s.user_id, s.file_id
     limit 200
    on conflict (user_id, run_id) do nothing;
    get diagnostics v_listed = row_count;
    perform private.enqueue_run_file_erase();
  end if;
  insert into private.stray_run_file_passes (armed, listed, counts) values (v_armed, v_listed, v_counts);
  delete from private.stray_run_file_passes p where p.ran_at < now() - interval '90 days';
  return v_counts || jsonb_build_object('armed', v_armed, 'listed', v_listed);
end;
$$;

revoke execute on function private.sweep_stray_run_files() from public, anon, authenticated, service_role;

-- From 20280501100000_deleted_runs.sql, plus two reasons to leave a photo: the
-- phone's row for it does not name it yet, or a run in the trash needs it.
create or replace function private.run_file_erasure_objects(p_user_id uuid, p_run_id uuid, p_photo_paths text[])
returns table (bucket_id text, name text)
language sql
stable
security definer
set search_path = ''
as $$
  select o.bucket_id, o.name from storage.objects o
   where o.bucket_id = 'runs'
     and o.name collate "C" >= p_user_id::text || '/' || p_run_id::text || '.'
     and o.name collate "C" < p_user_id::text || '/' || p_run_id::text || '/'
  union
  select o.bucket_id, o.name from storage.objects o
   where o.bucket_id = 'run-photos'
     and o.name in (
       select x.path from unnest(p_photo_paths) p(path)
        cross join lateral (values
          (p.path),
          (regexp_replace(p.path, '(\.[^./]*)$', '_512\1')),
          (p.path || '_512.jpg')) x(path))
     and not exists (select 1 from public.run_photos rp where rp.storage_path = o.name or rp.thumb_512_path = o.name)
     and not exists (select 1 from private.run_file_ids(o.bucket_id, o.name) i
                       join public.run_photos rp on rp.id = i.file_id)
     and not exists (select 1 from public.deleted_items d
                      where d.user_id = p_user_id and d.item_kind = 'run'
                        and d.internal -> 'photo_paths' ? o.name);
$$;

select cron.schedule(
  'sweep-stray-run-files',
  '13 5 * * *',
  $$select private.sweep_stray_run_files()$$
);

-- ─────────────────────────── 2. A delete that arrives late ───────────────────────────

-- Holds one of the runner's runs until the transaction ends, taking the locks
-- private.put_run_in_trash takes and in its order. `changed` when the run is
-- not the version the caller read; a null version asks for none.
create or replace function private.hold_run_version(p_user_id uuid, p_id uuid, p_expected_updated_at timestamptz)
returns text
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_updated_at timestamptz;
begin
  perform 1 from public.user_profiles p where p.id = p_user_id for share;
  perform pg_advisory_xact_lock(hashtext('achievements:' || p_user_id::text));
  select r.updated_at into v_updated_at
    from public.runs r where r.id = p_id and r.user_id = p_user_id for update;
  if not found then
    return 'not_found';
  end if;
  if p_expected_updated_at is not null and v_updated_at is distinct from p_expected_updated_at then
    return 'changed';
  end if;
  return 'held';
end;
$$;

revoke execute on function private.hold_run_version(uuid, uuid, timestamptz) from public, anon, authenticated, service_role;

-- Workouts deleted before they were saved: a session discarded while its first
-- save was still on the way. An hour outlasts any request.
create table private.unsaved_gym_workout_deletes (
  user_id uuid not null references auth.users (id) on delete cascade,
  workout_id uuid not null,
  deleted_at timestamptz not null default now(),
  primary key (user_id, workout_id)
);
alter table private.unsaved_gym_workout_deletes enable row level security;
revoke all on private.unsaved_gym_workout_deletes from public, anon, authenticated, service_role;

-- A save and a delete of one workout take turns, so whichever is second sees
-- what the first did.
create or replace function private.lock_gym_workout(p_id uuid)
returns void
language sql
volatile
set search_path = ''
as $$
  select pg_advisory_xact_lock(hashtext('gym_workout:' || p_id::text));
$$;

revoke execute on function private.lock_gym_workout(uuid) from public, anon, authenticated, service_role;

create or replace function private.note_unsaved_gym_workout_delete(p_user_id uuid, p_id uuid)
returns void
language plpgsql
volatile
security definer
set search_path = ''
as $$
begin
  delete from private.unsaved_gym_workout_deletes u
   where u.user_id = p_user_id and u.deleted_at < now() - interval '1 hour';
  -- One already in the trash can still be restored, which this would stop.
  if not exists (select 1 from public.gym_workouts w where w.id = p_id)
     and not exists (select 1 from public.deleted_items d
                      where d.user_id = p_user_id and d.item_kind = 'gym_workout' and d.item_id = p_id) then
    insert into private.unsaved_gym_workout_deletes (user_id, workout_id) values (p_user_id, p_id)
    on conflict (user_id, workout_id) do update set deleted_at = now();
  end if;
end;
$$;

revoke execute on function private.note_unsaved_gym_workout_delete(uuid, uuid) from public, anon, authenticated, service_role;

-- Dropped, not overloaded: with both, a call that names two arguments would
-- match either. An app that sends two still matches this one.
drop function public.move_to_trash(text, uuid);

-- From 20280501100000_deleted_runs.sql, plus p_expected_updated_at and the note
-- of a workout that was not there.
create function public.move_to_trash(p_kind text, p_id uuid, p_expected_updated_at timestamptz default null)
returns text
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_held text;
begin
  perform private.require_recently_deleted();
  if private.deleted_item_tables(p_kind) is null or p_id is null then
    raise exception 'move_to_trash: a known kind of item and its id are needed'
      using errcode = 'invalid_parameter_value';
  end if;
  if p_kind = 'run' and not private.recently_deleted_runs_enabled() then
    raise exception 'recently deleted is not switched on for runs' using errcode = 'feature_not_supported';
  end if;
  if p_expected_updated_at is not null then
    if p_kind <> 'run' then
      raise exception 'move_to_trash: only a run is matched on its updated_at'
        using errcode = 'invalid_parameter_value';
    end if;
    v_held := private.hold_run_version(auth.uid(), p_id, p_expected_updated_at);
    if v_held <> 'held' then
      return v_held;
    end if;
  end if;
  if p_kind = 'gym_workout' then
    perform private.lock_gym_workout(p_id);
  end if;
  if private.put_in_trash(auth.uid(), p_kind, p_id) is not null then
    return 'moved';
  end if;
  if p_kind = 'gym_workout' then
    perform private.note_unsaved_gym_workout_delete(auth.uid(), p_id);
  end if;
  return 'not_found';
end;
$$;

revoke execute on function public.move_to_trash(text, uuid, timestamptz) from public, anon;
grant execute on function public.move_to_trash(text, uuid, timestamptz) to authenticated;

comment on function public.move_to_trash(text, uuid, timestamptz) is
  'Puts one of the caller''s items in Recently deleted: moved, or not_found. With p_expected_updated_at, for a run only, changed and nothing done when the run is not that version (decisions § 3408).';

-- Asks no switch: this is the delete for a runner without the trash too. A run
-- whose fundraiser took money is refused by the guard on runs.
create function public.delete_run_for_good(p_id uuid, p_expected_updated_at timestamptz default null)
returns text
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_held text;
  v_photos jsonb;
begin
  if v_uid is null then
    raise exception 'delete_run_for_good: not signed in' using errcode = 'insufficient_privilege';
  end if;
  if p_id is null then
    raise exception 'delete_run_for_good: a run is needed' using errcode = 'invalid_parameter_value';
  end if;
  v_held := private.hold_run_version(v_uid, p_id, p_expected_updated_at);
  if v_held <> 'held' then
    return v_held;
  end if;
  select jsonb_agg(x.path) into v_photos
    from public.run_photos p
    cross join lateral (values (p.storage_path), (p.thumb_512_path)) x(path)
   where p.run_id = p_id and x.path <> '';
  delete from public.runs r where r.id = p_id;
  perform private.erase_run_files(v_uid, p_id, v_photos);
  return 'deleted';
end;
$$;

revoke execute on function public.delete_run_for_good(uuid, timestamptz) from public, anon;
grant execute on function public.delete_run_for_good(uuid, timestamptz) to authenticated;

comment on function public.delete_run_for_good(uuid, timestamptz) is
  'Deletes one of the caller''s runs with no way back and lists its files for the run_file_erase job, in one transaction: deleted, not_found, or changed with nothing done when the run is not the version of p_expected_updated_at (decisions § 3408).';

-- ─────────────────────────── 3. A workout saved again ───────────────────────────

-- The gym half of private.runs_skip_trashed, and skipped for its reason. A
-- restore takes the item out of the trash before it writes the row, and a save
-- of a workout still here is an update.
create or replace function private.gym_workouts_skip_trashed()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform private.lock_gym_workout(new.id);
  if (exists (
       select 1 from public.deleted_items d
        where d.user_id = new.user_id and d.item_kind = 'gym_workout' and d.item_id = new.id
          and d.deleted_at > now() - private.deleted_item_lifetime())
      or exists (
       select 1 from private.unsaved_gym_workout_deletes u
        where u.user_id = new.user_id and u.workout_id = new.id
          and u.deleted_at > now() - interval '1 hour'))
     and private.feature_flag_on_for('recently_deleted', new.user_id)
     and not exists (select 1 from public.gym_workouts w where w.id = new.id) then
    return null;
  end if;
  return new;
end;
$$;

revoke execute on function private.gym_workouts_skip_trashed() from public, anon, authenticated, service_role;

create trigger gym_workouts_a_skip_trashed
  before insert on public.gym_workouts
  for each row execute function private.gym_workouts_skip_trashed();
