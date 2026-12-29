-- A connected app asks to end the runner's training plan, and only the
-- runner's own answer ends it (issue #1684 "Safety design" 2, decisions § 3579).
--
-- Until now public.mcp_end_training_plan ended a plan at once at the level
-- 'edit'. Nothing brings an ended plan back, so it was the one thing a
-- connected app could do at once that the runner could not undo. It is dropped
-- here, and ending a plan becomes a request like a run's delete (20280602100000).
--
-- It uses public.change_requests and not public.plan_change_requests: that
-- table holds drafted changes to a plan's workouts, answered on the plan's own
-- page and never asked about in the chat, while change_requests has the
-- "Waiting for you" list, the 24 hours, the fingerprint, the answer both
-- clients already make and Threkir's own question in the chat.
--
--   * A new kind 'training_plan' and a new action 'end'. An end is neither an
--     edit nor a delete: nothing is put in the trash and nothing can be undone,
--     so it takes none of their branches. An applied end is cleared like a
--     refusal and is never listed again, because there is no undo to offer.
--   * public.mcp_request_plan_end(p_plan_id, p_end_as, p_request_id): behind
--     `mcp_plan_upkeep` and `mcp_own_data_write`, both consent page entries and
--     the level 'edit'. It takes the checks the old function made: the runner's
--     own active or paused plan, 'completed' only for an active plan past its
--     last day.
--   * The fingerprint holds the plan's status, name and dates, so a plan paused,
--     resumed, renamed or moved since the app asked is left as it is.
--   * A day's plan ends have their own limit of 5.
--   * The chat question is asked only when the app's reads give it the plan
--     (the consent page lists `plan`) and its name can be shown: a name that
--     mentions heart rate is held back, a plan has no other way to be told
--     apart, and so that request waits in Threkir. The row carries the plan's
--     dates and the status it would end with.
--
-- Replaced, each from its latest definition: private.lock_change_item,
-- private.change_item_fingerprint, private.change_request_reply and
-- private.drop_change_requests (20280605100000), private.store_change_request
-- (20280602100000), private.answer_change_request_as (20280729200000),
-- private.mcp_chat_question_kinds and private.mcp_change_question_row
-- (20280730100000), and public.undo_change_request (20280430100000), which
-- answers 'not_found' for an end. public.answer_change_request,
-- public.mcp_change_question, public.mcp_answer_change_request and
-- public.mcp_change_request_status call those and are not replaced.
--
-- SQLSTATEs as there: MCPV1 refused as asked, MCPN1 no such item, MCPF1 switched
-- off or not allowed, MCPL1 a limit.
--
-- Lock: three CHECKs on a table no switch lets anything into in production yet
-- (their scan is of no rows worth the name), functions, and a trigger on
-- training_plans, which waits for writes in flight and is a catalogue-only step
-- (docs/backend/migration_locks.md).

set local lock_timeout = '5s';

drop function public.mcp_end_training_plan(uuid, text);

alter table public.change_requests
  drop constraint change_requests_item_kind_check,
  add constraint change_requests_item_kind_check
    check (item_kind in ('gym_workout', 'water_day', 'saved_meal', 'recipe', 'run', 'setting', 'gym_routine', 'food', 'training_plan')),
  drop constraint change_requests_action_check,
  add constraint change_requests_action_check
    check (action in ('edit', 'delete', 'end')),
  add constraint change_requests_end_is_a_plan_check
    check ((action = 'end') = (item_kind = 'training_plan'));

-- ─────────────────────────── A training plan ───────────────────────────

create or replace function private.training_plan_end_fingerprint(p_user_id uuid, p_id uuid)
returns text
language sql
stable
security definer
set search_path = ''
as $$
  select encode(sha256(convert_to(
           jsonb_build_object('status', p.status, 'name', p.name, 'start_date', p.start_date, 'end_date', p.end_date)::text,
           'UTF8')), 'hex')
    from public.training_plans p
   where p.id = p_id and p.user_id = p_user_id and not p.is_template;
$$;

