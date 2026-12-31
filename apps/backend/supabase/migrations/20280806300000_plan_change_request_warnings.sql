-- A coach is shown the load warnings on a change sent for approval (decisions
-- § 3631, the gap § 3543 left).
--
--   * plan_change_request_warnings(p_request_id, p_today) works the request out on the
--     plan as it is now and grades it with private.grade_plan_change, the check
--     the runner saw in a connected app. Nothing is stored at sending: the plan
--     can move while a request waits, and a warning a client sends could be left
--     out. It writes nothing.
--   * It answers {checked, left_out, reasons}. A reason is a code and its dates,
--     never a message, a base or a ratio. `checked` is false when the request no
--     longer fits the plan, so the coach is told there was no check. `left_out`
--     is true when some days are done or past: an approval cannot include them,
--     and the rest is what was graded.
--   * p_today is the date the approval will send, held to a day either side as
--     apply_plan_edit_changes holds it. A race request keeps the athlete's date,
--     as its approval does.
--   * withheld_note_replaced is left out: it says a note mentions heart rate.
--     The other reasons come from the plan and the runs, both of which an active
--     coach already reads (20261103_001, 20261116_001).
--   * It never stands in the way of an approval: decide_plan_change does not
--     call it.
--
-- Redefined from its latest definition: apply_plan_race_request
-- (20280726610000), whose working out moved to evaluate_plan_race_request so an
-- approval and its warnings cannot read a race request differently.
--
-- Lock: functions only (docs/backend/migration_locks.md).

-- evaluate_plan_change's answer for a race request, on the plan as it is. 55000
-- when the plan no longer reads as it did when the request was sent.
create function private.evaluate_plan_race_request(p_request public.plan_change_requests)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_operation jsonb := p_request.race -> 'operation';
  v_built jsonb;
begin
  begin
    perform private.check_race_change(v_operation);
    v_built := private.evaluate_plan_change(
      p_request.athlete_id, p_request.plan_id, jsonb_build_array(v_operation),
      private.plan_change_today(p_request.athlete_id));
  exception when sqlstate 'MCPV1' or sqlstate 'MCPN1' then
    raise exception 'plan_change_requests: the plan no longer takes this change: %', sqlerrm using errcode = '55000';
  end;
  if private.race_change_as_request(v_built, v_operation) ->> 'fingerprint'
     is distinct from p_request.race ->> 'fingerprint' then
    raise exception 'plan_change_requests: the plan changed after this was sent' using errcode = '55000';
  end if;
  return v_built;
end;
$$;

revoke execute on function private.evaluate_plan_race_request(public.plan_change_requests) from public, anon, authenticated;

