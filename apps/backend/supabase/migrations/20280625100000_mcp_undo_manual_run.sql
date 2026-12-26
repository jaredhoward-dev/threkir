-- A connected app can take back a run it logged itself, and the gym log says
-- which workouts a connected app logged (decisions § 3384).
--
--   * private.mcp_logged_runs: which app logged each run through
--     mcp_log_manual_run, and a hash of the run as it was logged. Kept while the
--     run exists, and 30 days past its removal, so a repeated undo answers what
--     the first did and a used request_id does not log the run again. A run
--     logged before this migration has no row and cannot be undone; the write
--     has never been on in production.
--   * public.mcp_undo_manual_run(id): only for the app that logged the run
--     (request_client_id), and only while it is as logged. Refused once the
--     runner changed it, or once a photo, comment, kudos, reaction, share,
--     fundraiser, race result or a planned workout linked by hand hangs off it,
--     or once the runner has restored it, whoever had deleted it
--     (private.restore_run marks the record). A link the matcher made by itself is
--     no reason to refuse. The hash holds the shoes on the run, so the default
--     pair tagged as it was saved is not a change.
--   * It goes to Recently deleted while both that switch and the runs' own are
--     on, as a delete in the app does; otherwise it is deleted.
--   * Consent page 4 is the first that says so: 'manual_run_undo' in
--     private.mcp_first_page_listing. Logging a run stays on page 2.
--   * public.mcp_gym_workouts also returns logged_by_connected_app.
--   * public.mcp_undo_gym_workout takes back only a workout the calling app
--     logged, as the consent page says. private.mcp_gym_workout_requests keeps
--     the app from now on; a workout with none on record is refused, because
--     nothing says whose it is. That write has never been on in production.
--     Refused as well once the runner has restored the workout, as for a run.
--
-- SQLSTATEs as the training writes: MCPN1 this app logged no such run, MCPP1
-- changed or built on since, MCPF1 off, revoked or not on the approved page,
-- MCPL1 the daily limit.
--
-- Lock: one new private table and functions. private.mcp_gym_workout_requests
-- gains two nullable columns, a catalogue change that rewrites nothing
-- (docs/backend/migration_locks.md).

set local lock_timeout = '5s';

-- ─────────────────────────── The consent page ───────────────────────────

-- From 20280410100000_connector_consent_page.sql.
create or replace function private.mcp_newest_consent_page()
returns integer
language sql
immutable
set search_path = ''
as $$
  select 4;
$$;

-- From 20280527100000_mcp_settings.sql, plus manual_run_undo.
create or replace function private.mcp_first_page_listing(p_capability text)
returns integer
language sql
immutable
set search_path = ''
as $$
  select case p_capability
    when 'preferences' then 1
    when 'runs' then 1
    when 'plan' then 1
    when 'records' then 1
    when 'sessions' then 1
    when 'session_plan_write' then 1
    when 'run_detail' then 2
    when 'plan_detail' then 2
    when 'goals' then 2
    when 'gym' then 2
    when 'food' then 2
    when 'training_write' then 2
    when 'goal_write' then 2
    when 'gym_write' then 2
    when 'food_write' then 2
    when 'gear' then 3
    when 'gear_write' then 3
    when 'gear_edit' then 3
    when 'gym_log_write' then 3
    when 'training_load' then 3
    when 'saved_routes' then 3
    when 'plan_upkeep' then 3
    when 'own_data_write' then 3
    when 'race_calendar' then 3
    when 'race_write' then 3
    when 'saved_meals' then 3
    when 'saved_meal_log' then 3
    when 'water_write' then 3
    when 'settings' then 3
    when 'manual_run_undo' then 4
  end;
$$;

-- ─────────────────────────── Which app logged what ───────────────────────────

create table private.mcp_logged_runs (
  run_id uuid primary key,
  user_id uuid not null references auth.users (id) on delete cascade,
  client_id text not null,
  request_id text,
  -- private.manual_run_content_hash as logged.
  content_hash text not null,
  created_at timestamptz not null default now(),
  removed_at timestamptz,
  restored_at timestamptz,
  started_at timestamptz not null,
  restorable_until timestamptz
);

create unique index mcp_logged_runs_request on private.mcp_logged_runs (user_id, request_id);

comment on table private.mcp_logged_runs is
  'Which connected app logged each run through mcp_log_manual_run, so only that app can undo it and only while it is as logged. No foreign key to runs: the row outlives the run by 30 days, for a repeated undo and a repeated request_id, then goes with the user''s next log (decisions § 3384).';

