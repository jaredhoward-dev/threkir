-- A connected app searches the public race calendar, and drafts a race or a
-- new goal time in the runner's plan (issue #1684 P5.3, decisions § 3229).
--
-- Behind the `mcp_race_write` switch and page 3's `race_calendar` and
-- `race_write`, all from 20280429090000. A race change is a draft like any
-- other (20280309100000): mcp_draft_race_change stores it, and
-- mcp_save_plan_change and mcp_undo_plan_change, behind `mcp_training_write`,
-- save it and take it back, so both switches have to be on.
--
--   * mcp_search_races: what anyone sees at /races without an account. It reads
--     no table of the runner's and answers every runner alike.
--   * add_race, change_race: the race columns WorkoutEditor writes.
--   * set_goal_time: what PlanMetaEditor writes, that is the goal time, the
--     VDOT and goalTimeRepacePatches (plan_repace.ts). The arithmetic is here
--     as well because a connected app can call this directly and must not send
--     its own paces; fixtures/plan_goal_repace_cases.json holds both sides to
--     the same answers.
--
-- The race a plan is built for (planRaces, plan_races.ts) keeps its day and
-- distance: another one needs the plan built again, which is refused in words.
--
-- plan_changes and plan_change_drafts gain a nullable `goal`, the goal time and
-- VDOT before and after, because neither is on a workout and undo has to put
-- both back.
--
-- Redefined from their latest definitions: plan_change_view,
-- evaluate_plan_change, mcp_save_plan_change, undo_plan_change
-- (20280309100000) and mcp_draft_plan_change (20280327100000).
--
-- Lock: two nullable columns without a default (a catalogue change only) and
-- functions.

alter table public.plan_change_drafts add column goal jsonb;
alter table public.plan_changes add column goal jsonb;

comment on column public.plan_change_drafts.goal is
  'Set when the change moves the plan''s goal time: {distance_m, recent_5k, before, after}, the last two {goal_time_seconds, vdot}.';
comment on column public.plan_changes.goal is
  'As plan_change_drafts.goal; undo puts `before` back.';

create or replace function private.mcp_race_write_gate()
returns uuid
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.mcp_training_write_gate();
begin
  if not private.mcp_race_write_enabled() then
    raise exception 'Changing races and goal times from a connected app is not switched on.' using errcode = 'MCPF1';
  end if;
  perform private.mcp_require_page('race_write');
  return v_uid;
end;
$$;

revoke execute on function private.mcp_race_write_gate() from public, anon, authenticated;

-- ─────────────────────────── The race calendar ───────────────────────────