revoke execute on function private.training_plan_end_fingerprint(uuid, uuid) from public, anon, authenticated, service_role;

-- Ends the plan as the request says. False when it is gone or has ended since.
create or replace function private.apply_plan_end(p_request public.change_requests)
returns boolean
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_end_as constant text := p_request.after ->> 'status';
begin
  if v_end_as is null or v_end_as not in ('completed', 'abandoned') then
    return false;
  end if;
  update public.training_plans p
     set status = v_end_as
   where p.id = p_request.item_id and p.user_id = p_request.user_id and not p.is_template
     and p.status in ('active', 'paused')
     and (v_end_as = 'abandoned'
          or (p.status = 'active' and p.end_date < private.plan_change_today(p_request.user_id)));
  return found;
end;
$$;

revoke execute on function private.apply_plan_end(public.change_requests) from public, anon, authenticated, service_role;

-- ─────────────────────────── What differs between kinds of item ───────────────────────────

-- From 20280605100000, plus a training plan.
create or replace function private.lock_change_item(p_request public.change_requests)
returns void
language plpgsql
volatile
security definer
set search_path = ''
as $$
begin
  case p_request.item_kind
    when 'gym_workout' then
      perform 1 from public.gym_workouts g
        where g.id = p_request.item_id and g.user_id = p_request.user_id for update;
    when 'water_day' then
      perform 1 from public.water_intake w
        where w.user_id = p_request.user_id and w.day = (p_request.before ->> 'day')::date for update;
    when 'saved_meal' then
      perform 1 from public.meal_templates t
        where t.id = p_request.item_id and t.user_id = p_request.user_id for update;
    when 'recipe' then
      perform 1 from public.recipes r
        where r.id = p_request.item_id and r.user_id = p_request.user_id for update;
    when 'run' then
      -- The owner's lock every write to runs takes before its row
      -- (20270918000002), taken in that order so the two cannot deadlock.
      perform pg_advisory_xact_lock(hashtext('achievements:' || p_request.user_id::text));
      perform 1 from public.runs r
        where r.id = p_request.item_id and r.user_id = p_request.user_id for update;
    when 'setting' then
      perform 1 from public.user_settings s where s.user_id = p_request.user_id for update;
    when 'gym_routine' then
      perform 1 from public.gym_routines r
        where r.id = p_request.item_id and r.author_id = p_request.user_id for update;
    when 'food' then
      perform 1 from public.food_log f
        where f.id = p_request.item_id and f.user_id = p_request.user_id for update;
    when 'training_plan' then
      perform 1 from public.training_plans p
        where p.id = p_request.item_id and p.user_id = p_request.user_id for update;
    else null;
  end case;
end;
$$;

create or replace function private.change_item_fingerprint(p_request public.change_requests)
returns text
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  return case p_request.item_kind
    when 'gym_workout' then private.gym_workout_content_hash(p_request.item_id)
    when 'water_day' then coalesce(
      (select concat_ws('/', w.ml, w.app_ml, extract(epoch from w.updated_at)) from public.water_intake w
        where w.user_id = p_request.user_id and w.day = (p_request.before ->> 'day')::date), 'none')
    when 'saved_meal' then private.saved_meal_content_hash('saved_meal', p_request.item_id)
    when 'recipe' then private.saved_meal_content_hash('recipe', p_request.item_id)
    when 'run' then private.run_edit_fingerprint(p_request.user_id, p_request.item_id)
    when 'setting' then md5(concat_ws('/',
      coalesce((select (s.prefs -> (p_request.before ->> 'setting'))::text from public.user_settings s
                 where s.user_id = p_request.user_id), 'none'),
      case when p_request.before ->> 'setting' = 'preferred_unit' then concat_ws('/',
        coalesce((select p.preferred_unit from public.user_profiles p where p.id = p_request.user_id), 'none'),
        coalesce((select (s.prefs -> 'units_pace_format')::text from public.user_settings s
                   where s.user_id = p_request.user_id), 'none')) end))
    when 'gym_routine' then private.gym_routine_change_fingerprint(p_request.user_id, p_request.item_id)
    when 'food' then private.food_entry_fingerprint(p_request.user_id, p_request.item_id)
    when 'training_plan' then private.training_plan_end_fingerprint(p_request.user_id, p_request.item_id)
  end;