alter table private.mcp_logged_runs enable row level security;
revoke all on private.mcp_logged_runs from public, anon, authenticated, service_role;

-- The whole row but its stamps, so a column added later counts as well. UTC,
-- because the text of a timestamptz follows the session's zone.
create or replace function private.manual_run_content_hash(p_run_id uuid)
returns text
language sql
stable
security definer
set search_path = ''
set timezone = 'UTC'
as $$
  select encode(sha256(convert_to(jsonb_build_array(
           jsonb_strip_nulls(to_jsonb(r) - 'created_at' - 'updated_at'),
           (select jsonb_agg(g.gear_id order by g.gear_id) from public.run_gear g where g.run_id = r.id))::text, 'UTF8')), 'hex')
    from public.runs r
   where r.id = p_run_id;
$$;

revoke execute on function private.manual_run_content_hash(uuid) from public, anon, authenticated, service_role;

-- From 20280501100000_deleted_runs.sql, plus mcp_logged_runs, which stays: the
-- row says which app logged the run, before and after a restore.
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
    (97, 'private.run_file_erasures', 'run_id', null, 'stay', null, false),
    (98, 'private.mcp_logged_runs', 'run_id', null, 'stay', null, false);
$$;

-- From 20280501100000_deleted_runs.sql, plus the row in mcp_logged_runs and the
-- refusal of a request whose run is gone.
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
                where d.user_id = v_uid and d.item_kind = 'run' and d.links ->> 'external_id' = v_external)
       or exists (select 1 from private.mcp_logged_runs l where l.user_id = v_uid and l.request_id = v_request) then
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

  delete from private.mcp_logged_runs l
   where l.user_id = v_uid
     and coalesce(l.removed_at, l.created_at) < now() - interval '30 days'
     and not exists (select 1 from public.runs r where r.id = l.run_id)
     and not exists (select 1 from public.deleted_items d
                      where d.user_id = v_uid and d.item_kind = 'run' and d.item_id = l.run_id);
  insert into private.mcp_logged_runs (run_id, user_id, client_id, request_id, content_hash, started_at)
  values (v_id, v_uid, coalesce(private.request_client_id(), ''), v_request, private.manual_run_content_hash(v_id), v_started);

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

-- ─────────────────────────── Undo ───────────────────────────

create or replace function public.mcp_undo_manual_run(p_id uuid)
returns table (id uuid, started_at timestamptz, restorable_until timestamptz, repeated boolean)
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  c_undos_a_day constant integer := 30;
  c_ask constant text := ' You can ask the runner to approve deleting it with request_run_delete, or correcting it with request_run_edit, if those tools are offered; otherwise they can do it in Threkir.';
  v_uid uuid := private.mcp_training_write_gate();
  v_trash boolean := private.recently_deleted_enabled() and private.recently_deleted_runs_enabled();
  v_log private.mcp_logged_runs;
  v_until timestamptz;
  v_allowed boolean;
  v_retry integer;