create or replace function private.apply_plan_race_request(p_request public.plan_change_requests)
returns void
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_built jsonb := private.evaluate_plan_race_request(p_request);
begin
  if v_built ->> 'verdict' = 'refused' then
    raise exception 'plan_change_requests: the plan no longer takes this change: its training load check refuses it'
      using errcode = '55000';
  end if;
  perform set_config('threkir.plan_race_request', 'on', true);
  perform private.write_plan_change(v_built -> 'changes');
  perform set_config('threkir.plan_race_request', '', true);
  perform private.put_plan_goal(p_request.plan_id, v_built #> '{goal,after}');
end;
$$;

revoke execute on function private.apply_plan_race_request(public.plan_change_requests) from public, anon, authenticated;

-- The grade of a request's workouts and weeks: what an approval of every line
-- would write, tried and rolled back, against the plan as it is. Days done or
-- past are left out. A request that also scales the following blocks is graded
-- one plan at a time, each following block against the last four weeks planned
-- in the block before it, as they stood before the edit: the app's chainedBase
-- (plan_edit/season.ts, decisions § 2230). The runner's recent runs describe a
-- date months before such a block starts.
create function private.grade_plan_edit_request(p_request public.plan_change_requests, p_today date)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_recent jsonb := private.recent_run_volume(p_request.athlete_id, now());
  v_base jsonb;
  v_previous uuid;
  v_mean double precision;
  v_workouts jsonb;
  v_weeks jsonb;
  v_plans uuid[];
  v_plan uuid;
  v_after jsonb;
  v_snapshot jsonb;
  v_before jsonb;
  v_reason jsonb;
  v_reasons jsonb := '[]'::jsonb;
begin
  select coalesce(jsonb_agg(c.w order by c.o), '[]'::jsonb) into v_workouts
    from jsonb_array_elements(p_request.workouts) with ordinality c(w, o)
   where not exists (
     select 1 from public.plan_workouts wo
      where wo.id = (c.w ->> 'id')::uuid
        and (wo.completed_run_id is not null or wo.manually_completed or wo.scheduled_date < p_today));
  select coalesce(jsonb_agg(c.w order by c.o), '[]'::jsonb) into v_weeks
    from jsonb_array_elements(p_request.weeks) with ordinality c(w, o)
   where not exists (
     select 1 from public.plan_weeks k join public.training_plans p on p.id = k.plan_id
      where k.id = (c.w ->> 'id')::uuid and p.start_date + k.week_index * 7 + 6 < p_today);
  if jsonb_array_length(v_workouts) + jsonb_array_length(v_weeks) = 0 then
    raise exception 'plan_change_requests: every day of this change is done or past' using errcode = '55000';
  end if;

  begin
    v_plans := private.apply_plan_edit_changes(
      p_request.athlete_id, p_request.plan_id, p_today, p_request.include_following, v_workouts, v_weeks);
    select jsonb_object_agg(p, private.plan_change_snapshot(p)) into v_after from unnest(v_plans) p;
    raise exception 'dry run' using errcode = 'PC001';
  exception when sqlstate 'PC001' then null;
  end;

  foreach v_plan in array v_plans loop
    v_before := private.plan_change_snapshot(v_plan);
    v_snapshot := v_after -> v_plan::text;
    -- build_plan_change's `eased`, for the changed days near a B or C race.
    v_snapshot := v_snapshot || jsonb_build_object('workouts', (
      select coalesce(jsonb_agg(a.wo || jsonb_build_object('eased',
               a.wo is distinct from b.wo
               and (a.wo ->> 'race_taper_applied_at' is not null
                    or private.in_bc_race_window(array[v_plan], (a.wo ->> 'scheduled_date')::date)))), '[]'::jsonb)
        from jsonb_array_elements(v_snapshot -> 'workouts') a(wo)
        left join jsonb_array_elements(v_before -> 'workouts') b(wo) on b.wo ->> 'id' = a.wo ->> 'id'));
    v_base := v_recent;
    if v_plan <> p_request.plan_id then
      select prev.id into v_previous
        from public.training_plans prev
        join public.training_plans own on own.id = p_request.plan_id
        join public.training_plans block on block.id = v_plan
       where prev.user_id = p_request.athlete_id
         and prev.start_date < block.start_date
         and (prev.id = own.id
              or (prev.status = 'active' and not prev.is_template and prev.start_date > own.end_date))
       order by prev.start_date desc
       limit 1;
      select coalesce(avg(l.volume_m), 0) into v_mean
        from (select volume_m
                from private.plan_week_loads(
                  private.plan_change_snapshot(v_previous), (v_recent ->> 'sec_per_km')::double precision)
               order by week_index desc limit 4) l;
      v_base := v_recent || jsonb_build_object(
        'weekly_m', v_mean, 'active_weeks', case when v_mean > 0 then 3 else 0 end);
    end if;
    for v_reason in
      select value from jsonb_array_elements(
        private.grade_plan_change(v_before, v_snapshot, v_base, p_today) -> 'reasons')
    loop
      if not v_reasons @> jsonb_build_array(v_reason) then
        v_reasons := v_reasons || v_reason;
      end if;
    end loop;
  end loop;
  return jsonb_build_object(
    'reasons', v_reasons,
    'left_out', jsonb_array_length(v_workouts) < jsonb_array_length(p_request.workouts)
             or jsonb_array_length(v_weeks) < jsonb_array_length(p_request.weeks));
end;
$$;

revoke execute on function private.grade_plan_edit_request(public.plan_change_requests, date) from public, anon, authenticated;

create function public.plan_change_request_warnings(p_request_id uuid, p_today date)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  caller uuid := auth.uid();
  req public.plan_change_requests%rowtype;
  v_graded jsonb;
begin
  if caller is null then
    raise exception 'plan_change_request_warnings: not authenticated' using errcode = '42501';
  end if;
  if p_today is null or p_today < current_date - 1 or p_today > current_date + 1 then
    raise exception 'plan_change_request_warnings: today must be within a day of the server date' using errcode = '22023';
  end if;
  select * into req from public.plan_change_requests q
   where q.id = p_request_id and q.coach_id = caller;
  if not found then
    raise exception 'plan_change_request_warnings: request % not found', p_request_id using errcode = 'P0002';
  end if;
  if req.status <> 'pending' then
    raise exception 'plan_change_request_warnings: the request is no longer pending' using errcode = '22023';
  end if;
  if not private.is_active_coach_of(caller, req.athlete_id) then
    raise exception 'plan_change_request_warnings: you no longer coach this athlete' using errcode = '42501';
  end if;

  begin
    v_graded := case when req.race is null then private.grade_plan_edit_request(req, p_today)
                     else private.evaluate_plan_race_request(req) end;
  exception
    when object_not_in_prerequisite_state or invalid_parameter_value or no_data_found
      or insufficient_privilege or check_violation or unique_violation then
      return jsonb_build_object('checked', false, 'left_out', false, 'reasons', '[]'::jsonb);
  end;

  return jsonb_build_object('checked', true, 'left_out', coalesce((v_graded ->> 'left_out')::boolean, false), 'reasons', (
    select coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object(
             'code', r -> 'code', 'date', r -> 'date', 'dates', r -> 'dates', 'week_start', r -> 'week_start')) order by o), '[]'::jsonb)
      from jsonb_array_elements(v_graded -> 'reasons') with ordinality x(r, o)
     where r ->> 'code' <> 'withheld_note_replaced'));
end;
$$;

revoke execute on function public.plan_change_request_warnings(uuid, date) from public, anon;
grant execute on function public.plan_change_request_warnings(uuid, date) to authenticated;