end;
$$;

-- From 20280605100000, plus a training plan. `end_as` is null once the request
-- is closed, as the dates of the others are.
create or replace function private.change_request_reply(p_id uuid, p_repeated boolean)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select jsonb_build_object(
           'change_id', c.id,
           'kind', c.item_kind,
           'action', c.action,
           'fields', case when c.action = 'edit' then (
             select coalesce(jsonb_agg(k order by k), '[]') from jsonb_object_keys(c.before) k
              where k not in ('per_serving', 'day', 'setting')) end,
           'status', case when c.status = 'waiting' and private.change_request_expires_at(c) <= now() then 'expired' else c.status end,
           'expires_at', private.change_request_expires_at(c),
           'repeated', p_repeated)
         || case c.item_kind
              when 'gym_workout' then jsonb_build_object('workout_id', c.item_id, 'started_at', c.item_date)
              when 'water_day' then jsonb_build_object('date', c.before -> 'day')
              when 'run' then jsonb_build_object('run_id', c.item_id, 'started_at', c.item_date)
              when 'setting' then jsonb_build_object('setting', c.before -> 'setting')
              when 'gym_routine' then jsonb_build_object('routine_id', c.item_id)
              when 'food' then jsonb_build_object('entry_id', c.item_id, 'started_at', c.item_date)
              when 'training_plan' then jsonb_build_object('plan_id', c.item_id, 'end_as', c.after -> 'status')
              else jsonb_build_object('saved_meal_id', c.item_id)
            end
    from public.change_requests c
   where c.id = p_id;
$$;

-- From 20280605100000, plus training_plans.
create or replace function private.drop_change_requests()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if tg_table_name = 'deleted_items' then
    delete from public.change_requests c
     where c.item_id = old.item_id and c.user_id = old.user_id and c.item_kind = old.item_kind;
  else
    delete from public.change_requests c
     where c.item_id = old.id
       and c.item_kind = case tg_table_name
                           when 'gym_workouts' then 'gym_workout' when 'recipes' then 'recipe' when 'runs' then 'run'
                           when 'gym_routines' then 'gym_routine'
                           when 'food_log' then 'food'
                           when 'training_plans' then 'training_plan'
                           else 'saved_meal' end
       and not (c.action = 'delete' and c.status = 'applied');
  end if;
  return null;
end;
$$;

create trigger training_plans_drop_change_requests
  after delete on public.training_plans
  for each row execute function private.drop_change_requests();

-- From 20280602100000, plus a day's limit of its own for ended plans.
create or replace function private.store_change_request(p_request public.change_requests)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  c_edits_a_day constant integer := 50;
  c_deletes_a_day constant integer := 20;
  c_run_deletes_a_day constant integer := 10;
  c_plan_ends_a_day constant integer := 5;
  c_max_waiting constant integer := 5;
  v_id uuid;
  v_run_delete constant boolean := p_request.action = 'delete' and p_request.item_kind = 'run';
  v_max integer := case when p_request.action = 'edit' then c_edits_a_day
                        when p_request.action = 'end' then c_plan_ends_a_day
                        when v_run_delete then c_run_deletes_a_day else c_deletes_a_day end;
  v_allowed boolean;
  v_retry integer;
