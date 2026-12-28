-- A race or a goal time can be sent to the coach (decisions § 3543, issue #1684
-- P5.3, the gap § 3229 left).
--
--   * plan_change_requests.race holds one race operation: the operation itself
--     (§ 3229's add_race, change_race or set_goal_time), what it changes for the
--     two people to read, and a fingerprint of what they read. A request holds
--     either that or workouts and weeks, never both, so a coach answers one
--     question.
--   * mcp_save_plan_change files it for a plan a coach assigned, where it used
--     to say the change could not be sent.
--   * An approval works the operation out again on the plan as it is and writes
--     it only when the fingerprint is the same. A goal time re-paces the workouts
--     still to come on the day it is approved, as setting it that day would.
--   * decide_plan_change gains p_race. A coach's app from before this shows such
--     a request with no lines; its approval is refused, its decline works. The
--     athlete's apply needs no such word: they said yes to this change when it
--     was sent.
--
-- Redefined from their latest definitions: evaluate_plan_change,
-- store_plan_change_draft, mcp_save_plan_change (20280504100000),
-- propose_plan_change (its end moved to file_plan_change_request),
-- decide_plan_change and apply_plan_change_myself (20271115002382), and
-- notify_plan_workout_update (20280422180000).
--
-- Lock: a nullable column with no default and a NOT VALID CHECK, both catalogue
-- changes on a small table, and functions. 20280726620000 validates the CHECK.
-- The drop and create of decide_plan_change are one transaction, so no caller
-- finds it missing, and a call without p_race still resolves.

set local lock_timeout = '5s';

alter table public.plan_change_requests add column race jsonb;
alter table public.plan_change_requests
  add constraint plan_change_requests_race_check check (
    race is null
    or (workouts = '[]'::jsonb and weeks = '[]'::jsonb and not include_following
        and coalesce(jsonb_typeof(race) = 'object'
                     and jsonb_typeof(race -> 'operation') = 'object'
                     and jsonb_typeof(race -> 'changes') = 'array'
                     and jsonb_typeof(race -> 'fingerprint') = 'string', false))
  ) not valid;

comment on column public.plan_change_requests.race is
  'Set when the request is one race or goal time change: {operation, changes: [{id, before, after}], goal, fingerprint}. '
  'workouts and weeks are then empty (decisions § 3543).';

-- What the athlete and the coach read of a workout: no note, step or pace,
-- which a request about a race does not ask about.
create function private.race_request_image(p_image jsonb)
returns jsonb
language sql
immutable
set search_path = ''
as $$
  select case when jsonb_typeof(p_image) = 'object' then jsonb_build_object(
    'scheduled_date', p_image -> 'scheduled_date',
    'kind', p_image -> 'kind',
    'target_distance_m', p_image -> 'target_distance_m',
    'target_duration_seconds', p_image -> 'target_duration_seconds',
    'race_name', p_image -> 'race_name',
    'race_priority', p_image -> 'race_priority',
    'skipped_at', p_image -> 'skipped_at') end;
$$;

revoke execute on function private.race_request_image(jsonb) from public, anon, authenticated;

-- build_race_change's answer as a request. The fingerprint covers the whole of
-- the race's day, notes included, or the goal before and after. It leaves out
-- the workouts a goal time re-paces, which are other ones each day.
create function private.race_change_as_request(p_built jsonb, p_operation jsonb)
returns jsonb
language sql
immutable
set search_path = ''
as $$
  select jsonb_build_object(
    'operation', p_operation,
    'changes', (
      select coalesce(jsonb_agg(jsonb_build_object(
               'id', c -> 'id',
               'before', private.race_request_image(c -> 'before'),
               'after', private.race_request_image(c -> 'after')) order by o), '[]'::jsonb)
        from jsonb_array_elements(p_built -> 'changes') with ordinality x(c, o)),
    'goal', case when g.moves then jsonb_build_object(
      'distance_m', p_built #> '{goal,distance_m}',
      'recent_5k', p_built #> '{goal,recent_5k}',
      'before', jsonb_build_object('goal_time_seconds', p_built #> '{goal,before,goal_time_seconds}'),
      'after', jsonb_build_object('goal_time_seconds', p_built #> '{goal,after,goal_time_seconds}')) end,
    'fingerprint', md5(case when g.moves then (p_built -> 'goal')::text else (
      select coalesce(string_agg(coalesce((c -> 'before')::text, '') || '|' || (c -> 'after')::text, '|' order by o), '')
        from jsonb_array_elements(p_built -> 'changes') with ordinality x(c, o)) end))
    from (select coalesce(jsonb_typeof(p_built -> 'goal') = 'object', false) as moves) g;
$$;

revoke execute on function private.race_change_as_request(jsonb, jsonb) from public, anon, authenticated;

-- Files a checked change with the coach, in place of an older one still waiting.
create function private.file_plan_change_request(
  p_plan_id uuid,
  p_athlete uuid,
  p_coach uuid,
  p_include_following boolean default false,
  p_workouts jsonb default '[]'::jsonb,
  p_weeks jsonb default '[]'::jsonb,
  p_race jsonb default null
)
returns uuid
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_id uuid;
begin
  update public.plan_change_requests
  set status = 'withdrawn', decided_at = now()
  where plan_id = p_plan_id and status = 'pending';

  insert into public.plan_change_requests (plan_id, athlete_id, coach_id, include_following, workouts, weeks, race)
  values (p_plan_id, p_athlete, p_coach, p_include_following, p_workouts, p_weeks, p_race)
  returning id into v_id;

  update public.notifications
  set created_at = now()
  where user_id = p_coach and actor_id = p_athlete and kind = 'plan_change_request'
    and plan_id = p_plan_id and read_at is null;
  if not found then
    insert into public.notifications (user_id, actor_id, kind, plan_id)
    values (p_coach, p_athlete, 'plan_change_request', p_plan_id);
  end if;

  return v_id;
end;
$$;

revoke execute on function private.file_plan_change_request(uuid, uuid, uuid, boolean, jsonb, jsonb, jsonb)
  from public, anon, authenticated;

create or replace function notify_plan_workout_update()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  plan_owner  uuid;
  the_plan_id uuid;
  editor      uuid := auth.uid();
begin
  -- private.recheck_workout_advice clearing a line that stopped being true is
  -- not an edit: whoever changed the other day is not this workout's editor.
  if pg_trigger_depth() > 1 and new.advice is distinct from old.advice then
    return new;
  end if;
  -- An approved goal time re-paces every workout still to come; the answer to
  -- the request says it once.
  if editor is null or current_setting('threkir.plan_race_request', true) = 'on' then
    return new;
  end if;
  select tp.user_id, tp.id
    into plan_owner, the_plan_id
  from plan_weeks pw
  join training_plans tp on tp.id = pw.plan_id
  where pw.id = new.week_id;
  -- Only notify when someone other than the owner made the edit.
  if plan_owner is null or plan_owner = editor then
    return new;
  end if;
  insert into notifications (user_id, actor_id, kind, plan_id)
    values (plan_owner, editor, 'plan_update', the_plan_id);
  return new;
end;
$$;

-- Writes a race request to the athlete's plan, or nothing. 55000 when the plan
-- no longer reads as it did when the request was sent.
create function private.apply_plan_race_request(p_request public.plan_change_requests)
returns void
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
  if v_built ->> 'verdict' = 'refused' then
    raise exception 'plan_change_requests: the plan no longer takes this change: its training load check refuses it'
      using errcode = '55000';
  end if;
  if private.race_change_as_request(v_built, v_operation) ->> 'fingerprint'
     is distinct from p_request.race ->> 'fingerprint' then
    raise exception 'plan_change_requests: the plan changed after this was sent' using errcode = '55000';
  end if;
  perform set_config('threkir.plan_race_request', 'on', true);
  perform private.write_plan_change(v_built -> 'changes');
  perform set_config('threkir.plan_race_request', '', true);
  perform private.put_plan_goal(p_request.plan_id, v_built #> '{goal,after}');
end;
$$;

revoke execute on function private.apply_plan_race_request(public.plan_change_requests) from public, anon, authenticated;

-- ─────────────────────────── The path every plan change takes ───────────────────────────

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
      v_request := case when v_race then private.race_change_as_request(v_built, p_operations -> 0)
                        else private.plan_change_as_request(v_built -> 'changes') end;
      if v_request is not null and not v_race then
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
    'coach_can_be_sent_it', jsonb_typeof(v_result -> 'coach_request') in ('array', 'object'),
    'replaces_request', v_result -> 'replaces_request');
end;
$$;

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
                              'goal', private.plan_goal_view(d.goal),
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
    if jsonb_typeof(v_result -> 'coach_request') not in ('array', 'object') then
      raise exception 'This plan is from the runner''s coach, and a change like this cannot be sent to the coach from here. The runner can talk to the coach, or apply it themselves (apply_without_coach), and the coach is told.'
        using errcode = 'MCPV1';
    end if;
    if jsonb_typeof(v_result -> 'coach_request') = 'object' then
      perform private.file_plan_change_request(
        d.plan_id, v_uid, private.plan_change_coach(v_uid, d.plan_id), p_race => v_result -> 'coach_request');
    else
      perform public.propose_plan_change(d.plan_id, v_today, false, v_result -> 'coach_request', '[]'::jsonb);
    end if;
    update public.plan_change_drafts set status = 'sent_to_coach', decided_at = now() where id = d.id;
    return jsonb_build_object('outcome', 'sent_to_coach', 'change_id', null, 'plan_id', d.plan_id, 'repeated', false,
                              'undone', false, 'changes', private.plan_change_reply(v_result -> 'changes'),
                              'goal', private.plan_goal_view(v_result -> 'goal'),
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

-- ─────────────────────────── The athlete and the coach ───────────────────────────

create or replace function public.propose_plan_change(
  p_plan_id uuid,
  p_today date,
  p_include_following boolean,
  p_workouts jsonb,
  p_weeks jsonb
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  caller uuid := auth.uid();
  v_coach uuid;
begin
  if caller is null then
    raise exception using
      errcode = 'insufficient_privilege',
      message = 'propose_plan_change: not authenticated';
  end if;

  select tp.assigned_by_coach_id into v_coach
  from training_plans tp
  where tp.id = p_plan_id and tp.user_id = caller
  for update;
  if not found then
    raise exception using
      errcode = 'no_data_found',
      message = format('propose_plan_change: plan %s not found', p_plan_id);
  end if;
  if v_coach is null or v_coach = caller
     or not private.is_active_coach_of(v_coach, caller) then
    raise exception using
      errcode = 'insufficient_privilege',
      message = 'propose_plan_change: the plan has no coach you are linked with';
  end if;
  if p_include_following is null
     or p_workouts is null or jsonb_typeof(p_workouts) <> 'array'
     or p_weeks is null or jsonb_typeof(p_weeks) <> 'array' then
    raise exception using
      errcode = 'invalid_parameter_value',
      message = 'propose_plan_change: a scope and two lists of changes are required';
  end if;
  if jsonb_array_length(p_workouts) + jsonb_array_length(p_weeks) = 0 then
    raise exception using
      errcode = 'invalid_parameter_value',
      message = 'propose_plan_change: nothing to change';
  end if;

  -- Run the change set and undo it, so whatever the apply would refuse is
  -- refused here with its own error. PC001 is this function's own signal.
  begin
    perform private.apply_plan_edit_changes(
      caller, p_plan_id, p_today, p_include_following, p_workouts, p_weeks);
    raise exception using errcode = 'PC001', message = 'propose_plan_change: dry run';
  exception when sqlstate 'PC001' then
    null;
  end;

  return private.file_plan_change_request(
    p_plan_id, caller, v_coach, p_include_following, p_workouts, p_weeks);
end;
$$;

drop function public.decide_plan_change(uuid, boolean, date, uuid[], uuid[], text);

-- The coach decides. p_workout_ids / p_week_ids pick the lines to approve
-- (null = every line); each must be a line of the request. p_race says the
-- coach was shown a race or goal time change.
create function public.decide_plan_change(
  p_request_id uuid,
  p_approve boolean,
  p_today date,
  p_workout_ids uuid[] default null,
  p_week_ids uuid[] default null,
  p_note text default null,
  p_race boolean default false
)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  caller uuid := auth.uid();
  req plan_change_requests%rowtype;
  v_note text := nullif(btrim(coalesce(p_note, '')), '');
  v_workouts jsonb := '[]'::jsonb;
  v_weeks jsonb := '[]'::jsonb;
  v_edited boolean := false;
begin
  if caller is null then
    raise exception using
      errcode = 'insufficient_privilege',
      message = 'decide_plan_change: not authenticated';
  end if;
  if p_approve is null then
    raise exception using
      errcode = 'invalid_parameter_value',
      message = 'decide_plan_change: approve or decline';
  end if;
  if v_note is not null and char_length(v_note) > 500 then
    raise exception using
      errcode = 'invalid_parameter_value',
      message = 'decide_plan_change: the note is longer than 500 characters';
  end if;

  select * into req from plan_change_requests
  where id = p_request_id and coach_id = caller
  for update;
  if not found then
    raise exception using
      errcode = 'no_data_found',
      message = format('decide_plan_change: request %s not found', p_request_id);
  end if;
  if req.status <> 'pending' then
    raise exception using
      errcode = 'invalid_parameter_value',
      message = 'decide_plan_change: the request is no longer pending';
  end if;
  if not private.is_active_coach_of(caller, req.athlete_id) then
    raise exception using
      errcode = 'insufficient_privilege',
      message = 'decide_plan_change: you no longer coach this athlete';
  end if;

  if p_approve and req.race is not null then
    -- An app from before this column shows such a request with no lines, so it
    -- may not approve what it could not show.
    if p_race is not true then
      raise exception using
        errcode = 'invalid_parameter_value',
        message = 'decide_plan_change: this request changes a race or the goal time; approve it as one';
    end if;
    perform private.apply_plan_race_request(req);

    update plan_change_requests
    set status = 'approved', decided_at = now(), coach_note = v_note
    where id = req.id;
  elsif p_approve then
    if p_workout_ids is null then
      v_workouts := req.workouts;
    else
      if exists (
        select 1 from unnest(p_workout_ids) i
        where not exists (
          select 1 from jsonb_array_elements(req.workouts) w where (w->>'id')::uuid = i)
      ) then
        raise exception using
          errcode = 'invalid_parameter_value',
          message = 'decide_plan_change: a chosen workout is not in the request';
      end if;
      select coalesce(jsonb_agg(t.w order by t.o), '[]'::jsonb) into v_workouts
      from jsonb_array_elements(req.workouts) with ordinality as t(w, o)
      where (t.w->>'id')::uuid = any (p_workout_ids);
    end if;
    if p_week_ids is null then
      v_weeks := req.weeks;
    else
      if exists (
        select 1 from unnest(p_week_ids) i
        where not exists (
          select 1 from jsonb_array_elements(req.weeks) w where (w->>'id')::uuid = i)
      ) then
        raise exception using
          errcode = 'invalid_parameter_value',
          message = 'decide_plan_change: a chosen week is not in the request';
      end if;
      select coalesce(jsonb_agg(t.w order by t.o), '[]'::jsonb) into v_weeks
      from jsonb_array_elements(req.weeks) with ordinality as t(w, o)
      where (t.w->>'id')::uuid = any (p_week_ids);
    end if;
    if jsonb_array_length(v_workouts) + jsonb_array_length(v_weeks) = 0 then
      raise exception using
        errcode = 'invalid_parameter_value',
        message = 'decide_plan_change: approve at least one change, or decline';
    end if;
    v_edited := jsonb_array_length(v_workouts) <> jsonb_array_length(req.workouts)
             or jsonb_array_length(v_weeks) <> jsonb_array_length(req.weeks);

    perform private.apply_plan_edit_changes(
      req.athlete_id, req.plan_id, p_today, req.include_following, v_workouts, v_weeks);

    update plan_change_requests
    set status = 'approved', decided_at = now(), coach_note = v_note,
        workouts = v_workouts, weeks = v_weeks, edited_by_coach = v_edited
    where id = req.id;
  else
    update plan_change_requests
    set status = 'declined', decided_at = now(), coach_note = v_note
    where id = req.id;
  end if;

  update notifications
  set read_at = now()
  where user_id = caller and actor_id = req.athlete_id and kind = 'plan_change_request'
    and plan_id = req.plan_id and read_at is null;

  insert into notifications (user_id, actor_id, kind, plan_id)
  values (req.athlete_id, caller, 'plan_change_decision', req.plan_id);
end;
$$;

revoke execute on function public.decide_plan_change(uuid, boolean, date, uuid[], uuid[], text, boolean) from public, anon;
grant execute on function public.decide_plan_change(uuid, boolean, date, uuid[], uuid[], text, boolean) to authenticated;

create or replace function public.apply_plan_change_myself(p_request_id uuid, p_today date)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  caller uuid := auth.uid();
  req plan_change_requests%rowtype;
  v_plan uuid;
begin
  if caller is null then
    raise exception using
      errcode = 'insufficient_privilege',
      message = 'apply_plan_change_myself: not authenticated';
  end if;
  select * into req from plan_change_requests
  where id = p_request_id and athlete_id = caller
  for update;
  if not found then
    raise exception using
      errcode = 'no_data_found',
      message = format('apply_plan_change_myself: request %s not found', p_request_id);
  end if;
  if req.status <> 'pending' then
    raise exception using
      errcode = 'invalid_parameter_value',
      message = 'apply_plan_change_myself: the request is no longer pending';
  end if;

  if req.race is not null then
    perform private.apply_plan_race_request(req);
    perform private.notify_coach_of_ai_plan_edit(req.plan_id);
  else
    foreach v_plan in array private.apply_plan_edit_changes(
      caller, req.plan_id, p_today, req.include_following, req.workouts, req.weeks
    ) loop
      perform private.notify_coach_of_ai_plan_edit(v_plan);
    end loop;
  end if;

  update plan_change_requests
  set status = 'overridden', decided_at = now()
  where id = req.id;

  delete from notifications
  where user_id = req.coach_id and actor_id = caller and kind = 'plan_change_request'
    and plan_id = req.plan_id and read_at is null;
end;
$$;
