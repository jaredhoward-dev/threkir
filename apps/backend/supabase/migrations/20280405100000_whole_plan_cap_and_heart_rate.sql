-- Review fixes to whole plans drafted by a connected app (issue #1672 C3;
-- decisions § 3187). 20280312100000 is released, so each function below is
-- its latest definition (the migration named above it) with only the change
-- listed here: same arguments, return type, security and search_path.
-- `create or replace` keeps each function's owner and grants.
--
--   1. private.grade_whole_plan adds two reasons. `week_over_cap` (refused):
--      a week asking for more than 250 km outside its races. With too little
--      history a week is compared only with the plan's own earlier weeks, so
--      nothing else stops a first week of any size. `untargeted_workout`
--      (unknown): a session with no distance, duration or steps, whose load
--      nothing can measure.
--   2. create_training_plan, the app's own save, leaves `week_over_cap` out
--      as it leaves `week_load_high` out: load never refuses the runner's own
--      plan (owner, 2026-12-21). `untargeted_workout` is not a refusal.
--   3. private.check_connector_plan refuses a plan name or notes, a race name
--      or a workout's steps that mention heart rate, as it already refused
--      week and workout notes.
--   4. private.whole_plan_mask_names: the connector's replies name a plan
--      whose name mentions heart rate only as `name: null, name_withheld:
--      true`, in `reasons` as in `replaces`. The stored draft keeps the name,
--      which the runner reads in the app.
--   5. start_drafted_plan tells a coach once: when the draft is sent to them,
--      or, when it never was, when the runner starts it without them.
--
-- Lock: functions only; no table is altered or scanned
-- (docs/backend/migration_locks.md).

-- From 20280312100000_whole_plan_drafts.sql.
create or replace function private.grade_whole_plan(p_user uuid, p_plan jsonb, p_weeks jsonb, p_overlap text, p_today date)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_start date := (p_plan->>'start_date')::date;
  v_end date := (p_plan->>'end_date')::date;
  v_recent jsonb := private.recent_run_volume(p_user, now());
  v_grade jsonb;
  v_overlaps jsonb := private.whole_plan_overlaps(p_user, v_start, v_end, p_overlap);
  v_reasons jsonb;
  v_extra jsonb := '[]'::jsonb;
  o jsonb;
