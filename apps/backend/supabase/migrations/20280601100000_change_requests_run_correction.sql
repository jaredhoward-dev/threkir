-- A connected app asks to correct the distance, time or start of a run the
-- runner typed in, and the runner's answer in Threkir is what changes it
-- (issue #1684 P4.2; decisions § 3270).
--
-- It is the run edit of 20280510100000 with three more fields, so one request
-- can rename a run and correct its distance, and the runner answers once.
--
--   * Only a hand-typed run: metadata.manual_entry, no track, source `app`. A
--     recorded run's figures come from its track and an imported run's from
--     where it came, and each is refused by name. Title, notes, activity type
--     and did-not-finish stay open to every run as before.
--   * The checks are mcp_log_manual_run's (20280310110000), on the run as it
--     would be: the bounds, an end in the future, the year 2000, slower than
--     1 km an hour, the fastest plausible pace for the activity the run would
--     have, and the overlap rule, which now leaves the run itself out.
--   * The overlap is checked again when the runner approves, since a run saved
--     meanwhile is not in the fingerprint; a hit makes the request stale.
--   * An overlap is answered in a `refusal` key after one of the day's edit
--     requests is spent, as mcp_log_manual_run does: a raise would roll the
--     spend back and leave probing for a hidden activity's time free.
--   * Records and plan ticks follow through the triggers every write to runs
--     fires (trigger_refresh_personal_records, match_runs_to_plan_workouts).
--     Challenges are recomputed here, as mcp_log_manual_run does it, for the
--     old start and the new one.
--   * The fingerprint gains the three fields. A run request still waiting from
--     before this migration reads as stale and changes nothing.
--
-- Replaced, each from its latest definition: private.clashing_run
-- (20280310110000, now over a four-argument form), and from 20280510100000
-- private.run_edit_fingerprint, private.apply_run_edit, private.undo_run_edit
-- and public.mcp_request_run_edit.
--
-- Lock: function DDL only.

create or replace function private.clashing_run(p_user uuid, p_start timestamptz, p_duration_s numeric, p_except uuid)
returns table (id uuid, source text)
language sql
stable
security definer
set search_path = ''
as $$
  select r.id, r.source
    from public.runs r
   cross join lateral (
     select (case when r.duration_s between 1 and 863999 then r.duration_s else 60 end)::numeric as secs
   ) d
   cross join lateral (
     select extract(epoch from
              least(r.started_at + make_interval(secs => d.secs::double precision),
                    p_start + make_interval(secs => p_duration_s::double precision))
              - greatest(r.started_at, p_start))::numeric as overlap_s,
            abs(extract(epoch from r.started_at - p_start))::numeric as start_gap_s
   ) o
   where r.user_id = p_user
     and r.id is distinct from p_except
     and r.started_at > p_start - interval '10 days'
     and r.started_at < p_start + make_interval(secs => p_duration_s::double precision) + interval '15 minutes'
     and (
       o.overlap_s * 2 >= least(d.secs, p_duration_s)
       or (o.start_gap_s <= 900 and abs(d.secs - p_duration_s) * 5 <= greatest(d.secs, p_duration_s))
     )
   order by private.mcp_source_hidden(r.source), o.start_gap_s, r.id
   limit 1;
$$;

create or replace function private.clashing_run(p_user uuid, p_start timestamptz, p_duration_s numeric)
returns table (id uuid, source text)
language sql
stable
security definer
set search_path = ''
as $$
  select c.id, c.source from private.clashing_run(p_user, p_start, p_duration_s, null) c;
$$;

revoke execute on function private.clashing_run(uuid, timestamptz, numeric, uuid) from public, anon, authenticated, service_role;
revoke execute on function private.clashing_run(uuid, timestamptz, numeric) from public, anon, authenticated;

create or replace function private.run_edit_fingerprint(p_user_id uuid, p_id uuid)
returns text
language sql
stable
security definer
set search_path = ''
as $$
  select encode(sha256(convert_to(jsonb_build_array(
           extract(epoch from r.updated_at), r.activity_type, r.is_dnf, r.metadata -> 'title', r.metadata -> 'notes',
           r.distance_m, r.duration_s, extract(epoch from r.started_at))::text, 'UTF8')), 'hex')
    from public.runs r
   where r.id = p_id and r.user_id = p_user_id;
$$;

revoke execute on function private.run_edit_fingerprint(uuid, uuid) from public, anon, authenticated, service_role;

-- mcp_log_manual_run's selection (20280310110000), for each start given.
create or replace function private.recompute_run_challenges(p_user_id uuid, p_starts timestamptz[])
returns void
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_challenge uuid;
begin
  for v_challenge in
    select c.id
      from public.challenge_participants pp
      join public.challenges c on c.id = pp.challenge_id
     where pp.user_id = p_user_id
       and now() >= c.starts_at
       and now() < c.ends_at + interval '7 days'
       and pp.completed_at is null
       and c.goal_value > 0
       and exists (select 1 from unnest(p_starts) s where s >= c.starts_at and s < c.ends_at)
  loop
    begin
      perform public.recompute_challenge_completion(v_challenge, p_user_id);
    exception when others then
      raise warning 'recompute_run_challenges: challenge recompute failed (%)', sqlstate;
    end;
  end loop;
end;
$$;

revoke execute on function private.recompute_run_challenges(uuid, timestamptz[]) from public, anon, authenticated, service_role;

create or replace function private.apply_run_edit(p_request public.change_requests)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_after constant jsonb := p_request.after;
  v_original jsonb;
  v_corrects constant boolean := v_after ?| array['distance_m', 'duration_s', 'started_at'];
begin
  select jsonb_build_object(
           'activity_type', r.activity_type, 'is_dnf', r.is_dnf, 'no_metadata', r.metadata is null,
           'distance_m', r.distance_m, 'duration_s', r.duration_s, 'started_at', r.started_at,
           'text', (select coalesce(jsonb_object_agg(k, r.metadata -> k), '{}'::jsonb)
                      from unnest(array['title', 'notes']) k where r.metadata ? k))
    into v_original
    from public.runs r where r.id = p_request.item_id and r.user_id = p_request.user_id;
  if not found then
    return null;
  end if;
  -- An activity saved since the app asked, a run the phone synced most of all,
  -- is outside the fingerprint. Stale, as private.apply_gym_workout_edit has it.
  if v_after ?| array['duration_s', 'started_at'] and exists (
       select 1 from private.clashing_run(
         p_request.user_id,
         coalesce((v_after ->> 'started_at')::timestamptz, (v_original ->> 'started_at')::timestamptz),
         coalesce((v_after ->> 'duration_s')::numeric, (v_original ->> 'duration_s')::numeric),
         p_request.item_id)) then
    return null;
  end if;
  -- A title or note of null is cleared, which in a run is the key left out.
  update public.runs r
     set metadata = (coalesce(r.metadata, '{}'::jsonb)
                      - array(select k from jsonb_object_keys(v_after) k where k in ('title', 'notes')))
                    || (select coalesce(jsonb_object_agg(e.key, e.value), '{}'::jsonb) from jsonb_each(v_after) e
                         where e.key in ('title', 'notes') and jsonb_typeof(e.value) = 'string'),
         activity_type = coalesce(v_after ->> 'activity_type', r.activity_type),
         is_dnf = coalesce((v_after ->> 'is_dnf')::boolean, r.is_dnf),
         distance_m = coalesce((v_after ->> 'distance_m')::numeric, r.distance_m),
         duration_s = coalesce((v_after ->> 'duration_s')::integer, r.duration_s),
         started_at = coalesce((v_after ->> 'started_at')::timestamptz, r.started_at)
   where r.id = p_request.item_id and r.user_id = p_request.user_id;
  if v_corrects then
    perform private.recompute_run_challenges(p_request.user_id, array[
      (v_original ->> 'started_at')::timestamptz,
      coalesce((v_after ->> 'started_at')::timestamptz, (v_original ->> 'started_at')::timestamptz)]);
  end if;
  return v_original;
end;
$$;

-- A request applied before this migration holds no figures in `original`, and
-- its run keeps the ones it has.
create or replace function private.undo_run_edit(p_request public.change_requests)
returns void
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_now timestamptz;
begin
  select r.started_at into v_now
    from public.runs r where r.id = p_request.item_id and r.user_id = p_request.user_id;
  update public.runs r
     set metadata = case when (p_request.original ->> 'no_metadata')::boolean then null
                         else (coalesce(r.metadata, '{}'::jsonb) - array['title', 'notes']) || (p_request.original -> 'text') end,
         activity_type = p_request.original ->> 'activity_type',
         is_dnf = (p_request.original ->> 'is_dnf')::boolean,
         distance_m = coalesce((p_request.original ->> 'distance_m')::numeric, r.distance_m),
         duration_s = coalesce((p_request.original ->> 'duration_s')::integer, r.duration_s),
         started_at = coalesce((p_request.original ->> 'started_at')::timestamptz, r.started_at)
   where r.id = p_request.item_id and r.user_id = p_request.user_id;
  if p_request.after ?| array['distance_m', 'duration_s', 'started_at'] then
    perform private.recompute_run_challenges(p_request.user_id, array[
      v_now, coalesce((p_request.original ->> 'started_at')::timestamptz, v_now)]);
  end if;
end;
$$;

revoke execute on function private.apply_run_edit(public.change_requests) from public, anon, authenticated, service_role;
revoke execute on function private.undo_run_edit(public.change_requests) from public, anon, authenticated, service_role;

-- payload: { request_id, run_id, title?, notes?, activity_type?, is_dnf?,
--            distance_m?, duration_s?, started_at? }
-- A field left out stays as it is. title and notes may be null, which clears
-- them. The last three only for a run the runner typed in.
create or replace function public.mcp_request_run_edit(payload jsonb)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  c_activity_types constant text[] := array['run', 'walk', 'hike', 'cycle', 'stroller'];
  c_figures constant text[] := array['distance_m', 'duration_s', 'started_at'];
  c_max_duration_s constant integer := 864000;
  c_max_distance_m constant numeric := 2000000;
  c_slowest_s_per_km constant numeric := 3600;
  c_earliest_start constant timestamptz := '2000-01-01T00:00:00Z';
  -- private.store_change_request's cap on edits, whose bucket an overlap spends.
  c_edits_a_day constant integer := 50;
  v_uid uuid := private.mcp_own_data_write_gate();
  v_request public.change_requests;
  v_run public.runs;
  v_id uuid;
  v_field text;
  v_text text;
  v_old jsonb;
  v_new jsonb := '{}'::jsonb;
  v_activity text;
  v_distance numeric;
  v_duration numeric;
  v_started timestamptz;
  v_clash record;
  v_allowed boolean;
begin
  perform private.mcp_require_level('edit');
  if payload is null or jsonb_typeof(payload) <> 'object' then
    raise exception 'change: the change must be an object' using errcode = 'MCPV1';
  end if;
  perform private.mcp_gym_known_fields(payload, 'change',
    array['request_id', 'run_id', 'title', 'notes', 'activity_type', 'is_dnf', 'distance_m', 'duration_s', 'started_at']);
  if jsonb_typeof(payload -> 'run_id') is distinct from 'string'
     or (payload ->> 'run_id') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
    raise exception 'change: run_id is not a run id' using errcode = 'MCPV1';
  end if;

  foreach v_field in array array['title', 'notes'] loop
    if payload ? v_field then
      v_text := private.mcp_plan_text(payload -> v_field, 'change', v_field, case v_field when 'title' then 120 else 2000 end);
      if private.mcp_mentions_heart_rate(v_text) then
        raise exception 'change: a connected app cannot write heart rate into the %; leave it out', v_field using errcode = 'MCPV1';
      end if;
      v_new := v_new || jsonb_build_object(v_field, v_text);
    end if;
  end loop;
  if payload ? 'activity_type' then
    if jsonb_typeof(payload -> 'activity_type') is distinct from 'string'
       or not (payload ->> 'activity_type') = any (c_activity_types) then
      raise exception 'change: activity_type must be one of %', array_to_string(c_activity_types, ', ') using errcode = 'MCPV1';
    end if;
    v_new := v_new || jsonb_build_object('activity_type', payload -> 'activity_type');
  end if;
  if payload ? 'is_dnf' then
    if jsonb_typeof(payload -> 'is_dnf') is distinct from 'boolean' then
      raise exception 'change: is_dnf must be true or false' using errcode = 'MCPV1';
    end if;
    v_new := v_new || jsonb_build_object('is_dnf', payload -> 'is_dnf');
  end if;
  if payload ? 'distance_m' then
    if jsonb_typeof(payload -> 'distance_m') is distinct from 'number' then
      raise exception 'change: distance_m must be a number of metres' using errcode = 'MCPV1';
    end if;
    v_distance := round((payload ->> 'distance_m')::numeric, 2);
    if v_distance <= 0 then
      raise exception 'change: distance_m must be more than 0' using errcode = 'MCPV1';
    end if;
    if v_distance > c_max_distance_m then
      raise exception 'change: distance_m is over % km; check it is in metres', trunc(c_max_distance_m / 1000)::bigint using errcode = 'MCPV1';
    end if;
    v_new := v_new || jsonb_build_object('distance_m', v_distance);
  end if;
  if payload ? 'duration_s' then
    if jsonb_typeof(payload -> 'duration_s') is distinct from 'number' then
      raise exception 'change: duration_s must be a number of seconds' using errcode = 'MCPV1';
    end if;
    v_duration := (payload ->> 'duration_s')::numeric;
    if v_duration <> trunc(v_duration) or v_duration <= 0 then
      raise exception 'change: duration_s must be a whole number of seconds over 0' using errcode = 'MCPV1';
    end if;
    if v_duration >= c_max_duration_s then
      raise exception 'change: duration_s must be under % hours (% s); no single activity is that long',
        c_max_duration_s / 3600, c_max_duration_s using errcode = 'MCPV1';
    end if;
    v_new := v_new || jsonb_build_object('duration_s', v_duration::integer);
  end if;
  if payload ? 'started_at' then
    if jsonb_typeof(payload -> 'started_at') is distinct from 'string'
       or (payload ->> 'started_at') !~ '^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}(:\d{2}(\.\d+)?)?(Z|[+-]\d{2}:\d{2})$' then
      raise exception 'change: started_at must be a date and time with its offset, e.g. 2026-12-18T07:30:00-05:00' using errcode = 'MCPV1';
    end if;
    begin
      v_started := (payload ->> 'started_at')::timestamptz;
    exception when data_exception then
      raise exception 'change: started_at is not a date and time' using errcode = 'MCPV1';
    end;
    v_new := v_new || jsonb_build_object('started_at', v_started);
  end if;
  if v_new = '{}'::jsonb then
    raise exception 'change: give at least one of title, notes, activity_type, is_dnf, distance_m, duration_s and started_at' using errcode = 'MCPV1';
  end if;

  v_request.request_id := payload ->> 'request_id';
  v_request.payload_hash := encode(sha256(convert_to('run' || (payload - 'request_id')::text, 'UTF8')), 'hex');
  v_id := private.find_change_request(v_uid, v_request.request_id, v_request.payload_hash);
  if v_id is not null then
    return private.change_request_reply(v_id, true);
  end if;

  perform pg_advisory_xact_lock(hashtext('achievements:' || v_uid::text));
  -- The runs the app's reads give it: not an activity from Apple Health, Health
  -- Connect, Strava or Garmin, and not one still being recorded.
  select r.* into v_run
    from public.runs r
   where r.id = (payload ->> 'run_id')::uuid and r.user_id = v_uid
     and not private.mcp_source_hidden(r.source)
     and (r.metadata -> 'in_progress') is distinct from 'true'::jsonb
     for update;
  if not found then
    raise exception 'The runner has no finished run of their own that a connected app can read with that id; a deleted run cannot be changed.' using errcode = 'MCPN1';
  end if;

  if v_new ?| c_figures then
    if v_run.source <> 'app' then
      raise exception 'change: that run was imported, so its distance, time and start come from where it was imported and cannot be corrected; its title, notes, activity type and did-not-finish can' using errcode = 'MCPV1';
    end if;
    if coalesce(v_run.metadata ->> 'manual_entry', '') <> 'true' or v_run.track_url is not null then
      raise exception 'change: that run was recorded, so its distance, time and start come from its track and cannot be corrected; its title, notes, activity type and did-not-finish can' using errcode = 'MCPV1';
    end if;
    v_activity := coalesce(v_new ->> 'activity_type', v_run.activity_type);
    v_distance := coalesce(v_distance, v_run.distance_m);
    v_duration := coalesce(v_duration, v_run.duration_s);
    v_started := coalesce(v_started, v_run.started_at);
    if v_started + make_interval(secs => v_duration::double precision) > now() then
      raise exception 'change: that run would end in the future; check started_at (when it started, not when it ended) and duration_s' using errcode = 'MCPV1';
    end if;
    if v_started < c_earliest_start then
      raise exception 'change: started_at is before the year 2000; check the year' using errcode = 'MCPV1';
    end if;
    if v_duration > v_distance / 1000 * c_slowest_s_per_km then
      raise exception 'change: that is slower than 1 km an hour; check the distance and the time. If it is right, the runner can correct it in the Threkir app' using errcode = 'MCPV1';
    end if;
    if private.run_pace_is_impossible(v_activity, v_distance, v_duration) then
      raise exception 'change: that is faster than % s a km, quicker than any world record for a % of that distance; the distance or the time is wrong, or in the wrong unit. Send distance_m in metres and duration_s in seconds',
        private.fastest_plausible_s_per_km(v_activity, v_distance), v_activity using errcode = 'MCPV1';
    end if;
  end if;

  -- A title or note the app sent stays in the request whether or not it
  -- differs: the app may not learn what the run holds from a refusal.
  v_old := jsonb_build_object(
    'title', v_run.metadata -> 'title', 'notes', v_run.metadata -> 'notes',
    'activity_type', v_run.activity_type, 'is_dnf', v_run.is_dnf,
    'distance_m', v_run.distance_m, 'duration_s', v_run.duration_s, 'started_at', v_run.started_at);
  select coalesce(jsonb_object_agg(n.key, v_old -> n.key), '{}'), coalesce(jsonb_object_agg(n.key, n.value), '{}')
    into v_request.before, v_request.after
    from jsonb_each(v_new) n
   where n.key in ('title', 'notes') or n.value is distinct from v_old -> n.key;
  if v_request.after = '{}'::jsonb then
    raise exception 'change: nothing would change; the run already has those values' using errcode = 'MCPV1';
  end if;

  -- After the spend and answered rather than raised, as mcp_log_manual_run
  -- does: a raise would roll the spend back, so an app could probe for a
  -- hidden activity's start and length without limit.
  if v_request.after ?| array['duration_s', 'started_at'] then
    select c.id, c.source into v_clash from private.clashing_run(v_uid, v_started, v_duration, v_run.id) c;
    if found then
      select c.allowed into v_allowed
        from public.check_rate_limit(v_uid, 'mcp_own_edit_request_day', c_edits_a_day, 86400) c;
      if not v_allowed then
        raise exception 'Connected apps can ask for at most % edits a day; try again later.', c_edits_a_day using errcode = 'MCPL1';
      end if;
      return jsonb_build_object('refusal', case
        when private.mcp_source_hidden(v_clash.source) then
          'Another activity is already in the history at that time, from a source a connected app cannot see (Apple Health, Health Connect, Strava or Garmin). The runner can look at it in the Threkir app, and correct this run there if the two really are separate.'
        else format('Another run is already in the history at that time (run_id %s), so the corrected run would read as the same one. If the two really are separate, the runner can correct it in the Threkir app.', v_clash.id)
      end);
    end if;
  end if;

  v_request.user_id := v_uid;
  v_request.item_kind := 'run';
  v_request.item_id := v_run.id;
  v_request.item_name := left(nullif(btrim(v_run.metadata ->> 'title'), ''), 120);
  v_request.item_date := v_run.started_at;
  v_request.action := 'edit';
  v_request.fingerprint := private.change_item_fingerprint(v_request);
  return private.store_change_request(v_request);
end;
$$;

revoke execute on function public.mcp_request_run_edit(jsonb) from public, anon, authenticated;
grant execute on function public.mcp_request_run_edit(jsonb) to mcp_connector, service_role;