begin
  perform private.mcp_require_page('manual_run_undo');
  -- mcp_log_manual_run's own lock, so a retry waits for the call it repeats.
  perform pg_advisory_xact_lock(hashtextextended('mcp_log_manual_run:' || v_uid, 0));
  if v_trash then
    perform 1 from public.user_profiles p where p.id = v_uid for share;
  end if;
  -- Before the row, as private.put_run_in_trash and every write to runs take it.
  perform pg_advisory_xact_lock(hashtext('achievements:' || v_uid::text));

  select l.* into v_log from private.mcp_logged_runs l
   where l.run_id = p_id and l.user_id = v_uid and l.client_id = coalesce(private.request_client_id(), '');
  if not found then
    raise exception 'This app logged no run with that id, and it can take back only a run it logged itself with log_manual_run.%', c_ask
      using errcode = 'MCPN1';
  end if;
  -- Also stops a new photo, comment or kudos until this commits.
  perform 1 from public.runs r where r.id = p_id and r.user_id = v_uid for update;
  if not found then
    if v_log.removed_at is null then
      raise exception 'That run is not in Threkir any more: it was deleted there, so there is nothing to undo.' using errcode = 'MCPN1';
    end if;
    return query select p_id, v_log.started_at, v_log.restorable_until, true;
    return;
  end if;
  if v_log.restored_at is not null then
    raise exception 'The runner restored this run from Recently deleted, so it stays.%', c_ask using errcode = 'MCPP1';
  end if;
  if v_log.content_hash is distinct from private.manual_run_content_hash(p_id) then
    raise exception 'This run was changed since this app logged it, so removing it would lose the runner''s changes.%', c_ask
      using errcode = 'MCPP1';
  end if;
  if exists (select 1 from public.run_photos x where x.run_id = p_id)
     or exists (select 1 from public.run_comments x where x.run_id = p_id)
     or exists (select 1 from public.run_kudos x where x.run_id = p_id)
     or exists (select 1 from public.run_reactions x where x.run_id = p_id)
     or exists (select 1 from public.run_shares x where x.run_id = p_id)
     or exists (select 1 from public.fundraisers x where x.run_id = p_id)
     or exists (select 1 from public.event_results x where x.run_id = p_id) then
    raise exception 'This run has photos, comments, kudos, shares, a fundraiser or a race result on it now, which removing it would take away.%', c_ask
      using errcode = 'MCPP1';
  end if;
  if exists (select 1 from public.plan_workouts w
              where w.completed_run_id = p_id
                and not exists (select 1 from private.plan_workout_auto_links a where a.workout_id = w.id)) then
    raise exception 'The runner linked this run to a planned workout themselves, so it stays.%', c_ask using errcode = 'MCPP1';
  end if;

  select c.allowed, c.retry_after_seconds into v_allowed, v_retry
    from public.check_rate_limit(v_uid, 'mcp_manual_run_undo_day', c_undos_a_day, 86400) c;
  if not v_allowed then
    v_retry := greatest(coalesce(v_retry, 0), 60);
    raise exception 'Connected apps can take back at most % runs a day; try again in %.',
      c_undos_a_day,
      case when v_retry >= 3600 then ceil(v_retry / 3600.0)::integer || ' hour(s)'
           else ceil(v_retry / 60.0)::integer || ' minute(s)' end
      using errcode = 'MCPL1';
  end if;

  if v_trash then
    v_until := private.put_in_trash(v_uid, 'run', p_id);
    if v_until is null then
      raise exception 'run % was not put in the trash', p_id;
    end if;
  else
    delete from public.runs r where r.id = p_id;
  end if;
  update private.mcp_logged_runs l set removed_at = now(), restorable_until = v_until where l.run_id = p_id;
  return query select p_id, v_log.started_at, v_until, false;
end;
$$;

revoke execute on function public.mcp_undo_manual_run(uuid) from public, anon, authenticated;
grant execute on function public.mcp_undo_manual_run(uuid) to mcp_connector, service_role;

-- From 20280501100000_deleted_runs.sql, plus the restored_at mark.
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

  -- A restore says the runner wants the run, so the app that logged it can no
  -- longer take it back.
  update private.mcp_logged_runs l
     set restored_at = now(), removed_at = null, restorable_until = null
   where l.run_id = p_item.item_id and l.user_id = p_item.user_id;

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

-- ─────────────────────────── The gym log ───────────────────────────

alter table private.mcp_gym_workout_requests
  add column client_id text,
  add column restored_at timestamptz;
-- Set apart from the column, so rows already there keep null.
alter table private.mcp_gym_workout_requests
  alter column client_id set default private.request_client_id();

comment on column private.mcp_gym_workout_requests.client_id is
  'The connected app that logged the workout, from its own token. Null for one logged before 20280625100000, which mcp_undo_gym_workout refuses (decisions § 3384).';
comment on column private.mcp_gym_workout_requests.restored_at is
  'When the runner restored the workout from Recently deleted. A restore says they want it, so mcp_undo_gym_workout refuses it from then on (decisions § 3384).';