begin
  v_grade := private.grade_plan_change('{}'::jsonb, private.whole_plan_snapshot(p_plan, p_weeks), v_recent, p_today);
  for o in select value from jsonb_array_elements(v_overlaps) loop
    if p_overlap = 'refuse' then
      v_extra := v_extra || jsonb_build_object('code', 'overlaps_plan', 'level', 'refused',
        'plan_id', o->'plan_id', 'name', o->'name', 'from', o->'start_date', 'to', o->'end_date');
    elsif p_overlap = 'trim' and (o->>'start_date')::date >= v_start then
      v_extra := v_extra || jsonb_build_object('code', 'trim_impossible', 'level', 'refused',
        'plan_id', o->'plan_id', 'name', o->'name', 'from', o->'start_date', 'to', o->'end_date');
    else
      v_extra := v_extra || jsonb_build_object(
        'code', case p_overlap when 'trim' then 'trims_plan' else 'replaces_plan' end, 'level', 'confirm',
        'plan_id', o->'plan_id', 'name', o->'name', 'from', o->'start_date', 'to', o->'end_date',
        'ends_on', o->'ends_on', 'coach', o->'coach');
    end if;
  end loop;
  -- A race week's distance is the race itself, not training load, so a
  -- 100-mile race week is not graded against the taper before it.
  select coalesce(jsonb_agg(x order by n), '[]'::jsonb) into v_reasons
    from jsonb_array_elements(v_grade -> 'reasons') with ordinality r(x, n)
   where not (x ->> 'code' in ('week_load_high', 'week_load_elevated')
              and exists (select 1 from jsonb_array_elements(p_weeks) wk
                           where (wk ->> 'week_index')::integer = (x ->> 'week')::integer - 1
                             and wk ->> 'phase' = 'race'));
  -- With too little history a week is compared only with the plan's own
  -- earlier weeks, so no week may pass an absolute cap; and a session with
  -- no distance, duration or steps carries a load nothing can measure.
  -- A race is left out of the cap, so a 240-mile race week is not refused.
  select v_reasons || coalesce(jsonb_agg(jsonb_build_object(
           'code', 'week_over_cap', 'level', 'refused', 'week', c.week_index + 1,
           'week_start', v_start + c.week_index * 7)
           order by c.week_index), '[]'::jsonb)
    into v_reasons
    from (
      select (wk ->> 'week_index')::integer as week_index,
             sum(greatest(coalesce(private.json_positive(wo -> 'target_distance_m'), 0),
                          coalesce(private.json_positive(wo -> 'target_duration_seconds'), 0) * 1000
                            / coalesce((v_recent ->> 'sec_per_km')::double precision, 360),
                          private.workout_structure_metres(wo -> 'structure',
                            coalesce((v_recent ->> 'sec_per_km')::double precision, 360)))) as metres
        from jsonb_array_elements(p_weeks) wk
        cross join lateral jsonb_array_elements(coalesce(wk -> 'workouts', '[]'::jsonb)) wo
       where wo ->> 'kind' not in ('rest', 'race')
       group by 1
    ) c
   where c.metres > 250000;
  select v_reasons || coalesce(jsonb_agg(jsonb_build_object(
           'code', 'untargeted_workout', 'level', 'unknown', 'date', wo ->> 'scheduled_date')
           order by wo ->> 'scheduled_date'), '[]'::jsonb)
    into v_reasons
    from jsonb_array_elements(p_weeks) wk
    cross join lateral jsonb_array_elements(coalesce(wk -> 'workouts', '[]'::jsonb)) wo
   where wo ->> 'kind' <> 'rest'
     and coalesce(private.json_positive(wo -> 'target_distance_m'), private.json_positive(wo -> 'target_duration_seconds')) is null
     and coalesce(private.workout_structure_metres(wo -> 'structure', 360), 0) = 0;
  v_reasons := v_reasons || v_extra;
  return jsonb_build_object(
    'verdict', case
      when v_reasons @> '[{"level":"refused"}]'::jsonb then 'refused'
      when v_reasons @> '[{"level":"confirm"}]'::jsonb then 'confirm'
      when v_reasons @> '[{"level":"unknown"}]'::jsonb then 'unknown'
      else 'ok'
    end,
    'reasons', v_reasons,
    'replaces', (select coalesce(jsonb_agg(o2 - 'updated_at'), '[]'::jsonb)
                   from jsonb_array_elements(v_overlaps) o2
                  where p_overlap <> 'refuse'),
    'hidden_activities', coalesce((v_recent ->> 'hidden_activities')::integer, 0),
    'fingerprint', md5(v_overlaps::text));
end;
$$;