begin
  delete from public.change_requests c
   where c.user_id = p_request.user_id and c.client_id = private.request_client_id()
     and c.item_kind = p_request.item_kind and c.item_id = p_request.item_id and c.status = 'waiting';
  if (select count(*) from public.change_requests c
       where c.user_id = p_request.user_id and c.status = 'waiting'
         and c.created_at > now() - private.change_request_answer_window()) >= c_max_waiting then
    raise exception 'The runner already has % changes from connected apps waiting for their answer, the most there can be. They can answer them in Threkir, under Waiting for you.',
      c_max_waiting using errcode = 'MCPL1';
  end if;

  if p_request.action = 'edit' then
    select c.allowed, c.retry_after_seconds into v_allowed, v_retry
      from public.check_rate_limit(p_request.user_id, 'mcp_own_edit_request_day', c_edits_a_day, 86400) c;
  elsif p_request.action = 'end' then
    select c.allowed, c.retry_after_seconds into v_allowed, v_retry
      from public.check_rate_limit(p_request.user_id, 'mcp_plan_end_request_day', c_plan_ends_a_day, 86400) c;
  elsif v_run_delete then
    select c.allowed, c.retry_after_seconds into v_allowed, v_retry
      from public.check_rate_limit(p_request.user_id, 'mcp_run_delete_request_day', c_run_deletes_a_day, 86400) c;
  else
    select c.allowed, c.retry_after_seconds into v_allowed, v_retry
      from public.check_rate_limit(p_request.user_id, 'mcp_own_delete_request_day', c_deletes_a_day, 86400) c;
  end if;
  if not v_allowed then
    v_retry := greatest(coalesce(v_retry, 0), 60);
    raise exception 'Connected apps can ask for at most % % a day; try again in %.',
      v_max, case when p_request.action = 'edit' then 'edits' when p_request.action = 'end' then 'ended plans'
                  when v_run_delete then 'deleted runs' else 'deletes' end,
      case when v_retry >= 3600 then ceil(v_retry / 3600.0)::integer || ' hour(s)'
           else ceil(v_retry / 60.0)::integer || ' minute(s)' end
      using errcode = 'MCPL1';
  end if;

  insert into public.change_requests (
    user_id, client_id, request_id, payload_hash, item_kind, item_id, item_name, item_date, action, before, after, fingerprint)
  values (
    p_request.user_id, private.request_client_id(), p_request.request_id, p_request.payload_hash, p_request.item_kind,
    p_request.item_id, p_request.item_name, p_request.item_date, p_request.action, p_request.before, p_request.after,
    p_request.fingerprint)
  returning id into v_id;
  return private.change_request_reply(v_id, false);
end;
$$;

-- ─────────────────────────── The runner's answer ───────────────────────────

-- From 20280729200000, plus the end of a plan.
create or replace function private.answer_change_request_as(p_uid uuid, p_id uuid, p_approve boolean)
returns text
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_request public.change_requests;
  v_original jsonb;
  v_answered_in constant text := case when private.request_client_id() is null then 'app' else 'chat' end;
begin
  if p_uid is null then
    raise exception 'answer_change_request: no runner' using errcode = '42501';
  end if;
  if p_approve is null then
    raise exception 'answer_change_request: say yes or no' using errcode = 'invalid_parameter_value';
  end if;
  -- mcp_log_gym_workout's own lock, taken first as it takes it, so an app cannot
  -- log a workout between the check for an overlap and the change.
  perform pg_advisory_xact_lock(hashtextextended('mcp_log_gym_workout:' || p_uid, 0));
  perform private.lock_change_requests(p_uid);
  select c.* into v_request from public.change_requests c where c.id = p_id and c.user_id = p_uid;
  perform private.lock_change_item(v_request);
  select c.* into v_request
    from public.change_requests c
   where c.id = p_id and c.user_id = p_uid and c.status = 'waiting'
     for update;
  if not found then
    return 'not_found';
  end if;
  if private.change_request_expires_at(v_request) <= now() then
    return 'expired';
  end if;
  -- Every way out below is the runner's answer, so one write covers them all.
  update public.change_requests c set answered_in = v_answered_in where c.id = p_id;
  if not p_approve then
    perform private.close_change_request(p_id, 'refused');
    return 'refused';
  end if;
  if not private.change_request_app_may(v_request.client_id) then
    perform private.close_change_request(p_id, 'refused');
    return 'not_found';
  end if;
  if v_request.fingerprint is distinct from private.change_item_fingerprint(v_request) then
    perform private.close_change_request(p_id, 'stale');
    return 'stale';
  end if;

  if v_request.action = 'end' then
    if not private.apply_plan_end(v_request) then
      perform private.close_change_request(p_id, 'stale');
      return 'stale';
    end if;
    -- Nothing undoes it, so nothing of the request is kept to undo it with.
    perform private.close_change_request(p_id, 'applied');
    return 'applied';
  end if;

  if v_request.action = 'delete' then
    perform private.require_recently_deleted();
    if v_request.item_kind = 'run' and not private.recently_deleted_runs_enabled() then
      raise exception 'recently deleted is not switched on for runs' using errcode = 'feature_not_supported';
    end if;
    -- First, because the item's deletion drops the requests still waiting on it.
    update public.change_requests c set status = 'applied', answered_at = now() where c.id = p_id;
    if private.put_in_trash(p_uid, v_request.item_kind, v_request.item_id) is null then
      raise exception 'answer_change_request: % was not put in the trash', v_request.item_id;
    end if;
    return 'applied';
  end if;

  v_original := private.apply_change_edit(v_request);
  if v_original is null then
    perform private.close_change_request(p_id, 'stale');
    return 'stale';
  end if;
  update public.change_requests c
     set status = 'applied', answered_at = now(), original = v_original,
         applied_fingerprint = private.change_item_fingerprint(v_request)
   where c.id = p_id;
  return 'applied';
