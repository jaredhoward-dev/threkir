-- Runs in Recently deleted (issue #1684 P3.6, decisions § 3224).
--
--   * move_to_trash('run', id) keeps the run and the rows that hang off it.
--     private.run_references() says, for every column that points at a run,
--     whether its rows are kept, worked out again, dropped, or stop the delete;
--     deleted_runs_test.sql compares it with the catalogue, so a table added
--     later fails there until it is named.
--   * Its own switch, `recently_deleted_runs`, on top of `recently_deleted`,
--     and off: with it off move_to_trash refuses a run and nothing else about
--     deleting one changes.
--   * What the account's own export already gives goes in `content`. Other
--     people's rows (kudos, comments, who it was shared with) and the server's
--     own working rows go in the new `internal` column, which the export does
--     not read. When someone whose rows are in there deletes their account,
--     theirs go from it.
--   * A restore puts the rows back with threkir.restoring_run set for its own
--     transaction, which no API caller can do. While it is set nothing is
--     queued or announced, and the triggers that judge a new row leave a
--     restored one as it was.
--   * The files stay where they are. Storage refuses them to the owner as well
--     while the run is in the trash, so neither an older app's clean-up nor a
--     phone saving its copy again can touch them. Past 28 days, or deleted for
--     good, they are listed in private.run_file_erasures and the worker erases
--     them (`run_file_erase`), as it does orphaned route photos.
--   * A run in the trash is not inserted again under its id or its external id:
--     the insert is skipped, as for a held Strava activity.
--
-- Refused: a run still being recorded, and one whose fundraiser has donations,
-- since a payment must always find its row.
--
-- Locks (docs/backend/migration_locks.md): the new table's key locks auth.users
-- first and deleted_items second, the order an account deletion takes them in;
-- deleted_items is empty in production. Every busy table's change is a file of
-- its own, because a live run save holds `runs` while its triggers write `jobs`
-- and `notifications`: 20280501090000 (jobs) before this one, and
-- 20280501100100 to 20280501100400 (notifications, runs, storage.objects,
-- user_profiles) after it.

create table private.run_file_erasures (
  user_id uuid not null references auth.users (id) on delete cascade,
  run_id uuid not null,
  photo_paths text[] not null default '{}',
  requested_at timestamptz not null default now(),
  primary key (user_id, run_id)
);
alter table private.run_file_erasures enable row level security;
revoke all on private.run_file_erasures from public, anon, authenticated, service_role;

alter table public.deleted_items drop constraint deleted_items_item_kind_check;
alter table public.deleted_items add constraint deleted_items_item_kind_check
  check (item_kind in ('food', 'gym_workout', 'gym_routine', 'session_plan', 'run'));
alter table public.deleted_items add column internal jsonb not null default '{}'::jsonb;
comment on column public.deleted_items.internal is
  'Trashed runs only: other people''s rows and the server''s own working rows, kept for a restore and left out of the data export (decisions § 3224).';
create index deleted_items_people on public.deleted_items using gin ((internal -> 'people'))
  where item_kind = 'run';

-- ─────────────────────────── What points at a run ───────────────────────────

-- `treatment`: keep (in the trash, back on a restore), recalculate (cleared by
-- the delete, worked out or linked again by the restore), drop (gone for good),
-- block (the delete is refused while there is one), stay (names a run by id with
-- no foreign key and is left alone). `parent` is set where the column points at
-- a kept table instead of the run. `person` names whose row it is, null when it
-- is always the runner's; `exported` says whether the runner's own export gives
-- it. Kept tables come after the ones they point at.
create or replace function private.run_references()
returns table (ord integer, rel text, col text, parent text, treatment text, person text, exported boolean)
language sql
immutable
set search_path = ''
as $$
  values
    (1,  'run_photos', 'run_id', null, 'keep', 'owner_id', true),
    (2,  'run_gear', 'run_id', null, 'keep', null, true),
    (3,  'run_matched_tracks', 'run_id', null, 'keep', null, false),
    (4,  'run_track_extents', 'run_id', null, 'keep', null, false),
    -- After the extents, whose insert writes a hash row of its own.
    (5,  'private.run_track_scored_hash', 'run_id', null, 'keep', null, false),
    (6,  'run_route_coverage', 'run_id', null, 'keep', null, false),
    (7,  'run_motion', 'run_id', null, 'keep', null, true),
    (8,  'private.run_signal_quality', 'run_id', null, 'keep', null, false),
    (9,  'private.run_attestations', 'run_id', null, 'keep', null, false),
    (10, 'private.withheld_run_hr', 'run_id', null, 'keep', null, false),
    (11, 'segment_efforts', 'run_id', null, 'keep', null, true),
    (12, 'global_segment_efforts', 'run_id', null, 'keep', null, true),
    (13, 'private.segment_effort_state_log', 'effort_id', 'global_segment_efforts', 'keep', null, false),
    (14, 'park_course_attempts', 'run_id', null, 'keep', null, true),
    (15, 'personal_record_improvements', 'run_id', null, 'keep', null, true),
    (16, 'run_kudos', 'run_id', null, 'keep', 'user_id', true),
    (17, 'run_reactions', 'run_id', null, 'keep', 'user_id', true),
    (18, 'run_comments', 'run_id', null, 'keep', 'author_id', true),
    (19, 'run_comment_likes', 'comment_id', 'run_comments', 'keep', 'user_id', true),
    (20, 'run_shares', 'run_id', null, 'keep', 'recipient_id', false),
    -- Good for 48 hours and only while the run is live, which a trashed one is not.
    (52, 'private.run_safety_links', 'run_id', null, 'drop', null, false),
    (22, 'private.plan_workout_link_refusals', 'run_id', null, 'keep', null, false),
    (23, 'fundraisers', 'run_id', null, 'keep', null, true),
    -- The runner's own only. A follower's copy of "finished a run" goes, and
    -- nothing sends it again.
    (24, 'notifications', 'run_id', null, 'keep', 'user_id', true),
    (50, 'notifications', 'comment_id', 'run_comments', 'drop', null, false),
    (51, 'live_run_pings', 'run_id', null, 'drop', null, false),
    (60, 'donations', 'fundraiser_id', 'fundraisers', 'block', null, false),
    (61, 'payment_refunds', 'donation_id', 'donations', 'block', null, false),
    (70, 'plan_workouts', 'completed_run_id', null, 'recalculate', null, false),
    (71, 'event_results', 'run_id', null, 'recalculate', null, false),
    (72, 'personal_records', 'run_id', null, 'recalculate', null, false),
    (80, 'run_deletions', 'run_id', null, 'recalculate', null, false),
    (90, 'notifications', 'activity_id', null, 'stay', null, false),
    (91, 'achievements', 'source_id', null, 'stay', null, false),
    (92, 'reports', 'target_id', null, 'stay', null, false),
    (93, 'private.share_link_daily', 'entity_id', null, 'stay', null, false),
    (94, 'private.held_strava_activities', 'run_id', null, 'stay', null, false),
    (95, 'private.run_track_same_samples', 'run_id', null, 'stay', null, false),
    (96, 'private.health_backlog_drain', 'last_run_id', null, 'stay', null, false),
    (97, 'private.run_file_erasures', 'run_id', null, 'stay', null, false);
$$;

revoke execute on function private.run_references() from public, anon, authenticated, service_role;

create or replace function private.run_reference_table(p_rel text)
returns regclass
language sql
stable
set search_path = ''
as $$ select (case when p_rel like '%.%' then p_rel else 'public.' || p_rel end)::regclass $$;

revoke execute on function private.run_reference_table(text) from public, anon, authenticated, service_role;

-- From 20280422110000_deleted_items.sql, plus the run.
create or replace function private.deleted_item_tables(p_kind text)
returns text[]
language sql
immutable
set search_path = ''
as $$
  select case p_kind
    when 'food' then array['food_log']
    when 'gym_workout' then array['gym_workouts', 'gym_sets']
    when 'gym_routine' then array['gym_routines', 'gym_routine_exercises', 'gym_routine_sets']
    when 'session_plan' then array['session_plans', 'session_plan_blocks', 'session_plan_items']
    when 'run' then array['runs'] || array(
      select r.rel from private.run_references() r where r.treatment = 'keep' order by r.ord)
  end;
$$;

-- From 20280422110000_deleted_items.sql, plus the run.
create or replace function private.owns_live_item(p_user_id uuid, p_kind text, p_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select case p_kind
    when 'food' then exists (select 1 from public.food_log f where f.id = p_id and f.user_id = p_user_id)
    when 'gym_workout' then exists (select 1 from public.gym_workouts w where w.id = p_id and w.user_id = p_user_id)
    when 'gym_routine' then exists (select 1 from public.gym_routines r where r.id = p_id and r.author_id = p_user_id)
    when 'session_plan' then exists (select 1 from public.session_plans p where p.id = p_id and p.author_id = p_user_id)
    when 'run' then exists (select 1 from public.runs r where r.id = p_id and r.user_id = p_user_id)
    else false
  end;
$$;

-- ─────────────────────────── Into the trash ───────────────────────────

-- The caller has checked the switches, that p_user_id is who is asking, and
-- holds the profile row. False when that runner has no such run.
create or replace function private.put_run_in_trash(p_user_id uuid, p_id uuid)
returns boolean
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_run public.runs;
  v_ref record;
  v_where text;
  v_mine jsonb;
  v_rest jsonb;
  v_content jsonb;
  v_internal jsonb := '{}'::jsonb;
  v_people text[] := '{}';
  v_more text[];
begin
  -- Every write to runs takes this before its row, so taking it after would
  -- deadlock with one.
  perform pg_advisory_xact_lock(hashtext('achievements:' || p_user_id::text));
  -- Also stops a new kudos, comment or photo until this commits.
  select r.* into v_run from public.runs r where r.id = p_id and r.user_id = p_user_id for update;
  if not found then
    return false;
  end if;
  if v_run.metadata ->> 'in_progress' = 'true' and v_run.concluded_at is null then
    raise exception 'move_to_trash: this run is still being recorded' using errcode = 'object_in_use';
  end if;

  v_content := jsonb_build_object('runs', jsonb_build_array(to_jsonb(v_run)));
  for v_ref in select * from private.run_references() r where r.treatment = 'keep' order by r.ord loop
    v_where := case
      when v_ref.parent is null then format('t.%I = %L', v_ref.col, p_id)
      else format('t.%I in (select p.id from %s p where p.run_id = %L)', v_ref.col, private.run_reference_table(v_ref.parent), p_id)
    end;
    if v_ref.rel = 'notifications' then
      v_where := v_where || format(' and t.user_id = %L', p_user_id);
    end if;
    execute format('select 1 from %s t where %s for update', private.run_reference_table(v_ref.rel), v_where);
    execute format(
      'select coalesce(jsonb_agg(to_jsonb(t) order by to_jsonb(t)::text) filter (where %2$s), ''[]''),
              coalesce(jsonb_agg(to_jsonb(t) order by to_jsonb(t)::text) filter (where not (%2$s)), ''[]''),
              coalesce(array_agg(distinct %4$s) filter (where %5$s), ''{}'')
         from %1$s t where %3$s',
      private.run_reference_table(v_ref.rel),
      case when not v_ref.exported then 'false'
           when v_ref.person is null then 'true'
           else format('t.%I = %L', v_ref.person, p_user_id) end,
      v_where,
      case when v_ref.person is null then 'null::text' else format('t.%I::text', v_ref.person) end,
      case when v_ref.person is null then 'false' else format('t.%I <> %L', v_ref.person, p_user_id) end
    ) into v_mine, v_rest, v_more;
    if v_mine <> '[]'::jsonb then
      v_content := v_content || jsonb_build_object(v_ref.rel, v_mine);
    end if;
    if v_rest <> '[]'::jsonb then
      v_internal := v_internal || jsonb_build_object(v_ref.rel, v_rest);
    end if;
    v_people := v_people || v_more;
  end loop;

  -- After the locks above, so none can arrive unseen.
  if exists (select 1 from public.fundraisers f join public.donations d on d.fundraiser_id = f.id where f.run_id = p_id) then
    raise exception 'move_to_trash: this run''s fundraiser has donations' using errcode = 'object_in_use';
  end if;

  v_internal := v_internal || jsonb_build_object(
    'people', to_jsonb(array(select distinct u from unnest(v_people) u)),
    -- Read again by the restore: the file can be rewritten meanwhile, by a
    -- consent withdrawal taking the heart rate out of it.
    'track_version', public.runs_track_object_version(v_run.track_url),
    'photo_paths', coalesce((
      select jsonb_agg(x.path)
        from public.run_photos p
        cross join lateral (values (p.storage_path), (p.thumb_512_path)) x(path)
       where p.run_id = p_id and x.path <> ''), '[]'::jsonb),
    -- Work queued for the run finds no run and ends, so the restore queues it
    -- again.
    'jobs', coalesce((
      select jsonb_agg(jsonb_build_object('kind', j.kind, 'payload', j.payload))
        from public.jobs j
       where j.status in ('queued', 'running')
         and (j.kind in ('map_match', 'segment_match', 'run_climb', 'run_motion', 'distance_recompute', 'duration_repair')
                and j.payload ->> 'run_id' = p_id::text
              or j.kind = 'photo_process'
                and j.payload ->> 'photo_id' in (select p.id::text from public.run_photos p where p.run_id = p_id))), '[]'::jsonb),
    'plan_workouts', coalesce((
      select jsonb_agg(jsonb_build_object(
               'id', w.id, 'completed_at', w.completed_at,
               'auto', exists (select 1 from private.plan_workout_auto_links a where a.workout_id = w.id)))
        from public.plan_workouts w where w.completed_run_id = p_id), '[]'::jsonb),
    -- Times still waiting to be looked at for an impossible speed. The sweep
    -- forgets one whose row has gone.
    'outlier_checks', coalesce((
      select jsonb_agg(q.effort_id)
        from private.segment_effort_outlier_queue q
        join public.global_segment_efforts e on e.id = q.effort_id
       where e.run_id = p_id), '[]'::jsonb),
    'event_results', coalesce((
      select jsonb_agg(e.id) from public.event_results e where e.run_id = p_id), '[]'::jsonb));

  delete from public.runs r where r.id = p_id;
  -- A workout this run had ticked can already hold another run of that day.
  -- Only the matcher can have put it there, and its mark is lost to the
  -- foreign key's own update of the row; without it the tick would read as the
  -- runner's and the restore would leave it.
  insert into private.plan_workout_auto_links (workout_id)
  select w.id
    from jsonb_to_recordset(v_internal -> 'plan_workouts') as t(id uuid)
    join public.plan_workouts w on w.id = t.id
   where w.completed_run_id is not null
  on conflict (workout_id) do nothing;

  -- An id already in the trash is an item a phone saved again after it was
  -- deleted. The copy deleted last is the one to keep.
  insert into public.deleted_items (user_id, item_kind, item_id, name, item_date, content, internal, links)
  values (p_user_id, 'run', p_id, left(nullif(btrim(v_run.metadata ->> 'title'), ''), 200), v_run.started_at, v_content, v_internal,
          jsonb_strip_nulls(jsonb_build_object('external_id', coalesce(
            v_run.external_id,
            case when v_run.source = 'strava' then 'strava:' || (v_run.metadata ->> 'strava_id') end))))
  on conflict (user_id, item_kind, item_id) do update
    set name = excluded.name, item_date = excluded.item_date, content = excluded.content,
        internal = excluded.internal, links = excluded.links, deleted_at = excluded.deleted_at;
  return true;
end;
$$;

revoke execute on function private.put_run_in_trash(uuid, uuid) from public, anon, authenticated, service_role;

-- Strava says once that an activity was hidden, so a run in the trash is
-- narrowed there, or its restore would show it to everyone again. Never widens,
-- and answers false when the run is no longer in the trash.
create or replace function public.narrow_trashed_strava_run(
  p_user_id uuid, p_run_id uuid, p_is_public boolean, p_followers_only boolean, p_strava_audience text)
returns boolean
language plpgsql
volatile
security definer
set search_path = ''
as $$
begin
  update public.deleted_items d
     set content = jsonb_set(d.content, '{runs,0}', (d.content #> '{runs,0}') || jsonb_build_object(
           'is_public', p_is_public and coalesce((d.content #>> '{runs,0,is_public}')::boolean, false),
           'followers_only', p_followers_only and (
             coalesce((d.content #>> '{runs,0,is_public}')::boolean, false)
             or coalesce((d.content #>> '{runs,0,followers_only}')::boolean, false)),
           'metadata', (coalesce(nullif(d.content #> '{runs,0,metadata}', 'null'::jsonb), '{}'::jsonb) - 'strava_audience')
             || jsonb_strip_nulls(jsonb_build_object('strava_audience', p_strava_audience))))
   where d.user_id = p_user_id and d.item_kind = 'run' and d.item_id = p_run_id;
  return found;
end;
$$;

revoke execute on function public.narrow_trashed_strava_run(uuid, uuid, boolean, boolean, text) from public, anon, authenticated;
grant execute on function public.narrow_trashed_strava_run(uuid, uuid, boolean, boolean, text) to service_role;

-- ─────────────────────────── Out of the trash ───────────────────────────

-- Saved rows whose other end has gone since: a commenter who deleted their
-- account, a shoe or a route the runner deleted. They get what a live row would
-- have had, read from the foreign keys: the row goes where the key cascades,
-- and the link is emptied where it is set null.
create or replace function private.prune_saved_rows(p_rel regclass, p_rows jsonb)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_fk record;
  v_rows jsonb := p_rows;
begin
  for v_fk in
    select a.attname as col, c.confrelid::regclass as parent, f.attname as parent_col,
           c.confdeltype as on_delete, c.confrelid = c.conrelid as own
      from pg_catalog.pg_constraint c
      join pg_catalog.pg_attribute a on a.attrelid = c.conrelid and a.attnum = c.conkey[1]
      join pg_catalog.pg_attribute f on f.attrelid = c.confrelid and f.attnum = c.confkey[1]
     where c.conrelid = p_rel and c.contype = 'f' and c.confrelid <> 'public.runs'::regclass
     -- A row's own table last, once every other key has taken its share.
     order by (c.confrelid = c.conrelid), a.attname
  loop
    if v_fk.own then
      with recursive saved as (
        select s.value, s.ordinality from jsonb_array_elements(v_rows) with ordinality s
      ), alive as (
        select s.value, s.ordinality from saved s where s.value ->> v_fk.col is null
        union all
        select s.value, s.ordinality from saved s join alive p on s.value ->> v_fk.col = p.value ->> v_fk.parent_col
      )
      select coalesce(jsonb_agg(a.value order by a.ordinality), '[]'::jsonb) into v_rows from alive a;
    else
      execute format(
        'select coalesce(jsonb_agg(case when s.alive then s.value else s.value || jsonb_build_object(%1$L, null) end order by s.n)
                           filter (where s.alive or %4$L = ''n''), ''[]'')
           from (select e.value, e.ordinality as n,
                        e.value ->> %1$L is null
                          or exists (select 1 from %2$s p where p.%3$I::text = e.value ->> %1$L) as alive
                   from jsonb_array_elements($1) with ordinality e) s',
        v_fk.col, v_fk.parent, v_fk.parent_col, v_fk.on_delete
      ) into v_rows using v_rows;
    end if;
  end loop;
  return v_rows;
end;
$$;

revoke execute on function private.prune_saved_rows(regclass, jsonb) from public, anon, authenticated, service_role;

-- private.insert_saved_rows for any schema, writing generated ids as saved.
create or replace function private.insert_saved_rows_as_is(p_rel regclass, p_rows jsonb)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_columns text;
begin
  if coalesce(jsonb_array_length(p_rows), 0) = 0 then
    return;
  end if;
  select string_agg(quote_ident(a.attname), ', ' order by a.attnum)
    into v_columns
    from pg_catalog.pg_attribute a
   where a.attrelid = p_rel
     and a.attnum > 0
     and not a.attisdropped
     and a.attgenerated = ''
     and (p_rows -> 0) ? a.attname::text;
  execute format(
    'insert into %1$s (%2$s) overriding system value select %2$s from jsonb_populate_recordset(null::%1$s, $1)',
    p_rel, v_columns
  ) using p_rows;
end;
$$;

revoke execute on function private.insert_saved_rows_as_is(regclass, jsonb) from public, anon, authenticated, service_role;

-- Which workouts the run ticked, as before the delete. The matcher then goes
-- over the days involved, so a run that took the tick meanwhile finds its own
-- workout again. A workout the runner has since skipped, ticked by hand or
-- given another run by hand keeps that.
create or replace function private.relink_plan_workouts(p_run public.runs, p_ticks jsonb)
returns void
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_tick record;
  v_day date;
  v_days date[] := array[private.athlete_local_date(
    (select us.prefs ->> 'time_zone' from public.user_settings us where us.user_id = p_run.user_id), p_run.started_at)];
begin
  perform pg_advisory_xact_lock(hashtext('plan_match:' || p_run.user_id::text));
  for v_tick in
    select t.id, t.completed_at, t.auto from jsonb_to_recordset(p_ticks) as t(id uuid, completed_at timestamptz, auto boolean)
  loop
    -- Not the runner taking a run off a workout, so no refusal is recorded.
    perform set_config('threkir.plan_matcher', 'on', true);
    update public.plan_workouts w
       set completed_run_id = p_run.id, completed_at = v_tick.completed_at, manually_completed = false
     where w.id = v_tick.id
       and w.skipped_at is null and not w.manually_completed
       and (w.completed_run_id is null
            or exists (select 1 from private.plan_workout_auto_links a where a.workout_id = w.id))
    returning w.scheduled_date into v_day;
    if found then
      if v_tick.auto then
        insert into private.plan_workout_auto_links (workout_id) values (v_tick.id) on conflict (workout_id) do nothing;
      else
        delete from private.plan_workout_auto_links a where a.workout_id = v_tick.id;
      end if;
      v_days := v_days || v_day;
    end if;
    perform set_config('threkir.plan_matcher', 'off', true);
  end loop;
  for v_day in select distinct d from unnest(v_days) d order by d loop
    perform private.rematch_plan_day(p_run.user_id, v_day);
  end loop;
  -- The matcher stamps the time it ran on a tick it moved back here.
  perform set_config('threkir.plan_matcher', 'on', true);
  update public.plan_workouts w
     set completed_at = t.completed_at
    from jsonb_to_recordset(p_ticks) as t(id uuid, completed_at timestamptz)
   where w.id = t.id and w.completed_run_id = p_run.id and w.completed_at is distinct from t.completed_at;
  perform set_config('threkir.plan_matcher', 'off', true);
end;
$$;

revoke execute on function private.relink_plan_workouts(public.runs, jsonb) from public, anon, authenticated, service_role;

-- Raises unique_violation, which restore_deleted_item answers as `conflict`,
-- when anything saved since stands in the way. The caller has taken the item
-- out of the trash and holds the profile row.
create or replace function private.restore_run(p_item public.deleted_items)
returns void
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_run public.runs;
  v_ref record;
  v_rel regclass;
  v_rows jsonb;
  v_version text;
begin
  perform pg_advisory_xact_lock(hashtext('achievements:' || p_item.user_id::text));
  perform set_config('threkir.restoring_run', 'on', true);
  perform private.insert_saved_rows_as_is(
    'public.runs'::regclass, private.prune_saved_rows('public.runs'::regclass, p_item.content -> 'runs'));
  select r.* into v_run from public.runs r where r.id = p_item.item_id;
  if not found then
    raise unique_violation using message = 'restore_run: the run was not put back';
  end if;

  for v_ref in select * from private.run_references() r where r.treatment = 'keep' order by r.ord loop
    v_rel := private.run_reference_table(v_ref.rel);
    -- What the run's own insert has just made: a default shoe, a pending match,
    -- a new improvement.
    if v_ref.parent is null then
      execute format('delete from %s t where t.%I = $1', v_rel, v_ref.col) using p_item.item_id;
    end if;
    v_rows := private.prune_saved_rows(v_rel,
      coalesce(p_item.content -> v_ref.rel, '[]'::jsonb) || coalesce(p_item.internal -> v_ref.rel, '[]'::jsonb));
    if v_ref.rel = 'notifications' then
      perform set_config('threkir.restoring_run', 'rows', true);
    end if;
    perform private.insert_saved_rows_as_is(v_rel, v_rows);
    perform set_config('threkir.restoring_run', 'on', true);
  end loop;

  -- The delete kept each moderator's decision for a later upload of the same
  -- run. The times are back with their decision on them.
  delete from private.segment_effort_decision_tombstones t
   using public.global_segment_efforts e
   where e.run_id = p_item.item_id and e.state = t.state
     and t.user_id = e.user_id and t.global_segment_id = e.global_segment_id
     and t.started_at = e.started_at and t.time_seconds = e.time_seconds;

  insert into private.segment_effort_outlier_queue (effort_id)
  select e.id
    from jsonb_array_elements_text(p_item.internal -> 'outlier_checks') x(id)
    join public.global_segment_efforts e on e.id = x.id::uuid
   where not exists (select 1 from private.segment_effort_outlier_queue q where q.effort_id = e.id);

  perform private.relink_plan_workouts(v_run, p_item.internal -> 'plan_workouts');
  update public.event_results e
     set run_id = p_item.item_id
   where e.user_id = p_item.user_id and e.run_id is null
     and e.id in (select x.id::uuid from jsonb_array_elements_text(p_item.internal -> 'event_results') x(id));

  perform set_config('threkir.restoring_run', '', true);

  -- Consent given while the run was in the trash gave back what every live run
  -- had withheld, and not this one's.
  if private.health_data_consented(v_run.user_id)
     and exists (select 1 from private.withheld_run_hr h where h.run_id = v_run.id) then
    perform private.restore_withheld_health_records(v_run.user_id);
  end if;

  insert into public.jobs (kind, payload)
  select j.kind, j.payload from jsonb_to_recordset(p_item.internal -> 'jobs') as j(kind text, payload jsonb)
  on conflict do nothing;
  v_version := public.runs_track_object_version(v_run.track_url);
  if v_version is distinct from p_item.internal ->> 'track_version' and v_version is not null then
    insert into public.jobs (kind, payload)
    select k.kind, jsonb_build_object('run_id', v_run.id, 'user_id', v_run.user_id)
      from unnest(array['map_match', 'segment_match', 'run_motion']) k(kind)
    on conflict do nothing;
  end if;
end;
$$;

revoke execute on function private.restore_run(public.deleted_items) from public, anon, authenticated, service_role;

-- From 20280425100000_mcp_deletes_to_trash.sql, plus the run.
create or replace function private.put_in_trash(p_user_id uuid, p_kind text, p_id uuid)
returns timestamptz
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_name text;
  v_date timestamptz;
  v_content jsonb;
  v_links jsonb := '{}'::jsonb;
begin
  -- A consent withdrawal updates this row, so the two take turns and a health
  -- value cannot reach the trash after the withdrawal has emptied it.
  perform 1 from public.user_profiles p where p.id = p_user_id for share;

  if p_kind = 'food' then
    if not private.health_data_consented(p_user_id) then
      return null;
    end if;
    select f.item_name, f.started_at, jsonb_build_object('food_log', jsonb_build_array(to_jsonb(f)))
      into v_name, v_date, v_content
      from public.food_log f
     where f.id = p_id and f.user_id = p_user_id
       for update;
    if not found then
      return null;
    end if;
    delete from public.food_log f where f.id = p_id;

  elsif p_kind = 'gym_workout' then
    perform 1 from public.gym_workouts w where w.id = p_id and w.user_id = p_user_id for update;
    if not found then
      return null;
    end if;
    perform 1 from public.gym_sets s where s.workout_id = p_id for update;
    select w.title, w.started_at, jsonb_build_object(
             'gym_workouts', jsonb_build_array(to_jsonb(w)),
             'gym_sets', coalesce((
               select jsonb_agg(to_jsonb(s) order by s.set_index, s.id)
                 from public.gym_sets s where s.workout_id = p_id), '[]'::jsonb))
      into v_name, v_date, v_content
      from public.gym_workouts w
     where w.id = p_id;
    v_links := jsonb_build_object('app_requests', coalesce((
      select jsonb_agg(to_jsonb(q) - 'user_id' - 'workout_id') from private.mcp_gym_workout_requests q
       where q.user_id = p_user_id and q.workout_id = p_id), '[]'::jsonb));
    delete from public.gym_workouts w where w.id = p_id;

  elsif p_kind = 'gym_routine' then
    perform 1 from public.gym_routines r where r.id = p_id and r.author_id = p_user_id for update;
    if not found then
      return null;
    end if;
    perform 1 from public.gym_routine_exercises e where e.routine_id = p_id for update;
    perform 1
       from public.gym_routine_sets s
       join public.gym_routine_exercises e on e.id = s.routine_exercise_id
      where e.routine_id = p_id
        for update of s;
    select r.title, jsonb_build_object(
             'gym_routines', jsonb_build_array(to_jsonb(r)),
             'gym_routine_exercises', coalesce((
               select jsonb_agg(to_jsonb(e) order by e.position, e.id)
                 from public.gym_routine_exercises e where e.routine_id = p_id), '[]'::jsonb),
             'gym_routine_sets', coalesce((
               select jsonb_agg(to_jsonb(s) order by e.position, e.id, s.set_index, s.id)
                 from public.gym_routine_sets s
                 join public.gym_routine_exercises e on e.id = s.routine_exercise_id
                where e.routine_id = p_id), '[]'::jsonb))
      into v_name, v_content
      from public.gym_routines r
     where r.id = p_id;
    v_links := jsonb_build_object(
      'event_ids', coalesce((select jsonb_agg(e.id) from public.events e where e.gym_routine_id = p_id), '[]'::jsonb),
      'app_requests', coalesce((
        select jsonb_agg(to_jsonb(q) - 'user_id' - 'routine_id') from private.mcp_gym_routine_requests q
         where q.user_id = p_user_id and q.routine_id = p_id), '[]'::jsonb));
    delete from public.gym_routines r where r.id = p_id;

  elsif p_kind = 'run' then
    if not private.put_run_in_trash(p_user_id, p_id) then
      return null;
    end if;
    return now() + private.deleted_item_lifetime();

  else
    perform 1 from public.session_plans p where p.id = p_id and p.author_id = p_user_id for update;
    if not found then
      return null;
    end if;
    perform 1 from public.session_plan_blocks b where b.plan_id = p_id for update;
    perform 1 from public.session_plan_items i where i.plan_id = p_id for update;
    select p.title, jsonb_build_object(
             'session_plans', jsonb_build_array(to_jsonb(p)),
             'session_plan_blocks', coalesce((
               select jsonb_agg(to_jsonb(b) order by b.position, b.id)
                 from public.session_plan_blocks b where b.plan_id = p_id), '[]'::jsonb),
             'session_plan_items', coalesce((
               select jsonb_agg(to_jsonb(i) order by i.position, i.id)
                 from public.session_plan_items i where i.plan_id = p_id), '[]'::jsonb))
      into v_name, v_content
      from public.session_plans p
     where p.id = p_id;
    v_links := jsonb_build_object(
      'event_ids', coalesce((select jsonb_agg(e.id) from public.events e where e.session_plan_id = p_id), '[]'::jsonb),
      'app_request_ids', coalesce((
        select jsonb_agg(q.request_id) from private.mcp_session_plan_requests q
         where q.user_id = p_user_id and q.plan_id = p_id), '[]'::jsonb));
    delete from public.session_plans p where p.id = p_id;
  end if;

  -- An id already in the trash is an item a phone saved again after it was
  -- deleted. The copy deleted last is the one to keep.
  insert into public.deleted_items (user_id, item_kind, item_id, name, item_date, content, links)
  values (p_user_id, p_kind, p_id, v_name, v_date, v_content, v_links)
  on conflict (user_id, item_kind, item_id) do update
    set name = excluded.name, item_date = excluded.item_date, content = excluded.content,
        links = excluded.links, deleted_at = excluded.deleted_at;
  return now() + private.deleted_item_lifetime();
end;
$$;

-- From 20280425100000_mcp_deletes_to_trash.sql, plus the runs' own switch.
create or replace function public.move_to_trash(p_kind text, p_id uuid)
returns text
language plpgsql
volatile
security definer
set search_path = ''
as $$
begin
  perform private.require_recently_deleted();
  if private.deleted_item_tables(p_kind) is null or p_id is null then
    raise exception 'move_to_trash: a known kind of item and its id are needed'
      using errcode = 'invalid_parameter_value';
  end if;
  if p_kind = 'run' and not private.recently_deleted_runs_enabled() then
    raise exception 'recently deleted is not switched on for runs' using errcode = 'feature_not_supported';
  end if;
  return case when private.put_in_trash(auth.uid(), p_kind, p_id) is null then 'not_found' else 'moved' end;
end;
$$;

-- From 20280425100000_mcp_deletes_to_trash.sql, plus the run.
create or replace function public.restore_deleted_item(p_kind text, p_id uuid)
returns text
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_tables text[] := private.deleted_item_tables(p_kind);
  v_item public.deleted_items;
  v_table text;
  v_club uuid;
  v_events uuid[];
  v_same_meal uuid[];
begin
  perform private.require_recently_deleted();
  if v_tables is null or p_id is null then
    raise exception 'restore_deleted_item: a known kind of item and its id are needed'
      using errcode = 'invalid_parameter_value';
  end if;
  perform 1 from public.user_profiles p where p.id = v_uid for share;
  if p_kind = 'food' then
    perform private.lock_food_undo(v_uid);
    -- Read before the entry leaves the trash, which holds what it was an undo of.
    v_same_meal := array(select private.food_undo_chain(v_uid, p_id));
  end if;

  begin
    delete from public.deleted_items d
     where d.user_id = v_uid and d.item_kind = p_kind and d.item_id = p_id
       and d.deleted_at > now() - private.deleted_item_lifetime()
    returning d.* into v_item;
    if not found then
      return case when private.owns_live_item(v_uid, p_kind, p_id) then 'already_restored' else 'not_found' end;
    end if;

    -- The undo delete_food_entry returns logs the entry again under this
    -- request_id; a restore on top would count the meal twice.
    if p_kind = 'food' and exists (
      select 1 from public.food_log f
       where f.user_id = v_uid and f.id = any(v_same_meal) and f.id <> p_id) then
      raise unique_violation;
    end if;

    v_club := (v_item.content #>> array[v_tables[1], '0', 'club_id'])::uuid;
    if v_club is not null and not private.is_club_admin(v_club) then
      v_item.content := jsonb_set(v_item.content, array[v_tables[1], '0', 'club_id'], 'null'::jsonb);
    end if;
    if p_kind = 'gym_routine' and private.organiser_dispute_hidden('gym_routine', p_id) then
      v_item.content := jsonb_set(v_item.content, '{gym_routines,0,is_public_template}', 'false'::jsonb);
    end if;

    -- An exercise the runner has deleted since leaves the sets their name, as
    -- its `on delete set null` does for a live set.
    if p_kind = 'gym_workout' then
      v_item.content := jsonb_set(v_item.content, '{gym_sets}', coalesce((
        select jsonb_agg(case
                 when exists (select 1 from public.exercises e where e.id = (s.value ->> 'exercise_id')::uuid) then s.value
                 else s.value || '{"exercise_id":null}'
               end order by s.ordinality)
          from jsonb_array_elements(v_item.content -> 'gym_sets') with ordinality s), '[]'::jsonb));
    end if;

    if p_kind = 'run' then
      perform private.restore_run(v_item);
      return 'restored';
    end if;

    foreach v_table in array v_tables loop
      perform private.insert_saved_rows(v_table, v_item.content -> v_table);
    end loop;
  exception when unique_violation then
    return 'conflict';
  end;

  if p_kind in ('gym_routine', 'session_plan') then
    select array_agg(l.id::uuid) into v_events
      from jsonb_array_elements_text(v_item.links -> 'event_ids') l(id);
  end if;
  if p_kind = 'gym_workout' then
    insert into private.mcp_gym_workout_requests as q (user_id, request_id, payload_hash, workout_id, content_hash, created_at)
    select v_uid, a.request_id, a.payload_hash, p_id, a.content_hash, a.created_at
      from jsonb_to_recordset(v_item.links -> 'app_requests')
        as a(request_id text, payload_hash text, content_hash text, created_at timestamptz)
    on conflict (user_id, request_id) do update
      set workout_id = excluded.workout_id
      where q.workout_id is null and q.payload_hash = excluded.payload_hash;
  elsif p_kind = 'gym_routine' then
    update public.events e
       set gym_routine_id = p_id
      from public.gym_routines r
     where e.id = any(v_events)
       and r.id = p_id
       and (r.is_public_template or r.club_id = e.club_id)
       and e.gym_routine_id is null and e.session_plan_id is null
       and private.is_event_organiser(e.club_id);
    insert into private.mcp_gym_routine_requests as q (user_id, request_id, payload_hash, routine_id, content_hash, created_at)
    select v_uid, a.request_id, a.payload_hash, p_id, a.content_hash, a.created_at
      from jsonb_to_recordset(v_item.links -> 'app_requests')
        as a(request_id text, payload_hash text, content_hash text, created_at timestamptz)
    on conflict (user_id, request_id) do update
      set routine_id = excluded.routine_id
      where q.routine_id is null and q.payload_hash = excluded.payload_hash;
  elsif p_kind = 'session_plan' then
    update public.events e
       set session_plan_id = p_id
     where e.id = any(v_events)
       and e.gym_routine_id is null and e.session_plan_id is null
       and private.is_event_organiser(e.club_id);
    update private.mcp_session_plan_requests q
       set plan_id = p_id
     where q.user_id = v_uid and q.plan_id is null
       and v_item.links -> 'app_request_ids' ? q.request_id;
  end if;
  return 'restored';
end;
$$;

-- ─────────────────────────── Not saved again beside it ───────────────────────────

-- A phone that has not heard of the delete, or the next Strava sync. Skipped,
-- not refused, as runs_skip_held_activity is and for its reason. Off while the
-- runner could not restore it. A save of a run still here is an update, even
-- when it has since taken the external id of one in the trash.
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
  return new;
end;
$$;

revoke execute on function private.runs_skip_trashed() from public, anon, authenticated, service_role;

-- From 20280327100000_mcp_refusals_any_connected_app.sql, plus the refusal of a
-- request whose run is in the trash.
create or replace function public.mcp_log_manual_run(payload jsonb)
returns table (id uuid, started_at timestamptz, is_public boolean, followers_only boolean, repeated boolean, refusal text)
language plpgsql
security definer
set search_path = ''
as $$
declare
  c_creates_a_day constant integer := 30;
  c_max_duration_s constant integer := 864000;
  c_max_distance_m constant numeric := 2000000;
  c_slowest_s_per_km constant numeric := 3600;
  c_earliest_start constant timestamptz := '2000-01-01T00:00:00Z';
  v_uid uuid := private.mcp_training_write_gate();
  v_key text;
  v_request text;
  v_external text;
  v_fastest numeric;
  v_challenge uuid;
  v_prior public.runs%rowtype;
  v_clash record;
  v_activity text;
  v_started timestamptz;
  v_distance numeric;
  v_duration numeric;
  v_elevation numeric;
  v_pref text;
  v_public boolean;
  v_followers boolean;
  v_allowed boolean;
  v_retry integer;
  v_id uuid;
begin
  if payload is null or jsonb_typeof(payload) <> 'object' then
    raise exception 'The run must be an object.' using errcode = 'MCPV1';
  end if;
  for v_key in select jsonb_object_keys(payload) loop
    if v_key not in ('activity_type', 'started_at', 'distance_m', 'duration_s', 'elevation_gain_m', 'request_id') then
      raise exception 'A manual run has no field "%".', v_key using errcode = 'MCPV1';
    end if;
  end loop;

  if payload ? 'request_id' and jsonb_typeof(payload -> 'request_id') <> 'null' then
    if jsonb_typeof(payload -> 'request_id') <> 'string'
       or (payload ->> 'request_id') !~ '^[A-Za-z0-9_-]{8,64}$' then
      raise exception 'request_id must be 8 to 64 letters, digits, - or _, such as a UUID.' using errcode = 'MCPV1';
    end if;
    v_request := payload ->> 'request_id';
    v_external := 'mcp:' || v_request;
  end if;

  v_activity := coalesce(payload ->> 'activity_type', 'run');
  if v_activity not in ('run', 'walk', 'hike', 'cycle', 'stroller') then
    raise exception 'activity_type must be one of run, walk, hike, cycle or stroller.' using errcode = 'MCPV1';
  end if;

  if jsonb_typeof(payload -> 'started_at') is distinct from 'string' then
    raise exception 'started_at is required, as a date and time with its offset.' using errcode = 'MCPV1';
  end if;
  begin
    v_started := (payload ->> 'started_at')::timestamptz;
  exception when others then
    raise exception 'started_at is not a date and time.' using errcode = 'MCPV1';
  end;
  if (payload ->> 'started_at') !~ '^\d{4}-\d{2}-\d{2}[T ]\d{2}:\d{2}(:\d{2}(\.\d+)?)?\s*(Z|z|[+-]\d{2}(:?\d{2})?)$' then
    raise exception 'started_at must be a date and time with its offset, e.g. 2026-12-18T07:30:00-05:00.' using errcode = 'MCPV1';
  end if;

  if jsonb_typeof(payload -> 'distance_m') is distinct from 'number' then
    raise exception 'distance_m is required, in metres.' using errcode = 'MCPV1';
  end if;
  v_distance := (payload ->> 'distance_m')::numeric;
  if v_distance <= 0 then
    raise exception 'distance_m must be more than 0.' using errcode = 'MCPV1';
  end if;
  if v_distance > c_max_distance_m then
    raise exception 'distance_m is over % km; check it is in metres.', trunc(c_max_distance_m / 1000)::bigint using errcode = 'MCPV1';
  end if;

  if jsonb_typeof(payload -> 'duration_s') is distinct from 'number' then
    raise exception 'duration_s is required, in seconds.' using errcode = 'MCPV1';
  end if;
  v_duration := (payload ->> 'duration_s')::numeric;
  if v_duration <> trunc(v_duration) or v_duration <= 0 then
    raise exception 'duration_s must be a whole number of seconds over 0.' using errcode = 'MCPV1';
  end if;
  if v_duration >= c_max_duration_s then
    raise exception 'duration_s must be under % hours (% s); no single activity is that long.',
      c_max_duration_s / 3600, c_max_duration_s using errcode = 'MCPV1';
  end if;

  if payload ? 'elevation_gain_m' and jsonb_typeof(payload -> 'elevation_gain_m') <> 'null' then
    if jsonb_typeof(payload -> 'elevation_gain_m') <> 'number' then
      raise exception 'elevation_gain_m must be a number of metres.' using errcode = 'MCPV1';
    end if;
    v_elevation := (payload ->> 'elevation_gain_m')::numeric;
    if v_elevation < 0 or v_elevation > 20000 then
      raise exception 'elevation_gain_m must be between 0 and 20000 metres.' using errcode = 'MCPV1';
    end if;
  end if;

  -- One log at a time per runner, so neither two calls with one request_id nor
  -- two with different ones can both pass the checks below.
  perform pg_advisory_xact_lock(hashtextextended('mcp_log_manual_run:' || v_uid, 0));

  if v_external is not null then
    select * into v_prior from public.runs r where r.user_id = v_uid and r.external_id = v_external;
    if found then
      if v_prior.started_at is distinct from v_started
         or v_prior.activity_type is distinct from v_activity
         or v_prior.distance_m is distinct from round(v_distance, 2)
         or v_prior.duration_s is distinct from v_duration::integer
         or v_prior.elevation_gain_m is distinct from v_elevation then
        raise exception 'That request_id already belongs to a run with different details, so nothing was saved. Send a new request_id for a different run; to change a run already logged, use the Threkir app.'
          using errcode = 'MCPV1';
      end if;
      return query select v_prior.id, v_prior.started_at, v_prior.is_public, v_prior.followers_only, true, null::text;
      return;
    end if;
    -- runs_skip_trashed would drop the insert, after the day's slot was spent.
    if exists (select 1 from public.deleted_items d
                where d.user_id = v_uid and d.item_kind = 'run' and d.links ->> 'external_id' = v_external) then
      raise exception 'That request_id already logged a run, which was deleted since, so nothing was saved. Send a new request_id only if the runner wants it logged again.'
        using errcode = 'MCPV1';
    end if;
  end if;

  if v_started > now() then
    raise exception 'started_at is in the future; only a run already done can be logged.' using errcode = 'MCPV1';
  end if;
  if v_started + make_interval(secs => v_duration::double precision) > now() then
    raise exception 'That run would end in the future; check started_at (when it started, not when it ended) and duration_s.'
      using errcode = 'MCPV1';
  end if;
  if v_started < c_earliest_start then
    raise exception 'started_at is before the year 2000; check the year.' using errcode = 'MCPV1';
  end if;

  if v_duration > v_distance / 1000 * c_slowest_s_per_km then
    raise exception 'That is slower than 1 km an hour; check the distance and the time. If it is right, add it in the Threkir app.'
      using errcode = 'MCPV1';
  end if;
  if private.run_pace_is_impossible(v_activity, v_distance, v_duration) then
    v_fastest := private.fastest_plausible_s_per_km(v_activity, v_distance);
    raise exception 'That is faster than % s a km, quicker than any world record for a % of that distance; the distance or the time is wrong, or in the wrong unit. Send distance_m in metres and duration_s in seconds.',
      v_fastest, v_activity
      using errcode = 'MCPV1';
  end if;

  select c.allowed, c.retry_after_seconds into v_allowed, v_retry
    from public.check_rate_limit(v_uid, 'mcp_manual_run_create_day', c_creates_a_day, 86400) c;
  if not v_allowed then
    v_retry := greatest(coalesce(v_retry, 0), 60);
    raise exception 'Connected apps can log at most % runs a day; try again in %.',
      c_creates_a_day,
      case when v_retry >= 3600 then ceil(v_retry / 3600.0)::integer || ' hour(s)'
           else ceil(v_retry / 60.0)::integer || ' minute(s)' end
      using errcode = 'MCPL1';
  end if;

  -- After the spend and answered rather than raised: a raise would roll the
  -- spend back, so a caller could probe for a hidden activity's start and
  -- length without limit. A clash costs one of the day's logs.
  select * into v_clash from private.clashing_run(v_uid, v_started, v_duration);
  if found then
    if private.mcp_source_hidden(v_clash.source) then
      return query select null::uuid, null::timestamptz, null::boolean, null::boolean, false,
        'An activity is already in the history at that time, from a source connected apps cannot see (Apple Health, Health Connect, Strava or Garmin). The runner can look at it in the Threkir app, and add this one there if it really is a second activity.';
      return;
    end if;
    return query select null::uuid, null::timestamptz, null::boolean, null::boolean, false,
      format('A run is already in the history at that time (run_id %s), so this looks like the same one. If it really is a second activity, the runner can add it in the Threkir app.', v_clash.id);
    return;
  end if;

  select s.prefs ->> 'privacy_default' into v_pref
    from public.user_settings s
   where s.user_id = v_uid;
  v_public := v_pref is not distinct from 'public';
  v_followers := v_pref is not distinct from 'followers';

  insert into public.runs (
    user_id, started_at, duration_s, distance_m, elevation_gain_m, source,
    activity_type, metadata, is_public, followers_only, external_id
  ) values (
    v_uid, v_started, v_duration::integer, v_distance, v_elevation, 'app',
    v_activity, jsonb_build_object('manual_entry', true), v_public, v_followers, v_external
  )
  returning runs.id into v_id;

  -- recomputeChallengesForRun's selection: my_active_challenges' window
  -- (started, and ended no more than 7 days ago), then
  -- challengesToRecomputeForRun's filter (a positive goal, not yet completed,
  -- the run's start inside [starts_at, ends_at)).
  for v_challenge in
    select c.id
      from public.challenge_participants pp
      join public.challenges c on c.id = pp.challenge_id
     where pp.user_id = v_uid
       and now() >= c.starts_at
       and now() < c.ends_at + interval '7 days'
       and pp.completed_at is null
       and c.goal_value > 0
       and v_started >= c.starts_at
       and v_started < c.ends_at
  loop
    begin
      perform public.recompute_challenge_completion(v_challenge, v_uid);
    exception when others then
      raise warning 'mcp_log_manual_run: challenge recompute failed (%)', sqlstate;
    end;
  end loop;

  return query
    select r.id, r.started_at, r.is_public, r.followers_only, false, null::text
      from public.runs r
     where r.id = v_id;
end;
$$;

-- ─────────────────────────── The files ───────────────────────────

-- {user_id}/{run_id}.json.gz and the files named after it (.hr, .matched,
-- .smoothed). Photo files need nothing here: their only read policy asks for a
-- run_photos row, and a delete through the Storage API needs that read.
create or replace function private.is_trashed_run_file(p_name text)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1 from (
      select d.item_id as run_id from public.deleted_items d
       where d.user_id = (select auth.uid()) and d.item_kind = 'run'
      union all
      select e.run_id from private.run_file_erasures e where e.user_id = (select auth.uid())
    ) t
    where t.run_id::text = split_part(split_part(p_name, '/', 2), '.', 1)
      and not exists (select 1 from public.runs r where r.id = t.run_id)
  );
$$;

revoke execute on function private.is_trashed_run_file(text) from public, anon;
grant execute on function private.is_trashed_run_file(text) to authenticated;

-- A singleton: the job carries nothing and works through the whole list.
create or replace function private.enqueue_run_file_erase()
returns void
language sql
volatile
security definer
set search_path = ''
as $$
  insert into public.jobs (kind, payload)
  select 'run_file_erase', '{}'::jsonb
   where exists (select 1 from private.run_file_erasures)
     and not exists (select 1 from public.jobs j where j.kind = 'run_file_erase' and j.status = 'queued');
$$;

revoke execute on function private.enqueue_run_file_erase() from public, anon, authenticated, service_role;

create or replace function private.erase_run_files(p_user_id uuid, p_run_id uuid, p_photo_paths jsonb)
returns void
language plpgsql
volatile
security definer
set search_path = ''
as $$
begin
  insert into private.run_file_erasures as e (user_id, run_id, photo_paths)
  values (p_user_id, p_run_id, array(select jsonb_array_elements_text(coalesce(p_photo_paths, '[]'::jsonb))))
  on conflict (user_id, run_id) do update
    set photo_paths = e.photo_paths || excluded.photo_paths;
  perform private.enqueue_run_file_erase();
end;
$$;

revoke execute on function private.erase_run_files(uuid, uuid, jsonb) from public, anon, authenticated, service_role;

-- What the worker erases next, through the Storage API: a storage.objects row
-- delete would leave the bytes (decisions § 1049). A run that is live again
-- under its id keeps its files. A run whose files are all gone leaves the list.
create or replace function public.run_file_erase_paths(p_limit integer default 100)
returns table (bucket text, path text)
language plpgsql
volatile
security definer
set search_path = ''
as $$
#variable_conflict use_column
begin
  delete from private.run_file_erasures e
   where exists (select 1 from public.runs r where r.id = e.run_id)
      or exists (select 1 from public.deleted_items d
                  where d.user_id = e.user_id and d.item_kind = 'run' and d.item_id = e.run_id)
      or not exists (select 1 from private.run_file_erasure_objects(e.user_id, e.run_id, e.photo_paths));
  return query
  select o.bucket_id, o.name
    from private.run_file_erasures e
    cross join lateral private.run_file_erasure_objects(e.user_id, e.run_id, e.photo_paths) o
   order by e.requested_at, o.bucket_id, o.name
   limit least(greatest(coalesce(p_limit, 100), 1), 500);
end;
$$;

revoke execute on function public.run_file_erase_paths(integer) from public, anon, authenticated;
grant execute on function public.run_file_erase_paths(integer) to service_role;

-- The thumbnail is written by a job that can finish after the photo's row has
-- gone, so it is looked for beside every original.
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
     and not exists (select 1 from public.run_photos rp where rp.storage_path = o.name or rp.thumb_512_path = o.name);
$$;

revoke execute on function private.run_file_erasure_objects(uuid, uuid, text[]) from public, anon, authenticated, service_role;

-- From 20280425100000_mcp_deletes_to_trash.sql, plus the run's files.
create or replace function public.delete_for_good(p_kind text, p_id uuid)
returns boolean
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_photos jsonb;
begin
  perform private.require_recently_deleted();
  delete from public.deleted_items d
   where d.user_id = v_uid and d.item_kind = p_kind and d.item_id = p_id
  returning d.internal -> 'photo_paths' into v_photos;
  if not found then
    return false;
  end if;
  if p_kind = 'food' then
    delete from private.mcp_food_deletions d where d.entry_id = p_id and d.user_id = v_uid;
  end if;
  if p_kind = 'run' then
    perform private.erase_run_files(v_uid, p_id, v_photos);
  end if;
  return true;
end;
$$;

-- From 20280422110000_deleted_items.sql, plus the files of a run. Also the
-- nightly retry for files a failed job left.
create or replace function private.purge_deleted_items()
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_count integer := 0;
  v_item record;
begin
  for v_item in
    delete from public.deleted_items d
     where d.deleted_at <= now() - private.deleted_item_lifetime()
    returning d.user_id, d.item_kind, d.item_id, d.internal -> 'photo_paths' as photo_paths
  loop
    v_count := v_count + 1;
    if v_item.item_kind = 'run' then
      perform private.erase_run_files(v_item.user_id, v_item.item_id, v_item.photo_paths);
    end if;
  end loop;
  perform private.enqueue_run_file_erase();
  return v_count;
end;
$$;

-- From 20280430100000_change_requests.sql, plus files still there a day after
-- they should have gone.
create or replace function private.deleted_items_overdue_summary()
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select jsonb_build_object(
    'overdue_count', count(*),
    'oldest_age_s', coalesce(extract(epoch from now() - min(k.since))::bigint, 0))
    from (select d.deleted_at as since, interval '29 days' as allowed from public.deleted_items d
          union all
          select c.created_at, interval '29 days' from public.change_requests c
          union all
          select e.requested_at, interval '1 day' from private.run_file_erasures e) k
   where k.since < now() - k.allowed;
$$;

-- ─────────────────────────── Health-data consent ───────────────────────────

-- From 20280422110000_deleted_items.sql, plus runs: the heart-rate keys, the
-- series, what was withheld before consent, and a title or note that mentions
-- heart rate. The worker takes it out of the files (health_hr_erase).
create or replace function private.erase_deleted_items_health(p_user_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_keys text[] := private.run_hr_metadata_keys() || array['session_checkin'];
begin
  delete from public.deleted_items d where d.user_id = p_user_id and d.item_kind = 'food';
  -- last_modified_at moves on as private.erase_consent_gated_values moves it
  -- for a live workout: a phone holding the score would otherwise win after a
  -- restore.
  update public.deleted_items d
     set content = jsonb_set(
           jsonb_set(d.content, '{gym_workouts,0,metadata}', (d.content #> '{gym_workouts,0,metadata}') - v_keys),
           '{gym_workouts,0,last_modified_at}',
           to_jsonb(greatest(now(),
             (d.content #>> '{gym_workouts,0,last_modified_at}')::timestamptz + interval '1 microsecond')))
   where d.user_id = p_user_id
     and d.item_kind = 'gym_workout'
     and (d.content #> '{gym_workouts,0,metadata}') ?| v_keys;

  update public.deleted_items d
     set name = case when not private.mcp_mentions_heart_rate(d.name) then d.name end,
         internal = d.internal - 'private.withheld_run_hr',
         content = jsonb_set(d.content, '{runs,0}',
           (d.content #> '{runs,0}') || jsonb_build_object(
             'hr_series_url', null,
             'metadata', case when jsonb_typeof(d.content #> '{runs,0,metadata}') = 'object' then
               (d.content #> '{runs,0,metadata}') - (private.run_hr_metadata_keys() || array(
                 select k.key from unnest(array['title', 'notes']) k(key)
                  where private.mcp_mentions_heart_rate(d.content #>> array['runs', '0', 'metadata', k.key])))
             end))
   where d.user_id = p_user_id and d.item_kind = 'run';
end;
$$;

-- The runs in the trash whose files health_hr_erase must clear, for the worker,
-- in the shape it reads runs in: a page in id order after p_after. PostgREST
-- cuts any answer at max_rows and does not say so.
create or replace function public.trashed_runs_for_health_erase(
  p_user_id uuid, p_after uuid default null, p_limit integer default 200)
returns table (id uuid, track_url text, has_hr boolean)
language sql
stable
security definer
set search_path = ''
as $$
  select d.item_id, d.content #>> '{runs,0,track_url}',
         coalesce(d.content #> '{runs,0,metadata}' ?| private.run_hr_metadata_keys(), false)
           or d.content #>> '{runs,0,hr_series_url}' is not null
    from public.deleted_items d
   where d.user_id = p_user_id and d.item_kind = 'run' and (p_after is null or d.item_id > p_after)
   order by d.item_id
   limit least(greatest(coalesce(p_limit, 200), 1), 500);
$$;

revoke execute on function public.trashed_runs_for_health_erase(uuid, uuid, integer) from public, anon, authenticated;
grant execute on function public.trashed_runs_for_health_erase(uuid, uuid, integer) to service_role;

-- ─────────────────────────── Someone else's account ───────────────────────────

-- A live kudos or comment goes with the account of whoever left it, and so must
-- one inside somebody else's trash. Replies under it go at the restore, as the
-- cascade would take them.
create or replace function private.forget_person_in_trash()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  update public.deleted_items d
     set internal = (d.internal || coalesce((
           select jsonb_object_agg(r.rel, coalesce((
                    select jsonb_agg(e.value) from jsonb_array_elements(d.internal -> r.rel) e
                     where e.value ->> r.person <> old.id::text), '[]'::jsonb))
             from private.run_references() r
            where r.treatment = 'keep' and r.person is not null and d.internal ? r.rel), '{}'::jsonb))
           || jsonb_build_object('people', (d.internal -> 'people') - old.id::text)
   where d.item_kind = 'run' and d.internal -> 'people' ? old.id::text;
  return null;
end;
$$;

revoke execute on function private.forget_person_in_trash() from public, anon, authenticated, service_role;

-- ─────────────────────────── A restored row stays as it was ───────────────────────────

-- The live definitions with one line added at the top of each. Every one judges
-- or completes a new row; a restored one has been through it already.

create or replace function private.match_runs_to_plan_workouts()
returns trigger
language plpgsql
security definer
set search_path = public, pg_catalog
as $$
declare
  v_rec record;
  v_day date;
  -- Explicit links to make: run, owner, workout.
  v_link_runs uuid[] := '{}';
  v_link_users uuid[] := '{}';
  v_link_workouts uuid[] := '{}';
  -- Days to re-match: owner, local day, phase (0 = a run's old day).
  v_users uuid[] := '{}';
  v_days date[] := '{}';
  v_phases int[] := '{}';
  i int;
begin
  if current_setting('threkir.restoring_run', true) = 'on' then
    return null;
  end if;
  -- The transition tables differ per operation, and plpgsql plans a query
  -- whole, so each operation reads only the tables it has.
  if tg_op = 'DELETE' then
    -- A deleted run reopened its workout (on delete set null); another run
    -- that day may now be the closest.
    select coalesce(array_agg(o.user_id), '{}'),
           coalesce(array_agg(private.athlete_local_date(us.prefs ->> 'time_zone', o.started_at)), '{}'),
           coalesce(array_agg(1), '{}')
      into v_users, v_days, v_phases
    from old_runs o
    left join user_settings us on us.user_id = o.user_id;
  elsif tg_op = 'INSERT' then
    select coalesce(array_agg(n.id), '{}'),
           coalesce(array_agg(n.user_id), '{}'),
           coalesce(array_agg((n.metadata ->> 'plan_workout_id')::uuid), '{}')
      into v_link_runs, v_link_users, v_link_workouts
    from new_runs n
    where n.metadata ->> 'plan_workout_id'
            ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$';

    select coalesce(array_agg(n.user_id), '{}'),
           coalesce(array_agg(private.athlete_local_date(us.prefs ->> 'time_zone', n.started_at)), '{}'),
           coalesce(array_agg(1), '{}')
      into v_users, v_days, v_phases
    from new_runs n
    left join user_settings us on us.user_id = n.user_id;
  else
    select coalesce(array_agg(n.id), '{}'),
           coalesce(array_agg(n.user_id), '{}'),
           coalesce(array_agg((n.metadata ->> 'plan_workout_id')::uuid), '{}')
      into v_link_runs, v_link_users, v_link_workouts
    from new_runs n
    join old_runs o on o.id = n.id
    where n.metadata ->> 'plan_workout_id'
            ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
      and (o.metadata -> 'plan_workout_id', o.user_id)
          is distinct from (n.metadata -> 'plan_workout_id', n.user_id);

    with changed as (
      select o.user_id as old_user, o.started_at as old_started,
             n.user_id as new_user, n.started_at as new_started
      from new_runs n
      join old_runs o on o.id = n.id
      where (o.started_at, o.distance_m, o.duration_s, o.activity_type, o.user_id,
             o.metadata -> 'plan_workout_id')
            is distinct from
            (n.started_at, n.distance_m, n.duration_s, n.activity_type, n.user_id,
             n.metadata -> 'plan_workout_id')
    ),
    days as (
      select c.old_user as user_id,
             private.athlete_local_date(us.prefs ->> 'time_zone', c.old_started) as day,
             0 as phase
      from changed c
      left join user_settings us on us.user_id = c.old_user
      union all
      select c.new_user,
             private.athlete_local_date(us.prefs ->> 'time_zone', c.new_started),
             1
      from changed c
      left join user_settings us on us.user_id = c.new_user
    )
    select coalesce(array_agg(user_id), '{}'),
           coalesce(array_agg(day), '{}'),
           coalesce(array_agg(phase), '{}')
      into v_users, v_days, v_phases
    from days;
  end if;

  -- Pass 1: explicit links, before any day is re-matched. The workout's own
  -- day joins the re-match so a run it displaced can take another workout.
  for i in 1 .. coalesce(array_length(v_link_runs, 1), 0) loop
    begin
      v_day := private.link_explicit_plan_workout(v_link_runs[i], v_link_users[i], v_link_workouts[i]);
      if v_day is not null then
        v_users := v_users || v_link_users[i];
        v_days := v_days || v_day;
        v_phases := v_phases || 1;
      end if;
    exception when others then
      raise warning 'plan workout explicit link failed (%): %', sqlstate, sqlerrm;
    end;
  end loop;

  -- Pass 2: re-match every affected (user, local day). A run's old day goes
  -- first, so a run that moved days is free to match on its new one.
  for v_rec in
    select u as user_id, d as day
    from unnest(v_users, v_days, v_phases) as x(u, d, p)
    group by u, d
    -- One user at a time, in a fixed order, so two statements touching the
    -- same users take their advisory locks in the same order. Within a user
    -- a run's old day still goes first.
    order by u, min(p), d
  loop
    begin
      perform private.rematch_plan_day(v_rec.user_id, v_rec.day);
    exception when others then
      raise warning 'plan workout re-match failed (%): %', sqlstate, sqlerrm;
    end;
  end loop;

  return null;
end;
$$;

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
  if current_setting('threkir.restoring_run', true) = 'on' then
    return new;
  end if;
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

create or replace function private.global_segment_efforts_apply_decision_tombstone()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_prev text := coalesce(current_setting('threkir.effort_state_system', true), '');
  v_tomb private.segment_effort_decision_tombstones%rowtype;
  v_run_id uuid;
  v_state text;
  v_reason text;
begin
  if current_setting('threkir.restoring_run', true) = 'on' then
    return null;
  end if;
  select t.* into v_tomb
    from private.segment_effort_decision_tombstones t
   where t.user_id = new.user_id
     and t.global_segment_id = new.global_segment_id
     and t.started_at between new.started_at - private.segment_effort_tombstone_start_tolerance()
                          and new.started_at + private.segment_effort_tombstone_start_tolerance()
     and abs(t.time_seconds - new.time_seconds) <= private.segment_effort_tombstone_time_tolerance()
   order by (t.state = 'excluded') desc,
            abs(extract(epoch from (t.started_at - new.started_at))),
            t.id
   limit 1
   for update;
  if not found then
    return null;
  end if;

  select e.run_id, e.state into v_run_id, v_state
    from public.global_segment_efforts e
   where e.id = new.id
   for update;
  if not found or v_state <> 'ok' then
    return null;
  end if;

  v_reason := format(
    'This time keeps the decision made on %s about the same time on a deleted run: %s',
    to_char(v_tomb.decided_at at time zone 'UTC', 'YYYY-MM-DD'),
    v_tomb.reason);
  if char_length(v_reason) > 500 then
    v_reason := left(v_reason, 499) || '…';
  end if;

  perform set_config('threkir.effort_state_system', 'on', true);
  if private.effort_counts_on_boards(v_run_id, v_state) then
    perform private.set_segment_effort_state(new.id, v_tomb.state, v_reason);
  else
    update public.global_segment_efforts
       set state = v_tomb.state,
           state_reason = v_reason
     where id = new.id;
  end if;
  perform set_config('threkir.effort_state_system', v_prev, true);

  delete from private.segment_effort_decision_tombstones where id = v_tomb.id;
  return null;
end;
$$;

create or replace function private.global_segment_efforts_hold_rewritten()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_prev text := coalesce(current_setting('threkir.effort_state_system', true), '');
begin
  if current_setting('threkir.restoring_run', true) = 'on' then
    return null;
  end if;
  if not exists (
    select 1 from private.run_track_scored_hash h
     where h.run_id = new.run_id
       and h.rewritten_after_scoring_at is not null
  ) then
    return null;
  end if;

  perform set_config('threkir.effort_state_system', 'on', true);
  perform private.hold_rewritten_effort(
    new.id,
    'This time is off the board while it is checked, because it comes from a track that was changed after the run was first scored.');
  perform set_config('threkir.effort_state_system', v_prev, true);
  return null;
end;
$$;

create or replace function private.global_segment_efforts_outlier_check()
returns trigger
language plpgsql
security definer
set search_path = public, private, pg_temp
as $$
begin
  if current_setting('threkir.restoring_run', true) = 'on' then
    return null;
  end if;
  -- One insert, no read of any other row and no conflict to wait on. Even
  -- its failure never fails the write.
  begin
    insert into private.segment_effort_outlier_queue (effort_id) values (new.id);
  exception when others then
    raise warning 'segment effort outlier check could not queue %: %', new.id, sqlerrm;
  end;
  return null;
end;
$$;

create or replace function private.log_segment_effort_state()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if current_setting('threkir.restoring_run', true) = 'on' then
    return null;
  end if;
  if current_setting('threkir.effort_state_probe', true) = 'on' then
    return null;
  end if;
  insert into private.segment_effort_state_log (effort_id, old_state, new_state, reason, decided_by)
  values (
    new.id,
    case when tg_op = 'UPDATE' then old.state end,
    new.state,
    new.state_reason,
    case when current_setting('threkir.effort_state_system', true) = 'on' then null
         else (select auth.uid()) end
  );
  return null;
end;
$$;

create or replace function public.enforce_fundraiser_requires_charges()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if current_setting('threkir.restoring_run', true) = 'on' then
    return new;
  end if;
  if new.owner_user_id is null or not host_can_take_payment(new.owner_user_id) then
    raise exception 'fundraiser owner has no charges-enabled payout account; cannot open a fundraiser'
      using errcode = 'check_violation';
  end if;
  return new;
end;
$$;

create or replace function public.run_photos_event_integrity()
returns trigger
language plpgsql
set search_path = public
as $$
declare
  v_privileged boolean := current_user in ('postgres', 'supabase_admin', 'service_role');
begin
  if current_setting('threkir.restoring_run', true) = 'on' then
    return new;
  end if;
  if tg_op = 'UPDATE' then
    if not v_privileged and (
         new.hidden_at is distinct from old.hidden_at
         or new.hidden_by is distinct from old.hidden_by
       ) then
      raise exception 'run_photos.hidden_at is set through set_event_photo_hidden only'
        using errcode = '42501';
    end if;
    -- An event's deletion detaches its photos (event_id set null); that and
    -- an owner untagging their own photo are the only tag changes allowed.
    if new.run_id is distinct from old.run_id
       or new.event_instance_start is distinct from old.event_instance_start
       or (new.event_id is distinct from old.event_id and new.event_id is not null) then
      if not v_privileged then
        raise exception 'a photo''s run and event occurrence are fixed at upload'
          using errcode = '42501';
      end if;
    end if;
    return new;
  end if;

  if not v_privileged and (new.hidden_at is not null or new.hidden_by is not null) then
    raise exception 'a photo cannot be uploaded hidden' using errcode = '42501';
  end if;

  if (new.event_id is null) <> (new.event_instance_start is null) then
    raise exception 'event_id and event_instance_start are set together'
      using errcode = '23514';
  end if;

  if new.event_id is null then
    if new.run_id is null then
      raise exception 'a photo needs a run or an event occurrence'
        using errcode = '23514';
    end if;
    return new;
  end if;

  if not private.is_event_occurrence(new.event_id, new.event_instance_start) then
    raise exception 'event_instance_start is not an occurrence of this event'
      using errcode = '23514';
  end if;

  if new.run_id is null then
    if not private.is_event_photo_steward(new.event_id, new.owner_id) then
      raise exception 'only the event''s organisers or host can post photos without a run'
        using errcode = '42501';
    end if;
    if now() < new.event_instance_start - private.event_photo_window_before() then
      raise exception 'this occurrence has not happened yet'
        using errcode = '23514';
    end if;
  elsif not private.run_starts_in_event_photo_window(new.run_id, new.event_instance_start) then
    raise exception 'that run did not start during this occurrence'
      using errcode = '23514';
  end if;

  return new;
end;
$$;

-- ─────────────────────────── The switch ───────────────────────────

-- Last in the file: the prod_config guard reads a mention of a gate that has a
-- function body after it as that gate's newest definition.
create or replace function private.recently_deleted_runs_enabled()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select private.feature_flag_on_for('recently_deleted_runs', auth.uid());
$$;

revoke execute on function private.recently_deleted_runs_enabled() from public, anon, authenticated, service_role;
