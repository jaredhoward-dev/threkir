-- A connected app ticks a planned workout done or not done, and pauses,
-- resumes, renames or ends a plan (issue #1684 P5.2, decisions § 3219).
--
-- Behind the `mcp_plan_upkeep` switch and page 3's `plan_upkeep`, both from
-- 20280422190000. Each function writes the columns the app's own button writes
-- and no others, as the signed-in runner, so the triggers that award badges,
-- stamp paused_at, record a run the runner unlinked and tell people about an
-- edit run as they do for the app. Resuming calls public.resume_training_plan.
--
--   * mcp_mark_planned_workout: markWorkoutCompleted (web core/data.ts). Where
--     the app asks first (unlinking a run) or shows no such button (done on a
--     skipped workout), it needs p_confirmed.
--   * mcp_pause_training_plan: pausePlan, but only on an active plan.
--   * mcp_resume_training_plan: resumePlan, with the shift the app offers.
--     A shift must be named by the end date it gives the plan.
--   * mcp_rename_training_plan: updatePlanMeta's name.
--   * mcp_end_training_plan: finishPlan ('completed') or Abandon ('abandoned').
--
-- Only the runner's own active or paused plan. A coach's plan is no exception:
-- in the app the runner does all five without the coach, whose approval is for
-- changes to the workouts themselves, and the coach is not notified.
--
-- A repeat writes nothing and answers changed: false. The errors carry the plan
-- change functions' SQLSTATEs: MCPV1 refused as asked, MCPN1 not the runner's,
-- MCPF1 switched off, not approved or signed out.
--
-- Lock: functions only.

create or replace function private.mcp_plan_upkeep_gate()
returns uuid
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
begin
  if v_uid is null or not private.mcp_session_live() then
    raise exception 'Access to Threkir was revoked or has expired; reconnect the connector.'
      using errcode = 'MCPF1';
  end if;
  if not private.mcp_plan_upkeep_enabled() then
    raise exception 'Keeping a training plan up to date from a connected app is not switched on.'
      using errcode = 'MCPF1';
  end if;
  perform private.mcp_require_page('plan_upkeep');
  perform private.mcp_require_level('add');
  return v_uid;
end;
$$;

revoke execute on function private.mcp_plan_upkeep_gate() from public, anon, authenticated;

-- The runner's own plan, locked, so nothing done on the phone lands between the
-- checks and the write.
create or replace function private.mcp_upkeep_plan(p_user uuid, p_plan_id uuid)
returns public.training_plans
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_plan public.training_plans%rowtype;
begin
  select * into v_plan
    from public.training_plans p
   where p.id = p_plan_id and p.user_id = p_user and not p.is_template
     for update;
  if not found then
    raise exception 'The runner has no plan of their own with that id.' using errcode = 'MCPN1';
  end if;
  return v_plan;
end;
$$;

revoke execute on function private.mcp_upkeep_plan(uuid, uuid) from public, anon, authenticated;

create or replace function private.mcp_refuse_ended_plan(p_plan public.training_plans)
returns void
language plpgsql
immutable
set search_path = ''
as $$
begin
  if p_plan.status not in ('active', 'paused') then
    raise exception 'This plan has already ended (it is %), so a connected app cannot change it.', p_plan.status
      using errcode = 'MCPV1';
  end if;
end;
$$;

revoke execute on function private.mcp_refuse_ended_plan(public.training_plans) from public, anon, authenticated;

create or replace function private.mcp_plan_upkeep_reply(p_plan_id uuid, p_changed boolean)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select jsonb_build_object(
           'plan_id', p.id,
           'changed', p_changed,
           'status', p.status,
           'name', case when not private.mcp_mentions_heart_rate(p.name) then p.name end,
           'name_withheld', private.mcp_mentions_heart_rate(p.name),
           'start_date', p.start_date,
           'end_date', p.end_date,
           'written_by', private.plan_written_by(p.id))
    from public.training_plans p
   where p.id = p_plan_id;
$$;

revoke execute on function private.mcp_plan_upkeep_reply(uuid, boolean) from public, anon, authenticated;

-- ─────────────────────────── A workout done or not done ───────────────────────────

create or replace function public.mcp_mark_planned_workout(
  p_workout_id uuid,
  p_done boolean,
  p_confirmed boolean default false
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.mcp_plan_upkeep_gate();
  v_plan_id uuid;
  v_plan public.training_plans%rowtype;
  v_wo public.plan_workouts%rowtype;
  v_is_done boolean;
  v_unlinks boolean := false;
  v_unskips boolean := false;
begin
  if p_done is null then
    raise exception 'Say whether the workout was done or not done.' using errcode = 'MCPV1';
  end if;
  select w.plan_id into v_plan_id
    from public.plan_workouts wo
    join public.plan_weeks w on w.id = wo.week_id
    join public.training_plans p on p.id = w.plan_id
   where wo.id = p_workout_id and p.user_id = v_uid and not p.is_template;
  if not found then
    raise exception 'The runner has no planned workout of their own with that id.' using errcode = 'MCPN1';
  end if;
  v_plan := private.mcp_upkeep_plan(v_uid, v_plan_id);
  perform private.mcp_refuse_ended_plan(v_plan);
  select * into v_wo from public.plan_workouts wo where wo.id = p_workout_id for update;
  if not found then
    raise exception 'That workout was removed from the plan.' using errcode = 'MCPN1';
  end if;
  v_is_done := v_wo.completed_run_id is not null or v_wo.manually_completed;

  if v_is_done <> p_done then
    if p_done then
      if v_wo.kind = 'rest' then
        raise exception 'That day is a rest day, so there is nothing to mark done.' using errcode = 'MCPV1';
      end if;
      v_unskips := v_wo.skipped_at is not null;
      if v_unskips and p_confirmed is not true then
        raise exception 'The workout on % is marked skipped, and marking it done clears that. Ask the runner, and send confirmed only after a clear yes.',
          v_wo.scheduled_date using errcode = 'MCPV1';
      end if;
    elsif v_wo.completed_run_id is not null then
      if not exists (
        select 1 from public.runs r
         where r.id = v_wo.completed_run_id and r.user_id = v_uid and not private.mcp_source_hidden(r.source)
      ) then
        raise exception 'The workout on % was done with an activity connected apps cannot read, so only the runner can change it, in Threkir.',
          v_wo.scheduled_date using errcode = 'MCPV1';
      end if;
      v_unlinks := true;
      if p_confirmed is not true then
        raise exception 'The workout on % was done with a recorded run. Marking it not done unlinks that run (the run itself stays), and only the runner can link it again, in Threkir. Ask the runner, and send confirmed only after a clear yes.',
          v_wo.scheduled_date using errcode = 'MCPV1';
      end if;
    end if;

    update public.plan_workouts wo
       set completed_run_id = null,
           manually_completed = p_done,
           completed_at = case when p_done then now() end,
           skipped_at = case when p_done then null else wo.skipped_at end
     where wo.id = v_wo.id;
  end if;

  return jsonb_build_object(
    'workout_id', v_wo.id, 'plan_id', v_plan.id, 'date', v_wo.scheduled_date, 'kind', v_wo.kind,
    'done', p_done, 'changed', v_is_done <> p_done, 'run_unlinked', v_unlinks, 'skip_cleared', v_unskips);
end;
$$;

-- ─────────────────────────── Pause and resume ───────────────────────────

create or replace function public.mcp_pause_training_plan(p_plan_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_plan public.training_plans%rowtype := private.mcp_upkeep_plan(private.mcp_plan_upkeep_gate(), p_plan_id);
begin
  perform private.mcp_refuse_ended_plan(v_plan);
  if v_plan.status = 'active' then
    update public.training_plans p set status = 'paused' where p.id = v_plan.id;
  end if;
  return private.mcp_plan_upkeep_reply(v_plan.id, v_plan.status = 'active');
end;
$$;

-- resumeShift (web training/plan_resume.ts, mobile plan_resume.dart), which the
-- app works out on the device. It is here as well because a connected app can
-- call the function below directly and must not choose its own shift;
-- mcp_plan_upkeep_test.sql runs that module's cases against it.
create or replace function private.plan_resume_shift(p_start date, p_paused_on date, p_today date, p_week_count integer)
returns table (from_week_index integer, weeks integer)
language sql
immutable
set search_path = ''
as $$
  select k.paused_week + 1, least(k.today_week - k.paused_week, 52)
    from (select floor((p_paused_on - p_start) / 7.0)::integer as paused_week,
                 floor((p_today - p_start) / 7.0)::integer as today_week) k
   where k.paused_week >= 0
     and k.today_week - k.paused_week >= 1
     and k.paused_week + 1 < p_week_count;
$$;

revoke execute on function private.plan_resume_shift(date, date, date, integer) from public, anon, authenticated;

create or replace function public.mcp_resume_training_plan(p_plan_id uuid, p_new_end_date date default null)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.mcp_plan_upkeep_gate();
  v_plan public.training_plans%rowtype := private.mcp_upkeep_plan(v_uid, p_plan_id);
  v_zone text;
  v_from integer;
  v_weeks integer;
  v_end date;
begin
  perform private.mcp_refuse_ended_plan(v_plan);
  if v_plan.status = 'active' then
    return private.mcp_plan_upkeep_reply(v_plan.id, false) || '{"weeks_moved": 0}'::jsonb;
  end if;

  select s.prefs ->> 'time_zone' into v_zone from public.user_settings s where s.user_id = v_uid;
  select s.from_week_index, s.weeks into v_from, v_weeks
    from private.plan_resume_shift(
           v_plan.start_date,
           private.athlete_local_date(v_zone, v_plan.paused_at),
           private.athlete_local_date(v_zone, now()),
           (select count(*)::integer from public.plan_weeks w where w.plan_id = v_plan.id)) s;
  v_weeks := coalesce(v_weeks, 0);
  v_end := v_plan.end_date + 7 * v_weeks;

  if exists (
    select 1 from public.training_plans o
     where o.user_id = v_uid and o.id <> v_plan.id and o.status = 'active'
       and o.start_date <= v_end and o.end_date >= v_plan.start_date
  ) then
    raise exception 'Another active plan covers some of the same dates, so this one cannot be resumed. The other plan has to be paused or ended first.'
      using errcode = 'MCPV1';
  end if;
  if p_new_end_date is distinct from v_end and (v_weeks > 0 or p_new_end_date is not null) then
    if v_weeks = 0 then
      raise exception 'Resuming this plan now moves nothing: it still ends on %. Tell the runner, and call again with that new_end_date after a clear yes.', v_end
        using errcode = 'MCPV1';
    end if;
    raise exception 'Resuming this plan now moves the weeks not yet started back % week(s), so it would end on % instead of %. Tell the runner, and call again with that new_end_date after a clear yes.',
      v_weeks, v_end, v_plan.end_date using errcode = 'MCPV1';
  end if;

  perform public.resume_training_plan(v_plan.id, v_from, v_weeks);
  return private.mcp_plan_upkeep_reply(v_plan.id, true) || jsonb_build_object('weeks_moved', v_weeks);
exception
  -- A plan started on the phone between the check and the write.
  when exclusion_violation then
    raise exception 'Another active plan covers some of the same dates, so this one cannot be resumed. The other plan has to be paused or ended first.'
      using errcode = 'MCPV1';
end;
$$;

-- ─────────────────────────── Rename ───────────────────────────

create or replace function public.mcp_rename_training_plan(p_plan_id uuid, p_current_name text, p_new_name text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_plan public.training_plans%rowtype := private.mcp_upkeep_plan(private.mcp_plan_upkeep_gate(), p_plan_id);
  v_new text := private.mcp_plan_text(to_jsonb(p_new_name), 'plan', 'new_name', 120);
begin
  perform private.mcp_refuse_ended_plan(v_plan);
  if v_new is null then
    raise exception 'The new name is empty.' using errcode = 'MCPV1';
  end if;
  if private.mcp_mentions_heart_rate(v_new) then
    raise exception 'A connected app cannot give a plan a name that mentions heart rate; choose a name without it.'
      using errcode = 'MCPV1';
  end if;
  -- As a goal whose title is withheld (§ 3188): the reply could not say what
  -- the name was, so nobody could put it back.
  if private.mcp_mentions_heart_rate(v_plan.name) then
    raise exception 'This plan''s name mentions heart rate, so connected apps cannot see it or change it; the runner can rename the plan in Threkir.'
      using errcode = 'MCPV1';
  end if;
  if v_plan.name = v_new then
    return private.mcp_plan_upkeep_reply(v_plan.id, false) || jsonb_build_object('previous_name', v_plan.name);
  end if;
  if btrim(p_current_name) is distinct from btrim(v_plan.name) then
    raise exception 'The plan''s name is not the current_name you sent: it was changed since, or misread. Read the plan again and ask the runner.'
      using errcode = 'MCPV1';
  end if;
  update public.training_plans p set name = v_new where p.id = v_plan.id;
  return private.mcp_plan_upkeep_reply(v_plan.id, true) || jsonb_build_object('previous_name', v_plan.name);
end;
$$;

-- ─────────────────────────── End ───────────────────────────

create or replace function public.mcp_end_training_plan(p_plan_id uuid, p_end_as text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.mcp_plan_upkeep_gate();
  v_plan public.training_plans%rowtype;
begin
  -- Nothing brings an ended plan back, so 'add' is not enough (decisions § 3219).
  perform private.mcp_require_level('edit');
  v_plan := private.mcp_upkeep_plan(v_uid, p_plan_id);
  if p_end_as is null or p_end_as not in ('completed', 'abandoned') then
    raise exception 'end_as must be completed or abandoned.' using errcode = 'MCPV1';
  end if;
  if v_plan.status = p_end_as then
    return private.mcp_plan_upkeep_reply(v_plan.id, false);
  end if;
  perform private.mcp_refuse_ended_plan(v_plan);
  if p_end_as = 'completed' then
    if v_plan.status = 'paused' then
      raise exception 'This plan is paused, so it cannot be filed as completed. Ask the runner whether to resume it first or end it as abandoned.'
        using errcode = 'MCPV1';
    end if;
    if v_plan.end_date >= private.plan_change_today(v_uid) then
      raise exception 'This plan runs until %, so it can be filed as completed only after that day. Ask the runner whether to end it now as abandoned.',
        v_plan.end_date using errcode = 'MCPV1';
    end if;
  end if;
  update public.training_plans p set status = p_end_as where p.id = v_plan.id;
  return private.mcp_plan_upkeep_reply(v_plan.id, true);
end;
$$;

-- ─────────────────────────── Grants ───────────────────────────

revoke execute on function public.mcp_mark_planned_workout(uuid, boolean, boolean) from public, anon, authenticated;
revoke execute on function public.mcp_pause_training_plan(uuid) from public, anon, authenticated;
revoke execute on function public.mcp_resume_training_plan(uuid, date) from public, anon, authenticated;
revoke execute on function public.mcp_rename_training_plan(uuid, text, text) from public, anon, authenticated;
revoke execute on function public.mcp_end_training_plan(uuid, text) from public, anon, authenticated;
grant execute on function public.mcp_mark_planned_workout(uuid, boolean, boolean) to mcp_connector, service_role;
grant execute on function public.mcp_pause_training_plan(uuid) to mcp_connector, service_role;
grant execute on function public.mcp_resume_training_plan(uuid, date) to mcp_connector, service_role;
grant execute on function public.mcp_rename_training_plan(uuid, text, text) to mcp_connector, service_role;
grant execute on function public.mcp_end_training_plan(uuid, text) to mcp_connector, service_role;