end;
$$;

revoke execute on function private.answer_change_request_as(uuid, uuid, boolean) from public, anon, authenticated, service_role;

-- From 20280430100000, plus an end: nothing undoes one, and it is answered
-- before the fingerprint is read, so the request is not relabelled 'stale'.
create or replace function public.undo_change_request(p_id uuid)
returns text
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.change_request_caller('undo_change_request');
  v_request public.change_requests;
begin
  -- mcp_log_gym_workout's own lock, taken first as it takes it, so an app cannot
  -- log a workout between the check for an overlap and the change.
  perform pg_advisory_xact_lock(hashtextextended('mcp_log_gym_workout:' || v_uid, 0));
  perform private.lock_change_requests(v_uid);
  select c.* into v_request from public.change_requests c where c.id = p_id and c.user_id = v_uid;
  perform private.lock_change_item(v_request);
  select c.* into v_request
    from public.change_requests c
   where c.id = p_id and c.user_id = v_uid and c.status = 'applied';
  if not found or v_request.action = 'end' then
    return 'not_found';
  end if;
  if private.change_request_expires_at(v_request) <= now() then
    return 'expired';
  end if;

  -- The restore drops the request itself, through the trigger on deleted_items.
  if v_request.action = 'delete' then
    return case public.restore_deleted_item(v_request.item_kind, v_request.item_id)
             when 'conflict' then 'stale'
             when 'not_found' then 'not_found'
             else 'undone' end;
  end if;

  if v_request.applied_fingerprint is distinct from private.change_item_fingerprint(v_request) then
    perform private.close_change_request(p_id, 'stale');
    return 'stale';
  end if;
  if not private.undo_change_edit(v_request) then
    return 'stale';
  end if;
  perform private.close_change_request(p_id, 'undone');
  return 'undone';
end;
$$;

revoke execute on function public.undo_change_request(uuid) from public, anon;
grant execute on function public.undo_change_request(uuid) to authenticated;

-- ─────────────────────────── The question in the chat ───────────────────────────

create or replace function private.mcp_chat_question_kinds()
returns text[]
language sql
immutable
set search_path = ''
as $$
  select array['food', 'gym_workout', 'gym_routine', 'saved_meal', 'recipe', 'water_day', 'run', 'setting', 'training_plan'];
$$;

revoke execute on function private.mcp_chat_question_kinds() from public, anon, authenticated;