-- From 20280312100000_whole_plan_drafts.sql.
create or replace function public.create_training_plan(
  p_plan jsonb,
  p_weeks jsonb,
  p_overlap text default 'refuse',
  p_confirmed boolean default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  caller uuid := auth.uid();
  v_grade jsonb;
  v_refused jsonb;
begin
  if caller is null then
    raise exception 'create_training_plan: not authenticated';
  end if;
  if p_overlap is null or p_overlap not in ('refuse', 'replace', 'trim') then
    raise exception using
      errcode = 'invalid_parameter_value',
      message = 'create_training_plan: overlap must be refuse, replace or trim';
  end if;
  perform private.check_training_plan_payload(p_plan, p_weeks);

  v_grade := private.grade_whole_plan(caller, p_plan, p_weeks, p_overlap, private.plan_change_today(caller));
  -- week_load_high and week_over_cap are left out: on the runner's own plan
  -- the app's ramp check (plan_ramp.ts) is the only word on load.
  select coalesce(jsonb_agg(x), '[]'::jsonb) into v_refused
    from jsonb_array_elements(v_grade -> 'reasons') x
   where x ->> 'level' = 'refused' and x ->> 'code' not in ('week_load_high', 'week_over_cap');
  -- An overlap keeps its old error, which clients already read.
  if jsonb_array_length(v_refused) > 0
     and not v_refused @> '[{"code":"overlaps_plan"}]'::jsonb
     and not v_refused @> '[{"code":"trim_impossible"}]'::jsonb then
    raise exception using
      errcode = 'PLNR1',
      message = 'create_training_plan: a workout in this plan is not valid or is outside its week',
      detail = v_refused::text;
  end if;
  -- The runner's yes is for what the plan ends: the overlap dialog names
  -- those plans. Only an explicit false is a missing yes: a build from before
  -- p_confirmed showed the same dialog and sends nothing. Two hard days side
  -- by side are the generator's back-to-back weekend for an ultra, so they
  -- are not asked about here.
  if ((v_grade -> 'reasons') @> '[{"code":"replaces_plan"}]'::jsonb
      or (v_grade -> 'reasons') @> '[{"code":"trims_plan"}]'::jsonb)
     and p_confirmed is false then
    raise exception using
      errcode = 'PLNC1',
      message = 'create_training_plan: this plan needs the runner''s yes first',
      detail = (v_grade -> 'reasons')::text;
  end if;

  return private.insert_training_plan(caller, p_plan, p_weeks, p_overlap);
end;
$$;

-- From 20280312100000_whole_plan_drafts.sql.
create or replace function private.check_connector_plan(p_plan jsonb, p_weeks jsonb)
returns void
language plpgsql
stable
set search_path = ''
as $$
declare
  c_plan_keys constant text[] := array['name', 'goal_event', 'goal_distance_m', 'goal_time_seconds', 'start_date',
    'end_date', 'days_per_week', 'vdot', 'current_5k_seconds', 'notes', 'race_listing_id'];
  c_week_keys constant text[] := array['week_index', 'phase', 'target_volume_m', 'notes', 'advice', 'workouts'];
  c_workout_keys constant text[] := array['scheduled_date', 'kind', 'target_distance_m', 'target_duration_seconds',
    'target_pace_sec_per_km', 'target_pace_tolerance_sec', 'structure', 'notes', 'race_name', 'race_priority'];
  v_key text;
  wk jsonb;
  wo jsonb;
begin
  if jsonb_typeof(p_plan) <> 'object' or jsonb_typeof(p_weeks) <> 'array' then
    raise exception 'plan must be an object and weeks a list.' using errcode = 'MCPV1';
  end if;
  select k into v_key from jsonb_object_keys(p_plan) k where k <> all (c_plan_keys) order by k limit 1;
  if v_key is not null then
    raise exception 'The plan has no field "%".', v_key using errcode = 'MCPV1';
  end if;
  select k into v_key from jsonb_each(p_plan) e(k, v)
   where k in ('goal_distance_m', 'goal_time_seconds', 'days_per_week', 'vdot', 'current_5k_seconds')
     and jsonb_typeof(v) not in ('number', 'null')
   order by k limit 1;
  if v_key is not null then
    raise exception '% must be a number.', v_key using errcode = 'MCPV1';
  end if;
  if coalesce(p_plan->>'goal_event', '') not in ('distance_5k', 'distance_10k', 'distance_half', 'distance_full', 'custom') then
    raise exception 'goal_event must be distance_5k, distance_10k, distance_half, distance_full or custom.' using errcode = 'MCPV1';
  end if;
  if private.mcp_mentions_heart_rate(p_plan->>'name') or private.mcp_mentions_heart_rate(p_plan->>'notes') then
    raise exception 'The plan''s name and notes cannot mention heart rate.' using errcode = 'MCPV1';
  end if;
  if char_length(p_plan->>'name') > 120 or char_length(p_plan->>'notes') > 2000 then
    raise exception 'The name can be at most 120 characters and the notes 2000.' using errcode = 'MCPV1';
  end if;
  if jsonb_array_length(p_weeks) > 60 then
    raise exception 'A plan can have at most 60 weeks.' using errcode = 'MCPV1';
  end if;
  if (select count(distinct value->>'week_index') from jsonb_array_elements(p_weeks)) <> jsonb_array_length(p_weeks) then
    raise exception 'Every week needs its own week_index.' using errcode = 'MCPV1';
  end if;
  for wk in select value from jsonb_array_elements(p_weeks) loop
    if jsonb_typeof(wk) <> 'object' then
      raise exception 'Every week must be an object.' using errcode = 'MCPV1';
    end if;
    select k into v_key from jsonb_object_keys(wk) k where k <> all (c_week_keys) order by k limit 1;
    if v_key is not null then
      raise exception 'A week has no field "%".', v_key using errcode = 'MCPV1';
    end if;
    if coalesce(wk->>'week_index', '') !~ '^\d{1,2}$' then
      raise exception 'week_index must be a whole number from 0.' using errcode = 'MCPV1';
    end if;
    if jsonb_typeof(coalesce(wk->'target_volume_m', 'null'::jsonb)) not in ('number', 'null') then
      raise exception 'target_volume_m must be a number of metres.' using errcode = 'MCPV1';
    end if;
    if wk->>'phase' is not null and wk->>'phase' not in ('base', 'build', 'peak', 'taper', 'race', 'graduation') then
      raise exception 'phase must be base, build, peak, taper, race or graduation.' using errcode = 'MCPV1';
    end if;
    if wk->>'advice' is not null and wk->>'advice' <> 'step_back' then
      raise exception 'advice can only be step_back.' using errcode = 'MCPV1';
    end if;
    if char_length(wk->>'notes') > 2000 then
      raise exception 'Week notes can be at most 2000 characters.' using errcode = 'MCPV1';
    end if;
    if private.mcp_mentions_heart_rate(wk->>'notes') then
      raise exception 'Week notes cannot set heart-rate targets.' using errcode = 'MCPV1';
    end if;
    for wo in select value from jsonb_array_elements(coalesce(wk->'workouts', '[]'::jsonb)) loop
      if jsonb_typeof(wo) <> 'object' then
        raise exception 'Every workout must be an object.' using errcode = 'MCPV1';
      end if;
      select k into v_key from jsonb_object_keys(wo) k where k <> all (c_workout_keys) order by k limit 1;
      if v_key is not null then
        raise exception 'A workout has no field "%"; heart-rate targets are not set from here.', v_key using errcode = 'MCPV1';
      end if;
      select k into v_key from jsonb_each(wo) e(k, v)
       where k like 'target\_%' and jsonb_typeof(v) not in ('number', 'null')
       order by k limit 1;
      if v_key is not null then
        raise exception '% must be a number.', v_key using errcode = 'MCPV1';
      end if;
      if jsonb_typeof(coalesce(wo->'structure', 'null'::jsonb)) not in ('object', 'null') then
        raise exception 'structure must be an object, or null.' using errcode = 'MCPV1';
      end if;
      if coalesce(wo->>'kind', '') not in ('easy', 'long', 'recovery', 'tempo', 'interval', 'marathon_pace', 'walk_run', 'race', 'rest') then
        raise exception 'kind must be one of easy, long, recovery, tempo, interval, marathon_pace, walk_run, race or rest.'
          using errcode = 'MCPV1';
      end if;
      if coalesce(wo->>'scheduled_date', '') !~ '^\d{4}-\d{2}-\d{2}$' then
        raise exception 'Every workout needs a scheduled_date, YYYY-MM-DD.' using errcode = 'MCPV1';
      end if;
      if wo->>'race_priority' is not null and wo->>'race_priority' not in ('A', 'B', 'C') then
        raise exception 'race_priority must be A, B or C.' using errcode = 'MCPV1';
      end if;
      if char_length(wo->>'race_name') > 120 then
        raise exception 'A race name can be at most 120 characters.' using errcode = 'MCPV1';
      end if;
      if private.mcp_mentions_heart_rate(wo->>'notes') or private.mcp_mentions_heart_rate(wo->>'race_name')
         or private.mcp_mentions_heart_rate((wo->'structure')::text) then
        raise exception 'A workout''s notes, race name and steps cannot set heart-rate targets.' using errcode = 'MCPV1';
      end if;
    end loop;
  end loop;
end;
$$;

-- A plan name that mentions heart rate is withheld from the connector, as
-- mcp_training_plans withholds it (20280301100000). The id never leaves.
create or replace function private.whole_plan_mask_names(p_items jsonb)
returns jsonb
language sql
immutable
set search_path = ''
as $$
  select coalesce(jsonb_agg(case when private.mcp_mentions_heart_rate(x ->> 'name')
                                 then (x - 'plan_id') || '{"name": null, "name_withheld": true}'::jsonb
                                 else x - 'plan_id' end order by n), '[]'::jsonb)
    from jsonb_array_elements(coalesce(p_items, '[]'::jsonb)) with ordinality r(x, n);
$$;

revoke execute on function private.whole_plan_mask_names(jsonb) from public, anon, authenticated;

-- From 20280312100000_whole_plan_drafts.sql.
create or replace function private.whole_plan_draft_reply(p_draft public.training_plan_drafts)
returns jsonb
language sql
stable
set search_path = ''
as $$
  select jsonb_build_object(
    'draft_id', p_draft.id,
    'expires_at', p_draft.expires_at,
    'status', p_draft.status,
    'verdict', p_draft.verdict,
    'reasons', private.whole_plan_mask_names(p_draft.reasons),
    'replaces', private.whole_plan_mask_names(p_draft.replaces),
    'hidden_activities', p_draft.hidden_activities,
    'weeks', private.whole_plan_week_list(p_draft.plan, p_draft.weeks));
$$;

-- From 20280327100000_mcp_refusals_any_connected_app.sql.
create or replace function public.mcp_draft_training_plan(
  p_plan jsonb,
  p_weeks jsonb,
  p_overlap text default 'refuse',
  p_request_id text default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  c_drafts_a_day constant integer := 10;
  v_uid uuid := private.mcp_training_write_gate();
  v_today date := private.plan_change_today(v_uid);
  v_allowed boolean;
  v_grade jsonb;
  v_message text;
  v_draft public.training_plan_drafts%rowtype;
begin
  if coalesce(p_request_id, '') !~ '^[A-Za-z0-9_-]{8,64}$' then
    raise exception 'request_id must be 8 to 64 letters, digits, - or _.' using errcode = 'MCPV1';
  end if;
  if p_overlap is null or p_overlap not in ('refuse', 'replace', 'trim') then
    raise exception 'overlap must be refuse, replace or trim.' using errcode = 'MCPV1';
  end if;

  perform pg_advisory_xact_lock(hashtextextended('mcp_draft_training_plan:' || v_uid || ':' || p_request_id, 0));
  select * into v_draft from public.training_plan_drafts d
   where d.user_id = v_uid and d.request_id = p_request_id;
  if found then
    if v_draft.plan is distinct from p_plan or v_draft.weeks is distinct from p_weeks
       or v_draft.overlap is distinct from p_overlap then
      raise exception 'This request_id was used for a different plan; send a new request_id.' using errcode = 'MCPV1';
    end if;
    return private.whole_plan_draft_reply(v_draft) || jsonb_build_object('repeated', true);
  end if;

  perform private.check_connector_plan(p_plan, p_weeks);
  begin
    perform private.check_training_plan_payload(p_plan, p_weeks);
  exception
    when invalid_parameter_value or invalid_datetime_format or datetime_field_overflow or invalid_text_representation then
      get stacked diagnostics v_message = message_text;
      raise exception '%', regexp_replace(v_message, '^create_training_plan: ', '') using errcode = 'MCPV1';
  end;
  if (p_plan->>'end_date')::date < v_today then
    raise exception 'The plan ends before today.' using errcode = 'MCPV1';
  end if;

  select c.allowed into v_allowed
    from public.check_rate_limit(v_uid, 'mcp_whole_plan_draft_day', c_drafts_a_day, 86400) c;
  if not v_allowed then
    raise exception 'Connected apps can draft at most % whole plans a day; try again tomorrow.', c_drafts_a_day
      using errcode = 'MCPL1';
  end if;

  v_grade := private.grade_whole_plan(v_uid, p_plan, p_weeks, p_overlap, v_today);

  if v_grade ->> 'verdict' <> 'refused' then
    update public.training_plan_drafts d
       set status = 'discarded', decided_at = now()
     where d.user_id = v_uid and d.status = 'open';
    insert into public.training_plan_drafts (user_id, client_id, client_name, request_id, plan, weeks, overlap,
                                             replaces, verdict, reasons, hidden_activities, fingerprint)
    values (v_uid, private.request_client_id(), private.oauth_client_name(private.request_client_id()), p_request_id,
            p_plan, p_weeks, p_overlap, v_grade -> 'replaces',
            v_grade ->> 'verdict', v_grade -> 'reasons', (v_grade ->> 'hidden_activities')::integer,
            v_grade ->> 'fingerprint')
    returning * into v_draft;
    return private.whole_plan_draft_reply(v_draft) || jsonb_build_object('repeated', false);
  end if;

  return jsonb_build_object(
    'draft_id', null, 'expires_at', null, 'verdict', 'refused',
    'reasons', private.whole_plan_mask_names(v_grade -> 'reasons'),
    'replaces', private.whole_plan_mask_names(v_grade -> 'replaces'),
    'hidden_activities', v_grade -> 'hidden_activities',
    'weeks', private.whole_plan_week_list(p_plan, p_weeks), 'repeated', false);
end;
$$;

-- From 20280312100000_whole_plan_drafts.sql.
create or replace function public.start_drafted_plan(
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
  v_uid uuid := auth.uid();
  v_draft public.training_plan_drafts%rowtype;
  v_grade jsonb;
  v_new jsonb;
  v_plan_id uuid;
  r jsonb;
begin
  -- The connector's role holds no EXECUTE here; a token from any connected
  -- app is refused as well, so only the runner in the app starts a plan.
  if v_uid is null or coalesce(auth.role(), '') <> 'authenticated'
     or private.request_client_id() is not null then
    raise exception 'start_drafted_plan: only the runner can start a plan, in the app'
      using errcode = 'insufficient_privilege';
  end if;

  select * into v_draft from public.training_plan_drafts d
   where d.id = p_draft_id and d.user_id = v_uid
     for update;
  if not found then
    raise exception using errcode = 'PLND1', message = 'start_drafted_plan: no plan draft of yours has that id',
      detail = 'not_found';
  end if;
  if v_draft.status = 'started' then
    return jsonb_build_object('outcome', 'started', 'plan_id', v_draft.plan_id, 'replaced', v_draft.replaces,
                              'repeated', true);
  end if;
  if v_draft.status = 'discarded' then
    raise exception using errcode = 'PLND1', message = 'start_drafted_plan: this draft was discarded',
      detail = 'not_open';
  end if;
  if v_draft.expires_at <= now() then
    raise exception using errcode = 'PLND1', message = 'start_drafted_plan: this draft has expired',
      detail = 'expired';
  end if;
  if v_draft.status = 'sent_to_coach' and not coalesce(p_apply_without_coach, false) then
    return jsonb_build_object('outcome', 'sent_to_coach', 'plan_id', null, 'replaced', v_draft.replaces,
                              'repeated', true);
  end if;

  perform 1 from public.training_plans p
   where p.user_id = v_uid and p.status = 'active'
   order by p.id
     for update;
  v_grade := private.grade_whole_plan(v_uid, v_draft.plan, v_draft.weeks, v_draft.overlap,
                                      private.plan_change_today(v_uid));
  if v_grade ->> 'fingerprint' <> v_draft.fingerprint then
    raise exception using errcode = 'PLND1',
      message = 'start_drafted_plan: one of your plans changed since this was drafted',
      detail = 'plan_changed';
  end if;
  select coalesce(jsonb_agg(x), '[]'::jsonb) into v_new
    from jsonb_array_elements(v_grade -> 'reasons') x
   where x ->> 'level' <> 'unknown' and not v_draft.reasons @> jsonb_build_array(x);
  if v_grade ->> 'verdict' = 'refused' or jsonb_array_length(v_new) > 0 then
    raise exception using errcode = 'PLND1',
      message = 'start_drafted_plan: graded again, this plan now has a warning it was drafted without',
      detail = 'regraded', hint = (v_grade -> 'reasons')::text;
  end if;
  if v_grade ->> 'verdict' in ('confirm', 'unknown') and not coalesce(p_confirmed, false) then
    raise exception using errcode = 'PLND1',
      message = 'start_drafted_plan: show the runner the warnings and ask for a yes first',
      detail = 'needs_yes', hint = (v_grade -> 'reasons')::text;
  end if;

  if not coalesce(p_apply_without_coach, false)
     and exists (select 1 from jsonb_array_elements(v_grade -> 'replaces') x where x -> 'coach' = 'true'::jsonb) then
    update public.training_plan_drafts d set status = 'sent_to_coach', decided_at = now() where d.id = v_draft.id;
    for r in select value from jsonb_array_elements(v_grade -> 'replaces') where value -> 'coach' = 'true'::jsonb loop
      perform private.notify_coach_of_ai_plan_edit((r ->> 'plan_id')::uuid);
    end loop;
    return jsonb_build_object('outcome', 'sent_to_coach', 'plan_id', null, 'replaced', v_grade -> 'replaces',
                              'repeated', false);
  end if;

  -- The coach hears of a replacement once: when it reaches them, or, if it
  -- never did, when the runner starts it without them.
  if v_draft.status = 'open' then
    for r in select value from jsonb_array_elements(v_grade -> 'replaces') where value -> 'coach' = 'true'::jsonb loop
      perform private.notify_coach_of_ai_plan_edit((r ->> 'plan_id')::uuid);
    end loop;
  end if;
  v_plan_id := private.insert_training_plan(v_uid, v_draft.plan, v_draft.weeks, v_draft.overlap);
  insert into private.app_drafted_plans (plan_id) values (v_plan_id);
  update public.training_plan_drafts d
     set status = 'started', decided_at = now(), plan_id = v_plan_id
   where d.id = v_draft.id;
  return jsonb_build_object('outcome', 'started', 'plan_id', v_plan_id, 'replaced', v_grade -> 'replaces',
                            'repeated', false);
end;
$$;