create or replace function public.mcp_search_races(
  p_name text default null,
  p_place text default null,
  p_distance text default null,
  p_from date default null,
  p_to date default null,
  p_limit integer default 10
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  c_most constant integer := 20;
  v_limit integer := least(greatest(coalesce(p_limit, 10), 1), c_most);
  v_name text := nullif(btrim(p_name), '');
  v_place text := nullif(btrim(p_place), '');
  v_from date := greatest(coalesce(p_from, current_date), current_date);
  v_rows jsonb;
begin
  if auth.uid() is null or not private.mcp_session_live() then
    raise exception 'Access to Threkir was revoked or has expired; reconnect the connector.' using errcode = 'MCPF1';
  end if;
  if not private.mcp_race_write_enabled() then
    raise exception 'Searching the race calendar from a connected app is not switched on.' using errcode = 'MCPF1';
  end if;
  perform private.mcp_require_page('race_calendar');
  if char_length(v_name) > 80 or char_length(v_place) > 80 then
    raise exception 'A race name or place to search for can be at most 80 characters.' using errcode = 'MCPV1';
  end if;
  if p_distance not in ('5k', '10k', 'half', 'marathon', 'ultra') then
    raise exception 'distance must be 5k, 10k, half, marathon or ultra.' using errcode = 'MCPV1';
  end if;
  if p_to < v_from then
    raise exception 'The dates hold no day from today on; the calendar search covers upcoming races.' using errcode = 'MCPV1';
  end if;

  -- public_race_listings is what anyone may read: it has no submitter. The
  -- bands are search_race_listings'. Names and places are written by
  -- organisers and strangers, so they are cleaned and cut to 60 characters.
  select coalesce(jsonb_agg(jsonb_build_object(
           'name', private.clean_client_name(r.name), 'date', r.race_date, 'distance_m', r.distance_m,
           'place', private.clean_client_name(r.location_label), 'verified', r.is_verified)
         order by r.race_date, r.name, r.id), '[]'::jsonb)
    into v_rows
    from (
      select l.id, l.name, l.race_date, l.distance_m, l.location_label, coalesce(l.is_verified, false) as is_verified
        from public.public_race_listings l
       where l.race_date >= v_from
         and (p_to is null or l.race_date <= p_to)
         and (v_name is null or l.name ilike '%' || private.like_escape(v_name) || '%')
         and (v_place is null or l.location_label ilike '%' || private.like_escape(v_place) || '%')
         and (p_distance is null
              or (p_distance = '5k' and l.distance_m between 4500 and 5500)
              or (p_distance = '10k' and l.distance_m between 9000 and 11000)
              or (p_distance = 'half' and l.distance_m between 20000 and 22000)
              or (p_distance = 'marathon' and l.distance_m between 41000 and 43000)
              or (p_distance = 'ultra' and l.distance_m > 43000))
       order by l.race_date, l.name, l.id
       limit v_limit + 1
    ) r;
  return jsonb_build_object(
    'races', case when jsonb_array_length(v_rows) > v_limit then v_rows - v_limit else v_rows end,
    'more_exist', jsonb_array_length(v_rows) > v_limit);
end;
$$;

revoke execute on function public.mcp_search_races(text, text, text, date, date, integer) from public, anon, authenticated;
grant execute on function public.mcp_search_races(text, text, text, date, date, integer) to mcp_connector, service_role;

-- ─────────────────────────── The goal ───────────────────────────

create or replace function private.plan_goal_image(p public.training_plans)
returns jsonb
language sql
immutable
set search_path = ''
as $$
  select jsonb_build_object('goal_time_seconds', p.goal_time_seconds, 'vdot', p.vdot);
$$;

revoke execute on function private.plan_goal_image(public.training_plans) from public, anon, authenticated;

create or replace function private.put_plan_goal(p_plan_id uuid, p_goal jsonb)
returns void
language sql
volatile
security definer
set search_path = ''
as $$
  update public.training_plans p
     set goal_time_seconds = (p_goal ->> 'goal_time_seconds')::integer,
         vdot = (p_goal ->> 'vdot')::numeric,
         updated_at = now()
   where p.id = p_plan_id and jsonb_typeof(p_goal) = 'object';
$$;

revoke execute on function private.put_plan_goal(uuid, jsonb) from public, anon, authenticated;

-- The goal as a reply shows it. VDOT is a fitness score the consent page does
-- not name, so it stays in the stored change.
create or replace function private.plan_goal_view(p_goal jsonb)
returns jsonb
language sql
immutable
set search_path = ''
as $$
  select case when jsonb_typeof(p_goal) = 'object' then jsonb_build_object(
    'distance_m', p_goal -> 'distance_m',
    'before_s', p_goal #> '{before,goal_time_seconds}',
    'after_s', p_goal #> '{after,goal_time_seconds}',
    'paces_from_recent_5k', p_goal -> 'recent_5k') end;
$$;

revoke execute on function private.plan_goal_view(jsonb) from public, anon, authenticated;

-- vdotFromRace (training.ts), rounded as PlanMetaEditor rounds it.
create or replace function private.vdot_from_race(p_distance_m double precision, p_time_s double precision)
returns numeric
language sql
immutable
set search_path = ''
as $$
  select (floor((-4.6 + 0.182258 * k.v + 0.000104 * k.v * k.v)
                / (0.8 + 0.1894393 * exp(-0.012778 * k.minutes) + 0.2989558 * exp(-0.1932605 * k.minutes))
                * 100 + 0.5) / 100)::numeric(5, 2)
    from (select p_time_s / 60 as minutes, p_distance_m / (p_time_s / 60) as v) k;
$$;

revoke execute on function private.vdot_from_race(double precision, double precision) from public, anon, authenticated;

-- scaleStructurePaces (plan_repace.ts): every pace_sec_per_km, at any depth.
create or replace function private.scale_structure_paces(p_structure jsonb, p_ratio double precision)
returns jsonb
language plpgsql
immutable
set search_path = ''
as $$
begin
  return case jsonb_typeof(p_structure)
    when 'array' then (
      select coalesce(jsonb_agg(private.scale_structure_paces(e, p_ratio) order by o), '[]'::jsonb)
        from jsonb_array_elements(p_structure) with ordinality x(e, o))
    when 'object' then (
      select coalesce(jsonb_object_agg(k, case
               when k = 'pace_sec_per_km' and jsonb_typeof(v) = 'number'
                 then to_jsonb(floor((v #>> '{}')::double precision * p_ratio + 0.5)::integer)
               else private.scale_structure_paces(v, p_ratio) end), '{}'::jsonb)
        from jsonb_each(p_structure) x(k, v))
    else p_structure
  end;
end;
$$;

revoke execute on function private.scale_structure_paces(jsonb, double precision) from public, anon, authenticated;

-- goalTimeRepacePatches (plan_repace.ts) for one workout image: the image with
-- its new paces, or itself. Null p_recent_5k means the plan was built from its
-- goal time; a plan built from a recent 5K keeps its paces.
create or replace function private.repace_plan_workout(
  p_image jsonb, p_distance_m double precision, p_old integer, p_new integer, p_recent_5k integer, p_today date)
returns jsonb
language plpgsql
immutable
set search_path = ''
as $$
declare
  -- FALLBACK_GOAL_PACE_SEC_PER_KM (training.ts).
  c_fallback constant double precision := 600;
  v_ratio double precision := 1;
  v jsonb := p_image;
begin
  if (p_image ->> 'scheduled_date')::date < p_today or p_image -> 'done' = 'true'::jsonb
     or p_image ->> 'skipped_at' is not null then
    return p_image;
  end if;
  if p_recent_5k is null and p_distance_m > 0 then
    v_ratio := coalesce(p_new / (p_distance_m / 1000), c_fallback) / coalesce(p_old / (p_distance_m / 1000), c_fallback);
  end if;
  if v_ratio <> 1 then
    if p_image ->> 'target_pace_sec_per_km' is not null then
      v := v || jsonb_build_object('target_pace_sec_per_km',
        floor((p_image ->> 'target_pace_sec_per_km')::double precision * v_ratio + 0.5)::integer);
    end if;
    v := v || jsonb_build_object('structure', private.scale_structure_paces(p_image -> 'structure', v_ratio));
  end if;
  if p_new is not null and p_image ->> 'kind' = 'race'
     and (p_image ->> 'target_duration_seconds')::integer = p_old then
    v := v || jsonb_build_object('target_duration_seconds', p_new);
  end if;
  return v;
end;
$$;

revoke execute on function private.repace_plan_workout(jsonb, double precision, integer, integer, integer, date) from public, anon, authenticated;

-- ─────────────────────────── Working a race change out ───────────────────────────

create or replace function private.is_race_change(p_operations jsonb)
returns boolean
language sql
immutable
set search_path = ''
as $$
  select coalesce(p_operations -> 0 ->> 'op' in ('add_race', 'change_race', 'set_goal_time'), false);
$$;

revoke execute on function private.is_race_change(jsonb) from public, anon, authenticated;

-- The id of the race the plan is built for, as planRaces picks it: the one on
-- the end date, else the latest in the last seven days with no priority or A.
create or replace function private.plan_goal_race(p_end date, p_trimmed boolean, p_workouts jsonb)
returns text
language sql
immutable
set search_path = ''
as $$
  select w ->> 'id'
    from jsonb_array_elements(p_workouts) w
   where w ->> 'kind' = 'race'
     and ((w ->> 'scheduled_date')::date = p_end
          or (not p_trimmed and (w ->> 'scheduled_date')::date between p_end - 6 and p_end
              and coalesce(w ->> 'race_priority', 'A') = 'A'))
   order by (w ->> 'scheduled_date')::date desc, w ->> 'id' collate "C" desc
   limit 1;
$$;

revoke execute on function private.plan_goal_race(date, boolean, jsonb) from public, anon, authenticated;

create or replace function private.check_race_change(p_change jsonb)
returns void
language plpgsql
immutable
set search_path = ''
as $$
declare
  c_uuid constant text := '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$';
  c_fields constant text[] := array['name', 'distance_m', 'goal_time_s', 'priority'];
  v_op text;
  v_allowed text[];
  v_unknown text;
begin
  if p_change is null or jsonb_typeof(p_change) <> 'object' then
    raise exception 'The change must be an object.' using errcode = 'MCPV1';
  end if;
  v_op := p_change ->> 'op';
  v_allowed := case v_op
    when 'add_race' then array['op', 'date'] || c_fields
    when 'change_race' then array['op', 'workout_id'] || c_fields
    when 'set_goal_time' then array['op', 'goal_time_s']
  end;
  if v_allowed is null then
    raise exception 'op must be add_race, change_race or set_goal_time.' using errcode = 'MCPV1';
  end if;
  if v_op = 'set_goal_time' and p_change ?| array['date', 'distance_m'] then
    raise exception 'Only the goal time can change here. Another race day or distance needs the plan built again, which the runner decides in Threkir.'
      using errcode = 'MCPV1';
  end if;
  select k into v_unknown from jsonb_object_keys(p_change) k where k <> all (v_allowed) order by k limit 1;
  if v_unknown is not null then
    raise exception 'The operation "%" has no field "%".', v_op, v_unknown using errcode = 'MCPV1';
  end if;
  if v_op = 'change_race' and coalesce(p_change ->> 'workout_id', '') !~ c_uuid then
    raise exception 'change_race needs a workout_id from get_training_plan.' using errcode = 'MCPV1';
  end if;
  if v_op = 'change_race' and not p_change ?| c_fields then
    raise exception 'change_race needs at least one of name, distance_m, goal_time_s or priority.' using errcode = 'MCPV1';
  end if;
  if v_op = 'set_goal_time' and not p_change ? 'goal_time_s' then
    raise exception 'set_goal_time needs goal_time_s, in seconds, or null for no goal time.' using errcode = 'MCPV1';
  end if;
  if v_op = 'add_race' then
    if coalesce(p_change ->> 'date', '') !~ '^\d{4}-\d{2}-\d{2}$' then
      raise exception 'add_race needs a date, YYYY-MM-DD.' using errcode = 'MCPV1';
    end if;
    begin
      perform (p_change ->> 'date')::date;
    exception when datetime_field_overflow or invalid_datetime_format then
      raise exception '% is not a date.', p_change ->> 'date' using errcode = 'MCPV1';
    end;
  end if;
  if private.mcp_mentions_heart_rate(private.mcp_plan_text(p_change -> 'name', 'race', 'name', 120)) then
    raise exception 'A connected app cannot give a race a name that mentions heart rate; choose a name without it.' using errcode = 'MCPV1';
  end if;
  if v_op = 'add_race' and private.mcp_plan_text(p_change -> 'name', 'race', 'name', 120) is null then
    raise exception 'A new race needs a name.' using errcode = 'MCPV1';
  end if;
  if jsonb_typeof(p_change -> 'priority') <> 'null' and p_change ->> 'priority' not in ('A', 'B', 'C') then
    raise exception 'priority must be A, B or C, or null.' using errcode = 'MCPV1';
  end if;
  if jsonb_typeof(p_change -> 'distance_m') not in ('number', 'null') then
    raise exception 'distance_m must be a number of metres, or null.' using errcode = 'MCPV1';
  end if;
  if jsonb_typeof(p_change -> 'goal_time_s') not in ('number', 'null')
     or (p_change ->> 'goal_time_s')::numeric <> trunc((p_change ->> 'goal_time_s')::numeric)
     or (p_change ->> 'goal_time_s')::numeric not between 1 and 172800 then
    raise exception 'goal_time_s must be whole seconds, at most 48 hours, or null for no goal time.' using errcode = 'MCPV1';
  end if;
end;
$$;

revoke execute on function private.check_race_change(jsonb) from public, anon, authenticated;

-- build_plan_change's answer for one race operation, plus `goal` when the
-- plan's own goal time moves.
create or replace function private.build_race_change(p_plan_id uuid, p_change jsonb, p_today date)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_snapshot jsonb := private.plan_change_snapshot(p_plan_id);
  v_plan public.training_plans%rowtype;
  v_op text := p_change ->> 'op';
  v_was jsonb;
  v_now jsonb;
  v_after jsonb;
  v_w jsonb;
  v_week jsonb;
  v_date date;
  v_new integer := (p_change ->> 'goal_time_s')::integer;
  v_goal jsonb;
  v_goal_was text;
  v_goal_is text;
  v_changes jsonb;
begin
  select * into v_plan from public.training_plans p where p.id = p_plan_id;
  select coalesce(jsonb_object_agg(wo ->> 'id', wo), '{}'::jsonb) into v_was
    from jsonb_array_elements(v_snapshot -> 'workouts') wo;
  v_now := v_was;

  if v_op = 'set_goal_time' then
    if v_new is not distinct from v_plan.goal_time_seconds then
      raise exception 'That changes nothing: the plan already has that goal time.' using errcode = 'MCPV1';
    end if;
    if v_plan.goal_distance_m > 0 and v_new * 1000 / v_plan.goal_distance_m not between 120 and 3600 then
      raise exception 'That goal time does not fit the plan''s % km race; check that it is in seconds.',
        round(v_plan.goal_distance_m / 1000, 1) using errcode = 'MCPV1';
    end if;
    select jsonb_object_agg(e.key, private.repace_plan_workout(
             e.value, v_plan.goal_distance_m, v_plan.goal_time_seconds, v_new, v_plan.current_5k_seconds, p_today))
      into v_now from jsonb_each(v_was) e;
    v_now := coalesce(v_now, '{}'::jsonb);
    v_goal := jsonb_build_object(
      'distance_m', v_plan.goal_distance_m, 'recent_5k', v_plan.current_5k_seconds is not null,
      'before', private.plan_goal_image(v_plan),
      'after', jsonb_build_object('goal_time_seconds', v_new, 'vdot',
        case when v_new is not null and v_plan.current_5k_seconds is null and v_plan.goal_distance_m > 0
             then private.vdot_from_race(v_plan.goal_distance_m, v_new) else v_plan.vdot end));
    if (v_goal #>> '{after,vdot}')::numeric not between 0 and 100 then
      raise exception 'That goal time does not fit the plan''s % km race; check that it is in seconds.',
        round(v_plan.goal_distance_m / 1000, 1) using errcode = 'MCPV1';
    end if;
  else
    if v_op = 'change_race' then
      v_w := v_was -> lower(p_change ->> 'workout_id');
      if v_w is null then
        raise exception 'No planned workout of yours in this plan has the id %.', p_change ->> 'workout_id' using errcode = 'MCPN1';
      end if;
      if v_w ->> 'kind' <> 'race' then
        raise exception 'The workout on % is not a race; add_race on that day makes it one.', v_w ->> 'scheduled_date'
          using errcode = 'MCPV1';
      end if;
      if v_w -> 'done' = 'true'::jsonb then
        raise exception 'The race on % is done, so it stays as it is.', v_w ->> 'scheduled_date' using errcode = 'MCPV1';
      end if;
      if (v_w ->> 'scheduled_date')::date < p_today then
        raise exception 'The race on % is already past.', v_w ->> 'scheduled_date' using errcode = 'MCPV1';
      end if;
      if v_w ->> 'skipped_at' is not null then
        raise exception 'The race on % is skipped; unskip it first.', v_w ->> 'scheduled_date' using errcode = 'MCPV1';
      end if;
      v_after := v_w;
    else
      v_date := (p_change ->> 'date')::date;
      if v_date < p_today then
        raise exception '% is already past; a race can be added only on today or later.', v_date using errcode = 'MCPV1';
      end if;
      if v_date not between v_plan.start_date and v_plan.end_date then
        raise exception '% is outside the plan, which runs % to %. A race after it needs the plan built again, or a new plan, which the runner decides in Threkir.',
          v_date, v_plan.start_date, v_plan.end_date using errcode = 'MCPV1';
      end if;
      select w into v_week from jsonb_array_elements(v_snapshot -> 'weeks') w
       where (w ->> 'week_index')::integer = (v_date - v_plan.start_date) / 7;
      if v_week is null then
        raise exception 'The plan has no week holding %.', v_date using errcode = 'MCPV1';
      end if;
      select value into v_w from jsonb_each(v_was) where value ->> 'scheduled_date' = v_date::text;
      if v_w -> 'done' = 'true'::jsonb then
        raise exception 'The workout on % is done, so it stays as it is.', v_date using errcode = 'MCPV1';
      end if;
      if v_w ->> 'kind' = 'race' then
        raise exception 'The plan already has a race on %; change that one with change_race.', v_date using errcode = 'MCPV1';
      end if;
      v_after := jsonb_build_object(
        'id', coalesce(v_w ->> 'id', 'new:1'), 'week_id', coalesce(v_w ->> 'week_id', v_week ->> 'id'),
        'scheduled_date', v_date, 'kind', 'race',
        'target_distance_m', null, 'target_duration_seconds', null, 'target_pace_sec_per_km', null,
        'target_pace_end_sec_per_km', null, 'target_pace_tolerance_sec', null, 'pace_zone', null,
        'target_rpe_min', null, 'target_rpe_max', null, 'structure', null, 'notes', null,
        'race_name', null, 'race_priority', null, 'race_taper_applied_at', null,
        'skipped_at', null, 'missed_ack_at', null, 'done', false);
    end if;

    if p_change ? 'name' then
      v_after := v_after || jsonb_build_object('race_name', private.mcp_plan_text(p_change -> 'name', 'race', 'name', 120));
    end if;
    if p_change ? 'priority' then
      v_after := v_after || jsonb_build_object('race_priority', p_change ->> 'priority');
    end if;
    if p_change ? 'distance_m' then
      v_after := v_after || jsonb_build_object('target_distance_m', round((p_change ->> 'distance_m')::numeric, 2));
    end if;
    if p_change ? 'goal_time_s' then
      v_after := v_after || jsonb_build_object('target_duration_seconds', v_new);
    end if;
    v_now := v_now || jsonb_build_object(v_after ->> 'id', v_after);

    v_goal_was := private.plan_goal_race(v_plan.end_date, v_plan.trimmed_at is not null, v_snapshot -> 'workouts');
    v_goal_is := private.plan_goal_race(v_plan.end_date, v_plan.trimmed_at is not null,
      (select jsonb_agg(value) from jsonb_each(v_now)));
    if v_goal_is is distinct from v_goal_was and (v_goal_was is not null or v_goal_is is distinct from v_after ->> 'id') then
      raise exception 'That would change which race the plan is built for, and the plan would have to be built again. The runner decides that in Threkir; a race beside it can have priority B or C.'
        using errcode = 'MCPV1';
    end if;
    if v_goal_is = v_after ->> 'id' then
      if (v_after ->> 'target_distance_m')::numeric <> v_plan.goal_distance_m
         and (v_op = 'add_race' or v_after -> 'target_distance_m' is distinct from v_w -> 'target_distance_m') then
        raise exception 'This is the race the plan is built for, at % km. Another distance needs the plan built again, which the runner decides in Threkir.',
          round(v_plan.goal_distance_m / 1000, 1) using errcode = 'MCPV1';
      end if;
      if p_change ? 'goal_time_s' and v_new is distinct from v_plan.goal_time_seconds then
        raise exception 'This is the race the plan is built for, so its goal time sets the paces of the whole plan: use set_goal_time.'
          using errcode = 'MCPV1';
      end if;
    end if;
    -- The steps and the pace were for the old distance and goal.
    if v_op = 'change_race'
       and (v_after -> 'target_distance_m' is distinct from v_w -> 'target_distance_m'
            or v_after -> 'target_duration_seconds' is distinct from v_w -> 'target_duration_seconds') then
      if jsonb_typeof(v_w -> 'structure') <> 'null' then
        raise exception 'The race on % has steps written for its distance and goal; the runner can change it in Threkir.',
          v_w ->> 'scheduled_date' using errcode = 'MCPV1';
      end if;
      v_now := v_now || jsonb_build_object(v_after ->> 'id', v_after || '{"target_pace_sec_per_km": null,
        "target_pace_end_sec_per_km": null, "target_pace_tolerance_sec": null, "pace_zone": null}'::jsonb);
    end if;
  end if;

  select coalesce(jsonb_agg(jsonb_build_object('id', n.key, 'before', v_was -> n.key, 'after', n.value,
           'edited_by_coach', coalesce(o.updated_by <> v_plan.user_id, false))
           order by n.value ->> 'scheduled_date', n.key), '[]'::jsonb)
    into v_changes
    from jsonb_each(v_now) n
    left join public.plan_workouts o on o.id = (case when n.key !~ '^new:' then n.key end)::uuid
   where v_was -> n.key is null or n.value is distinct from v_was -> n.key;
  if v_goal is null and jsonb_array_length(v_changes) = 0 then
    raise exception 'That changes nothing: the plan already reads like that.' using errcode = 'MCPV1';
  end if;
  if exists (
    select 1 from jsonb_array_elements(v_changes) c
      join public.plan_workouts o on o.id = (case when c ->> 'id' !~ '^new:' then c ->> 'id' end)::uuid
     where o.target_hr_min_bpm is not null or o.target_hr_max_bpm is not null
  ) then
    raise exception 'One of the workouts this touches has targets that can only be changed in the Threkir app, so the runner makes this change there.'
      using errcode = 'MCPV1';
  end if;

  return jsonb_build_object(
    'before', v_snapshot,
    'after', v_snapshot || jsonb_build_object('workouts', (
      select coalesce(jsonb_agg(n.value || '{"eased": false}'::jsonb), '[]'::jsonb) from jsonb_each(v_now) n)),
    'changes', v_changes,
    'goal', v_goal,
    'fingerprint', md5((v_snapshot -> 'plan')::text || v_changes::text || coalesce(v_goal::text, '')
      || v_plan.goal_distance_m::text || coalesce(v_plan.goal_time_seconds::text, '')));
end;
$$;

revoke execute on function private.build_race_change(uuid, jsonb, date) from public, anon, authenticated;

-- A race's distance is the race, not training (grade_whole_plan leaves a race
-- week out of the load check), and the app adds one without asking. Here the
-- week it makes heavy is named, and the runner has to agree.
create or replace function private.race_week_reasons(p_grade jsonb, p_changes jsonb)
returns jsonb
language sql
immutable
set search_path = ''
as $$
  with r as (
    select o, case when e ->> 'code' in ('week_load_high', 'week_load_elevated') and exists (
               select 1 from jsonb_array_elements(p_changes) c
                where c #>> '{after,kind}' = 'race'
                  and (c #>> '{after,scheduled_date}')::date - (e ->> 'week_start')::date between 0 and 6)
             then e || '{"code": "race_week_load", "level": "confirm"}'::jsonb else e end as e
      from jsonb_array_elements(p_grade -> 'reasons') with ordinality x(e, o)
  )
  select jsonb_build_object(
    'verdict', case when bool_or(e ->> 'level' = 'refused') then 'refused'
                    when bool_or(e ->> 'level' = 'confirm') then 'confirm'
                    when bool_or(e ->> 'level' = 'unknown') then 'unknown'
                    else 'ok' end,
    'reasons', coalesce(jsonb_agg(e order by o), '[]'::jsonb))
    from r;
$$;

revoke execute on function private.race_week_reasons(jsonb, jsonb) from public, anon, authenticated;

-- ─────────────────────────── The path every plan change takes ───────────────────────────

-- From 20280309100000, plus a race's priority.
create or replace function private.plan_change_view(p_image jsonb)
returns jsonb
language sql
immutable
set search_path = ''
as $$
  select case when p_image is not null and jsonb_typeof(p_image) = 'object' then jsonb_build_object(
    'date', p_image -> 'scheduled_date',
    'kind', p_image -> 'kind',
    'distance_m', p_image -> 'target_distance_m',
    'duration_s', p_image -> 'target_duration_seconds',
    'pace_sec_per_km', p_image -> 'target_pace_sec_per_km',
    'pace_end_sec_per_km', p_image -> 'target_pace_end_sec_per_km',
    'pace_tolerance_s', p_image -> 'target_pace_tolerance_sec',
    'rpe_min', p_image -> 'target_rpe_min',
    'rpe_max', p_image -> 'target_rpe_max',
    'pace_zone', case when not private.mcp_mentions_heart_rate(p_image ->> 'pace_zone') then p_image -> 'pace_zone' end,
    'race_name', case when not private.mcp_mentions_heart_rate(p_image ->> 'race_name') then p_image -> 'race_name' end,
    'race_priority', p_image -> 'race_priority',
    'race_name_withheld', private.mcp_mentions_heart_rate(p_image ->> 'race_name'),
    'notes', case when not private.mcp_mentions_heart_rate(p_image ->> 'notes')
                  then to_jsonb(nullif(btrim(p_image ->> 'notes'), '')) end,
    'notes_withheld', private.mcp_mentions_heart_rate(p_image ->> 'notes'),
    'steps', private.mcp_plan_steps(nullif(p_image -> 'structure', 'null'::jsonb)),
    'skipped', p_image ->> 'skipped_at' is not null,
    'done', coalesce(p_image -> 'done', 'false'::jsonb)) end;
$$;

-- From 20280309100000, plus the race operations.
create or replace function private.evaluate_plan_change(p_user uuid, p_plan_id uuid, p_operations jsonb, p_today date)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_plan public.training_plans%rowtype;
  v_race boolean;
  v_built jsonb;
  v_grade jsonb;
  v_recent jsonb;
  v_withheld jsonb;
  v_coach uuid;
  v_request jsonb;
  v_message text;
begin
  select * into v_plan from public.training_plans p
   where p.id = p_plan_id and p.user_id = p_user and not p.is_template and p.club_id is null
     for update;
  if not found then
    raise exception 'No training plan of yours has that id.' using errcode = 'MCPN1';
  end if;
  perform 1
     from public.plan_workouts wo
     join public.plan_weeks w on w.id = wo.week_id
    where w.plan_id = p_plan_id
    order by wo.id
      for update of wo;

  if v_plan.status = 'paused' then
    raise exception 'This plan is paused; the runner can resume it in the Threkir app first.' using errcode = 'MCPV1';
  end if;
  if v_plan.status <> 'active' or v_plan.end_date < p_today then
    raise exception 'This plan has ended, so it stays as it is.' using errcode = 'MCPV1';
  end if;

  v_race := private.is_race_change(p_operations);
  v_built := case when v_race then private.build_race_change(p_plan_id, p_operations -> 0, p_today)
                  else private.build_plan_change(p_plan_id, p_operations, p_today) end;
  v_recent := private.recent_run_volume(p_user, now());
  v_grade := private.grade_plan_change(v_built -> 'before', v_built -> 'after', v_recent, p_today);
  if v_race then
    v_grade := private.race_week_reasons(v_grade, v_built -> 'changes');
  end if;
  -- Claude cannot see a note or pace label that mentions heart rate, so the
  -- runner is asked before one is replaced or cleared.
  v_withheld := coalesce((
    select jsonb_agg(jsonb_build_object('code', 'withheld_note_replaced', 'level', 'confirm',
                                        'date', c -> 'before' ->> 'scheduled_date')
                     order by c -> 'before' ->> 'scheduled_date')
      from jsonb_array_elements(v_built -> 'changes') c
     where c ->> 'before' is not null
       and ((private.mcp_mentions_heart_rate(c -> 'before' ->> 'notes')
             and (c -> 'before' -> 'notes') is distinct from (c -> 'after' -> 'notes'))
         or (private.mcp_mentions_heart_rate(c -> 'before' ->> 'pace_zone')
             and (c -> 'before' -> 'pace_zone') is distinct from (c -> 'after' -> 'pace_zone'))
         or (private.mcp_mentions_heart_rate(c -> 'before' ->> 'race_name')
             and (c -> 'before' -> 'race_name') is distinct from (c -> 'after' -> 'race_name')))), '[]'::jsonb);
  if jsonb_array_length(v_withheld) > 0 then
    v_grade := jsonb_build_object(
      'verdict', case when v_grade ->> 'verdict' = 'refused' then 'refused' else 'confirm' end,
      'reasons', (v_grade -> 'reasons') || v_withheld);
  end if;

  if v_grade ->> 'verdict' <> 'refused' then
    -- Try it, so what the tables' own rules refuse is refused here. MCPDR is
    -- this function's signal that the write went through.
    begin
      perform private.write_plan_change(v_built -> 'changes');
      raise exception 'dry run' using errcode = 'MCPDR';
    exception
      when sqlstate 'MCPDR' then null;
      when check_violation or unique_violation or insufficient_privilege or invalid_parameter_value then
        get stacked diagnostics v_message = message_text;
        raise exception 'The plan''s own rules refuse this: %.',
          case when v_message like 'plan_workouts: %' then substr(v_message, 16)
               else 'two workouts on one day, or a value it cannot hold' end
          using errcode = 'MCPV1';
    end;

    v_coach := private.plan_change_coach(p_user, p_plan_id);
    if v_coach is not null then
      -- What a coach can be sent has no way to say a race or a goal time.
      v_request := case when not v_race then private.plan_change_as_request(v_built -> 'changes') end;
      if v_request is not null then
        begin
          perform private.apply_plan_edit_changes(p_user, p_plan_id, p_today, false, v_request, '[]'::jsonb);
          raise exception 'dry run' using errcode = 'MCPDR';
        exception
          when sqlstate 'MCPDR' then null;
          when invalid_parameter_value or no_data_found or insufficient_privilege or check_violation or unique_violation then
            v_request := null;
        end;
      end if;
    end if;
  end if;

  return (v_built - 'before' - 'after') || v_grade || jsonb_build_object(
    'hidden_activities', v_recent -> 'hidden_activities',
    'has_coach', v_coach is not null,
    'written_by', private.plan_written_by(p_plan_id),
    'coach_request', v_request,
    'replaces_request', v_coach is not null and exists (
      select 1 from public.plan_change_requests q where q.plan_id = p_plan_id and q.status = 'pending'));
end;
$$;

-- The second half of mcp_draft_plan_change, shared with mcp_draft_race_change.
create or replace function private.store_plan_change_draft(p_user uuid, p_plan_id uuid, p_operations jsonb, p_today date)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_result jsonb;
  v_draft public.plan_change_drafts%rowtype;
begin
  v_result := private.evaluate_plan_change(p_user, p_plan_id, p_operations, p_today);
  if v_result ->> 'verdict' <> 'refused' then
    update public.plan_change_drafts d
       set status = 'discarded', decided_at = now()
     where d.user_id = p_user and d.plan_id = p_plan_id and d.status = 'open';
    insert into public.plan_change_drafts (user_id, plan_id, client_id, operations, changes, goal, verdict, reasons, fingerprint)
    values (p_user, p_plan_id, private.request_client_id(), p_operations, v_result -> 'changes', nullif(v_result -> 'goal', 'null'::jsonb),
            v_result ->> 'verdict', v_result -> 'reasons', v_result ->> 'fingerprint')
    returning * into v_draft;
  end if;

  return jsonb_build_object(
    'draft_id', v_draft.id,
    'expires_at', v_draft.expires_at,
    'plan_id', p_plan_id,
    'verdict', v_result -> 'verdict',
    'reasons', v_result -> 'reasons',
    'changes', private.plan_change_reply(v_result -> 'changes'),
    'goal', private.plan_goal_view(v_result -> 'goal'),
    'written_by', v_result -> 'written_by',
    'hidden_activities', v_result -> 'hidden_activities',
    'has_coach', v_result -> 'has_coach',
    'coach_can_be_sent_it', jsonb_typeof(v_result -> 'coach_request') = 'array',
    'replaces_request', v_result -> 'replaces_request');
end;
$$;

revoke execute on function private.store_plan_change_draft(uuid, uuid, jsonb, date) from public, anon, authenticated;

-- From 20280327100000.
create or replace function public.mcp_draft_plan_change(p_operations jsonb, p_plan_id uuid default null)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  c_drafts_a_day constant integer := 30;
  v_uid uuid := private.mcp_training_write_gate();
  v_today date := private.plan_change_today(v_uid);
  v_plan uuid := p_plan_id;
  v_first jsonb;
  v_allowed boolean;
begin
  perform private.check_plan_change_operations(p_operations);

  select c.allowed into v_allowed
    from public.check_rate_limit(v_uid, 'mcp_plan_draft_day', c_drafts_a_day, 86400) c;
  if not v_allowed then
    raise exception 'Connected apps can draft at most % plan changes a day; try again tomorrow.', c_drafts_a_day
      using errcode = 'MCPL1';
  end if;

  if v_plan is null then
    select value into v_first from jsonb_array_elements(p_operations) where value ->> 'op' <> 'add' limit 1;
    if v_first is not null then
      select w.plan_id into v_plan
        from public.plan_workouts wo
        join public.plan_weeks w on w.id = wo.week_id
        join public.training_plans p on p.id = w.plan_id
       where wo.id = (v_first ->> 'workout_id')::uuid and p.user_id = v_uid;
      if v_plan is null then
        raise exception 'No planned workout of yours has that id.' using errcode = 'MCPN1';
      end if;
    else
      select p.id into v_plan from public.training_plans p
       where p.user_id = v_uid and p.status = 'active' and not p.is_template and p.club_id is null
         and (p_operations -> 0 ->> 'date')::date between p.start_date and p.end_date
       order by p.start_date limit 1;
      if v_plan is null then
        raise exception 'No active training plan of yours covers %.', p_operations -> 0 ->> 'date' using errcode = 'MCPN1';
      end if;
    end if;
  end if;

  return private.store_plan_change_draft(v_uid, v_plan, p_operations, v_today);
end;
$$;

create or replace function public.mcp_draft_race_change(p_change jsonb, p_plan_id uuid default null)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  c_drafts_a_day constant integer := 30;
  v_uid uuid := private.mcp_race_write_gate();
  v_today date := private.plan_change_today(v_uid);
  v_plan uuid := p_plan_id;
  v_allowed boolean;
begin
  perform private.check_race_change(p_change);

  -- The same count as mcp_draft_plan_change, so two tools are not two caps.
  select c.allowed into v_allowed
    from public.check_rate_limit(v_uid, 'mcp_plan_draft_day', c_drafts_a_day, 86400) c;
  if not v_allowed then
    raise exception 'Connected apps can draft at most % plan changes a day; try again tomorrow.', c_drafts_a_day
      using errcode = 'MCPL1';
  end if;

  if v_plan is null and p_change ->> 'op' = 'change_race' then
    select w.plan_id into v_plan
      from public.plan_workouts wo
      join public.plan_weeks w on w.id = wo.week_id
      join public.training_plans p on p.id = w.plan_id
     where wo.id = (p_change ->> 'workout_id')::uuid and p.user_id = v_uid;
    if v_plan is null then
      raise exception 'No planned workout of yours has that id.' using errcode = 'MCPN1';
    end if;
  elsif v_plan is null then
    select p.id into v_plan from public.training_plans p
     where p.user_id = v_uid and p.status = 'active' and not p.is_template and p.club_id is null
       and coalesce((p_change ->> 'date')::date, v_today) between p.start_date and p.end_date
     order by p.start_date limit 1;
    if v_plan is null then
      raise exception 'No active training plan of yours covers %.', coalesce((p_change ->> 'date')::date, v_today)
        using errcode = 'MCPN1';
    end if;
  end if;

  return private.store_plan_change_draft(v_uid, v_plan, jsonb_build_array(p_change), v_today);
end;
$$;

revoke execute on function public.mcp_draft_race_change(jsonb, uuid) from public, anon, authenticated;
grant execute on function public.mcp_draft_race_change(jsonb, uuid) to mcp_connector, service_role;

-- From 20280309100000, plus the race switch and the goal.
create or replace function public.mcp_save_plan_change(
  p_draft_id uuid,
  p_confirmed boolean default false,
  p_apply_without_coach boolean default false
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.mcp_training_write_gate();
  v_today date := private.plan_change_today(v_uid);
  v_client text := private.request_client_id();
  v_plan uuid;
  d public.plan_change_drafts%rowtype;
  v_result jsonb;
  v_changes jsonb;
begin
  -- The plan before the draft, the order a new draft takes them in.
  select q.plan_id into v_plan from public.plan_change_drafts q where q.id = p_draft_id and q.user_id = v_uid;
  if not found then
    raise exception 'No draft of yours has that id.' using errcode = 'MCPN1';
  end if;
  perform 1 from public.training_plans p where p.id = v_plan for update;
  select * into d from public.plan_change_drafts q where q.id = p_draft_id and q.user_id = v_uid for update;
  if not found then
    raise exception 'No draft of yours has that id.' using errcode = 'MCPN1';
  end if;
  if private.is_race_change(d.operations) then
    perform private.mcp_race_write_gate();
  end if;
  -- A retry after a lost reply answers what the first call did.
  if d.status = 'saved' then
    v_result := (select jsonb_build_object('outcome', 'saved', 'change_id', l.id, 'plan_id', l.plan_id, 'repeated', true,
                                      'undone', l.undone_at is not null,
                                      'changes', private.plan_change_reply(l.changes),
                                      'goal', private.plan_goal_view(l.goal),
                                      'written_by', private.plan_written_by(l.plan_id),
                                      'coach_told', private.plan_change_coach(v_uid, l.plan_id) is not null)
              from public.plan_changes l where l.id = d.id);
    if v_result is null then
      raise exception 'This draft was saved, but the record of that change is gone; read the plan again before changing it.'
        using errcode = 'MCPV1';
    end if;
    return v_result;
  end if;
  if d.status = 'sent_to_coach' then
    return jsonb_build_object('outcome', 'sent_to_coach', 'change_id', null, 'plan_id', d.plan_id, 'repeated', true,
                              'undone', false, 'changes', private.plan_change_reply(d.changes),
                              'written_by', private.plan_written_by(d.plan_id), 'coach_told', true);
  end if;
  case d.status
    when 'discarded' then
      raise exception 'This draft was dropped or replaced by a newer one; draft the change again.' using errcode = 'MCPV1';
    else null;
  end case;
  if d.expires_at <= now() then
    raise exception 'This draft has expired; draft the change again.' using errcode = 'MCPV1';
  end if;

  v_result := private.evaluate_plan_change(v_uid, d.plan_id, d.operations, v_today);
  if v_result ->> 'fingerprint' <> d.fingerprint then
    raise exception 'The plan changed after this draft was made; draft the change again.' using errcode = 'MCPV1';
  end if;
  if exists (select 1 from jsonb_array_elements(v_result -> 'reasons') n
              where not d.reasons @> jsonb_build_array(n.value)) then
    raise exception 'There is a new warning about this change since it was drafted; draft it again and show the runner.'
      using errcode = 'MCPV1';
  end if;
  if v_result ->> 'verdict' <> 'ok' and p_confirmed is not true then
    raise exception 'This change has warnings the runner must agree to. Show them, and save with confirmed only after a clear yes.'
      using errcode = 'MCPV1';
  end if;

  if (v_result -> 'has_coach') = 'true'::jsonb and p_apply_without_coach is not true then
    if jsonb_typeof(v_result -> 'coach_request') <> 'array' then
      raise exception 'This plan is from the runner''s coach, and a change like this cannot be sent to the coach from here. The runner can talk to the coach, or apply it themselves (apply_without_coach), and the coach is told.'
        using errcode = 'MCPV1';
    end if;
    perform public.propose_plan_change(d.plan_id, v_today, false, v_result -> 'coach_request', '[]'::jsonb);
    update public.plan_change_drafts set status = 'sent_to_coach', decided_at = now() where id = d.id;
    return jsonb_build_object('outcome', 'sent_to_coach', 'change_id', null, 'plan_id', d.plan_id, 'repeated', false,
                              'undone', false, 'changes', private.plan_change_reply(v_result -> 'changes'),
                              'written_by', v_result -> 'written_by', 'coach_told', true);
  end if;

  -- A goal time can change with no workout to re-pace.
  v_changes := coalesce(private.write_plan_change(v_result -> 'changes'), '[]'::jsonb);
  perform private.put_plan_goal(d.plan_id, v_result #> '{goal,after}');
  insert into public.plan_changes (id, user_id, plan_id, client_id, client_name, changes, goal, verdict, reasons)
  values (d.id, v_uid, d.plan_id, v_client, private.oauth_client_name(v_client), v_changes, nullif(v_result -> 'goal', 'null'::jsonb),
          v_result ->> 'verdict', v_result -> 'reasons');
  update public.plan_change_drafts set status = 'saved', decided_at = now() where id = d.id;
  perform private.notify_coach_of_ai_plan_edit(d.plan_id);
  return jsonb_build_object('outcome', 'saved', 'change_id', d.id, 'plan_id', d.plan_id, 'repeated', false,
                            'undone', false, 'changes', private.plan_change_reply(v_changes),
                            'goal', private.plan_goal_view(v_result -> 'goal'),
                            'written_by', v_result -> 'written_by', 'coach_told', v_result -> 'has_coach');
end;
$$;

-- From 20280309100000, plus the goal.
create or replace function private.undo_plan_change(p_user uuid, p_change_id uuid)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_plan uuid;
  v_log public.plan_changes%rowtype;
  c jsonb;
  v_row public.plan_workouts%rowtype;
begin
  select l.plan_id into v_plan from public.plan_changes l where l.id = p_change_id and l.user_id = p_user;
  if not found then
    raise exception 'No saved plan change of yours has that id.' using errcode = 'MCPN1';
  end if;
  perform 1 from public.training_plans p where p.id = v_plan for update;
  select * into v_log from public.plan_changes l where l.id = p_change_id and l.user_id = p_user for update;
  if v_log.undone_at is not null then
    raise exception 'This change was already undone.' using errcode = 'MCPV1';
  end if;

  perform 1 from public.plan_workouts wo
    where wo.id in (select (e ->> 'id')::uuid from jsonb_array_elements(v_log.changes) e)
    order by wo.id
      for update;

  for c in select value from jsonb_array_elements(v_log.changes) loop
    select * into v_row from public.plan_workouts wo where wo.id = (c ->> 'id')::uuid;
    if not found then
      raise exception 'A workout in this change was removed since, so it cannot be undone.' using errcode = 'MCPV1';
    end if;
    if v_row.completed_run_id is not null or v_row.manually_completed then
      raise exception 'The workout on % was done since, so this change cannot be undone.', v_row.scheduled_date
        using errcode = 'MCPV1';
    end if;
    if private.plan_workout_image(v_row) is distinct from c -> 'after' then
      raise exception 'The workout on % was changed again since, so this change cannot be undone.', v_row.scheduled_date
        using errcode = 'MCPV1';
    end if;
  end loop;

  if v_log.goal is not null and not exists (
    select 1 from public.training_plans p
     where p.id = v_plan and private.plan_goal_image(p) = v_log.goal -> 'after'
  ) then
    raise exception 'The plan''s goal time was changed again since, so this change cannot be undone.' using errcode = 'MCPV1';
  end if;

  begin
    set constraints public.plan_workouts_one_per_day deferred;
    for c in select value from jsonb_array_elements(v_log.changes) loop
      if c ->> 'before' is null then
        delete from public.plan_workouts wo where wo.id = (c ->> 'id')::uuid;
      else
        perform private.put_plan_workout(c -> 'before');
      end if;
    end loop;
    set constraints public.plan_workouts_one_per_day immediate;
  exception
    when unique_violation then
      raise exception 'A day this change used is taken by another workout now, so it cannot be undone.' using errcode = 'MCPV1';
    -- plan_workouts_check_structure (20280307100000) refuses steps saved
    -- before it existed, and the old steps cannot go back without breaking
    -- that rule; nothing is changed.
    when invalid_parameter_value then
      raise exception 'A workout in this change had steps that Threkir no longer accepts, so it cannot be put back exactly; nothing was changed. Draft a new change instead.'
        using errcode = 'MCPV1';
  end;

  perform private.put_plan_goal(v_plan, v_log.goal -> 'before');
  update public.plan_changes set undone_at = now() where id = v_log.id;
  perform private.notify_coach_of_ai_plan_edit(v_log.plan_id);
  return jsonb_build_object(
    'change_id', v_log.id, 'plan_id', v_log.plan_id, 'written_by', private.plan_written_by(v_log.plan_id),
    'goal', private.plan_goal_view(v_log.goal || jsonb_build_object('before', v_log.goal -> 'after', 'after', v_log.goal -> 'before')),
    'changes', private.plan_change_reply((
      select jsonb_agg(jsonb_build_object('id', e ->> 'id', 'before', e -> 'after', 'after', e -> 'before',
                                          'edited_by_coach', e -> 'edited_by_coach') order by o)
        from jsonb_array_elements(v_log.changes) with ordinality x(e, o))));
end;
$$;