-- From 20280730100000, plus a training plan: asked about only while the app's
-- reads give it the plan and the plan is still one that can be ended.
create or replace function private.mcp_change_question_row(p_request public.change_requests)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_kind constant text := p_request.item_kind;
  v_uid constant uuid := p_request.user_id;
  v_before jsonb := coalesce(p_request.before, '{}'::jsonb);
  v_after jsonb := coalesce(p_request.after, '{}'::jsonb);
  v_name text := p_request.item_name;
  v_name_held boolean := false;
  v_session boolean := false;
  -- Whether the app's reads give it this item's own words at all.
  v_words boolean := true;
  v_field text;
begin
  if p_request.id is null or v_uid is distinct from auth.uid()
     or not (v_kind = any (private.mcp_chat_question_kinds())) then
    return null;
  end if;

  if v_kind = 'food' then
    if not private.health_data_consented(v_uid) then
      return null;
    end if;
    return jsonb_build_object(
      'item_kind', v_kind, 'action', p_request.action, 'item_name', v_name, 'item_name_held_back', false,
      'item_date', p_request.item_date, 'before', v_before, 'after', v_after,
      'time_zone', (select s.prefs ->> 'time_zone' from public.user_settings s where s.user_id = v_uid));
  elsif v_kind = 'gym_workout' then
    select g.metadata ? 'session_plan_id' into v_session
      from public.gym_workouts g
     where g.id = p_request.item_id and g.user_id = v_uid;
    if not found or not private.mcp_page_lists(case when v_session then 'sessions' else 'gym' end) then
      return null;
    end if;
  elsif v_kind = 'gym_routine' then
    if not private.mcp_page_lists('gym') then
      return null;
    end if;
  elsif v_kind in ('saved_meal', 'recipe') then
    if not (private.mcp_saved_meals_enabled() and private.mcp_page_lists('saved_meals')
            and private.health_data_consented(v_uid)) then
      return null;
    end if;
  elsif v_kind = 'water_day' then
    if not (private.mcp_food_log_enabled() and private.mcp_page_lists('food')
            and private.health_data_consented(v_uid)) then
      return null;
    end if;
  elsif v_kind = 'setting' then
    if not (private.mcp_settings_enabled() and private.mcp_page_lists('settings')) then
      return null;
    end if;
  elsif v_kind = 'run' then
    if not exists (select 1 from public.runs r
                    where r.id = p_request.item_id and r.user_id = v_uid
                      and not private.mcp_source_hidden(r.source)) then
      return null;
    end if;
    v_words := private.mcp_run_notes_enabled() and private.mcp_page_lists('run_notes')
               and private.mcp_run_notes_allowed();
  elsif v_kind = 'training_plan' then
    if p_request.action <> 'end' or not private.mcp_page_lists('plan')
       or (v_after ->> 'status') is null or (v_after ->> 'status') not in ('completed', 'abandoned')
       or not exists (select 1 from public.training_plans p
                       where p.id = p_request.item_id and p.user_id = v_uid and not p.is_template
                         and p.status in ('active', 'paused')) then
      return null;
    end if;
  else
    return null;
  end if;

  if p_request.action = 'delete' then
    v_before := '{}'::jsonb;
    v_after := '{}'::jsonb;
  end if;

  -- A list or a nested value (a workout's sets, a routine's exercises, a
  -- saved meal's foods) could only be summarised here, and a summary is not
  -- what the runner would be approving. One serving's four amounts are the
  -- one nested value said in full.
  if exists (select 1 from jsonb_each(v_before) b
              where jsonb_typeof(b.value) = 'array'
                 or (jsonb_typeof(b.value) = 'object' and not (b.key = 'per_serving' and v_kind in ('saved_meal', 'recipe'))))
     or exists (select 1 from jsonb_each(v_after) a
              where jsonb_typeof(a.value) = 'array'
                 or (jsonb_typeof(a.value) = 'object' and not (a.key = 'per_serving' and v_kind in ('saved_meal', 'recipe')))) then
    return null;
  end if;

  foreach v_field in array array['title', 'notes', 'name'] loop
    if v_before ? v_field
       and (not v_words or (v_session and v_field = 'notes')
            or coalesce(private.mcp_mentions_heart_rate(v_before ->> v_field), false)) then
      v_before := v_before || jsonb_build_object(v_field, jsonb_build_object('held_back', true));
    end if;
    -- New words the question could not show are not approved unseen. A null
    -- here is the app's own request to clear the field, and stays.
    if jsonb_typeof(v_after -> v_field) = 'string'
       and (not v_words or coalesce(private.mcp_mentions_heart_rate(v_after ->> v_field), false)) then
      return null;
    end if;
  end loop;
  -- Held back whether or not there is a name, so that its absence says nothing.
  v_name_held := not v_words or coalesce(private.mcp_mentions_heart_rate(v_name), false);
  if v_name_held then
    v_name := null;
  end if;

  -- The runner must be able to tell which item a yes changes or deletes: by
  -- its name, or by its date and time. A day's water and a setting are named
  -- by the day and the setting themselves. A plan has no time of its own, so
  -- one whose name is held back is never asked about here.
  if v_name is null and p_request.item_date is null and v_kind not in ('water_day', 'setting') then
    return null;
  end if;

  return jsonb_build_object(
    'item_kind', v_kind, 'action', p_request.action, 'item_name', v_name, 'item_name_held_back', v_name_held,
    'item_date', p_request.item_date, 'before', v_before, 'after', v_after,
    'time_zone', (select s.prefs ->> 'time_zone' from public.user_settings s where s.user_id = v_uid));
end;
$$;

comment on function private.mcp_change_question_row(public.change_requests) is
  'What Threkir''s question in the chat may show of a stored request: only what the calling app''s own reads give it. '
  'Null when the app could not read the item, when new words it asks for would be held back, when the change holds '
  'a list or nested value that could only be summarised, or when neither a shown name nor a date identifies the '
  'item; the words a field holds now are replaced by {"held_back": true} when its reads hold them back '
  '(decisions § 3575, § 3579).';

revoke execute on function private.mcp_change_question_row(public.change_requests) from public, anon, authenticated, service_role;

-- ─────────────────────────── Asking ───────────────────────────

create or replace function public.mcp_request_plan_end(p_plan_id uuid, p_end_as text, p_request_id text)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.mcp_own_data_write_gate();
  v_request public.change_requests;
  v_plan public.training_plans%rowtype;
  v_id uuid;
begin
  perform private.mcp_plan_upkeep_gate();
  perform private.mcp_require_level('edit');
  if p_end_as is null or p_end_as not in ('completed', 'abandoned') then
    raise exception 'end_as must be completed or abandoned.' using errcode = 'MCPV1';
  end if;
  v_request.request_id := p_request_id;
  v_request.payload_hash := encode(sha256(convert_to('plan end' || coalesce(p_plan_id::text, '') || p_end_as, 'UTF8')), 'hex');
  v_id := private.find_change_request(v_uid, v_request.request_id, v_request.payload_hash);
  if v_id is not null then
    return private.change_request_reply(v_id, true);
  end if;

  v_plan := private.mcp_upkeep_plan(v_uid, p_plan_id);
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

  v_request.user_id := v_uid;
  v_request.item_kind := 'training_plan';
  v_request.item_id := v_plan.id;
  v_request.item_name := left(nullif(btrim(v_plan.name), ''), 120);
  v_request.action := 'end';
  v_request.before := jsonb_build_object('status', v_plan.status, 'start_date', v_plan.start_date, 'end_date', v_plan.end_date);
  v_request.after := jsonb_build_object('status', p_end_as);
  v_request.fingerprint := private.change_item_fingerprint(v_request);
  return private.store_change_request(v_request);
end;
$$;

comment on function public.mcp_request_plan_end(uuid, text, text) is
  'A connected app asks to end the runner''s active or paused plan as completed or abandoned. Stores a request and '
  'changes nothing else: only the runner''s own answer ends the plan, and nothing undoes that (decisions § 3579).';

revoke execute on function public.mcp_request_plan_end(uuid, text, text) from public, anon, authenticated;
grant execute on function public.mcp_request_plan_end(uuid, text, text) to mcp_connector, service_role;