-- From 20280501100000_deleted_runs.sql, plus the app of a workout's request row
-- (private.put_in_trash keeps the whole row in the item's links) and its
-- restored_at mark.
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
    insert into private.mcp_gym_workout_requests as q (user_id, request_id, payload_hash, workout_id, content_hash, created_at, client_id, restored_at)
    select v_uid, a.request_id, a.payload_hash, p_id, a.content_hash, a.created_at, a.client_id, now()
      from jsonb_to_recordset(v_item.links -> 'app_requests')
        as a(request_id text, payload_hash text, content_hash text, created_at timestamptz, client_id text)
    on conflict (user_id, request_id) do update
      set workout_id = excluded.workout_id, restored_at = excluded.restored_at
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

-- From 20280425100000_mcp_deletes_to_trash.sql, plus the app and restore checks.
create or replace function public.mcp_undo_gym_workout(p_id uuid)
returns table (id uuid, started_at timestamptz, restorable_until timestamptz)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.mcp_gym_log_write_gate();
  v_trash boolean := private.recently_deleted_enabled();
  v_until timestamptz;
  v_started timestamptz;
  v_public boolean;
  v_logged_hash text;
  v_restored timestamptz;
begin
  if v_trash then
    perform 1 from public.user_profiles p where p.id = v_uid for share;
  end if;
  select g.started_at, g.is_public, q.content_hash, q.restored_at
    into v_started, v_public, v_logged_hash, v_restored
    from public.gym_workouts g
    join private.mcp_gym_workout_requests q on q.workout_id = g.id and q.user_id = v_uid
      and q.client_id = private.request_client_id()
   where g.id = p_id and g.user_id = v_uid
     for update of g;
  if not found then
    raise exception 'This app logged no gym workout with that id, or it is removed already. A connected app can remove only a workout it logged itself; the runner deletes others in Threkir.'
      using errcode = 'MCPN1';
  end if;
  if v_restored is not null then
    raise exception 'The runner restored this workout from Recently deleted, so it stays. You can ask the runner to approve deleting it with request_gym_workout_delete, or request_session_delete for a follow-along session, if those tools are offered; otherwise they can do it in Threkir.'
      using errcode = 'MCPP1';
  end if;
  if v_public then
    raise exception 'The runner has shared this workout, so a connected app cannot remove it; the runner can delete it in Threkir.'
      using errcode = 'MCPP1';
  end if;
  if v_logged_hash is distinct from private.gym_workout_content_hash(p_id) then
    raise exception 'This workout was edited since this app logged it, so removing it would lose the runner''s changes; the runner can delete it in Threkir.'
      using errcode = 'MCPP1';
  end if;

  if v_trash then
    v_until := private.put_in_trash(v_uid, 'gym_workout', p_id);
    if v_until is null then
      raise exception 'gym_workout % was not put in the trash', p_id;
    end if;
  else
    delete from public.gym_workouts g where g.id = p_id;
  end if;

  return query select p_id, v_started, v_until;
end;
$$;

-- Dropped first: a new return column cannot be added in place.
drop function public.mcp_gym_workouts(timestamptz, timestamptz, integer);

-- From 20280410100000_connector_consent_page.sql, plus logged_by_connected_app.
create or replace function public.mcp_gym_workouts(
  p_from timestamptz,
  p_to timestamptz,
  p_limit integer default 20
)
returns table (
  id uuid,
  started_at timestamptz,
  title text,
  title_withheld boolean,
  notes text,
  notes_withheld boolean,
  duration_s integer,
  set_count integer,
  volume_kg double precision,
  from_routine_id uuid,
  logged_by_connected_app boolean,
  sets jsonb
)
language sql
stable
security definer
set search_path = ''
as $$
  select g.id, g.started_at,
         case when not private.mcp_mentions_heart_rate(g.title) then nullif(btrim(g.title), '') end,
         private.mcp_mentions_heart_rate(g.title),
         case when not private.mcp_mentions_heart_rate(g.notes) then nullif(btrim(g.notes), '') end,
         private.mcp_mentions_heart_rate(g.notes),
         g.duration_s::integer, g.set_count::integer, g.volume_kg::double precision,
         case when g.metadata ->> 'routine_id' ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
              then (g.metadata ->> 'routine_id')::uuid end,
         exists (select 1 from private.mcp_gym_workout_requests q
                  where q.user_id = g.user_id and q.workout_id = g.id),
         coalesce((
           select jsonb_agg(jsonb_build_object(
                    'exercise', s.exercise_name,
                    'set_type', s.set_type,
                    'reps', s.reps,
                    'weight_kg', s.weight_kg,
                    'rpe', s.rpe,
                    'duration_s', s.duration_s) order by s.set_index, s.id)
             from public.gym_sets s
            where s.workout_id = g.id
         ), '[]'::jsonb)
    from public.gym_workouts g
   where g.user_id = auth.uid()
     and private.mcp_session_live()
     and private.mcp_page_lists('gym')
     and g.started_at >= p_from
     and g.started_at < p_to
     and not (g.metadata ? 'session_plan_id')
     and not (g.metadata ? 'gym_session_draft')
   order by g.started_at desc, g.id
   limit least(greatest(coalesce(p_limit, 20), 1), 50) + 1;
$$;

revoke execute on function public.mcp_gym_workouts(timestamptz, timestamptz, integer) from public, anon, authenticated;
grant execute on function public.mcp_gym_workouts(timestamptz, timestamptz, integer) to mcp_connector, service_role;
