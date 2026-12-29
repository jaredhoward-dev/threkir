-- The chat question for every kind of request a connected app can file
-- (issue #1684 P3.3, decisions § 3575).
--
-- Until now the question, its answer and the status read covered food log
-- entries only. They now cover the other kinds public.change_requests holds:
-- a gym workout (a follow-along session is one), a gym routine, a saved meal,
-- a recipe, a day's water total, a run and a display setting.
--
--   * private.mcp_chat_question_kinds() is the one list. The connector's
--     QUESTION_KINDS holds the same kinds and a test fails when they differ.
--   * private.mcp_change_question_row(request) is what the question may show.
--     The question passes through the app that asked, so the row holds only
--     what that app's own reads give it, decided here from the checks those
--     reads make:
--       - null when the app could not read the item at all: the consent page
--         it was approved on does not list the read, the read's switch is
--         off, health-data consent is withdrawn (food, saved meals, recipes,
--         water), or the run is gone or from a source connected apps never see;
--       - words the app's reads hold back are every title and note of a run
--         unless the runner allowed this app to read them
--         (private.mcp_run_notes_allowed, with `mcp_run_notes` on and the page
--         listing it), any text that mentions heart rate, and the notes of a
--         follow-along session, which no read returns;
--       - null when a new title, note or name the request asks for would be
--         held back: the runner would be approving words the question cannot
--         show, so nothing is asked and the request waits in Threkir, where
--         they see all of it;
--       - the words a field holds now, when held back, are replaced by
--         {"held_back": true}, and the item's own name the same way:
--         `item_name` null and `item_name_held_back` true. Neither is what
--         the runner is asked to approve;
--       - null when the change holds a list or a nested value (a workout's
--         sets, a routine's exercises, a saved meal's foods): the question
--         could only count them, and a count is not what the runner would be
--         approving. One serving's four amounts are said in full;
--       - null when nothing identifies the item: its name is held back or it
--         has none, and it has no date (a gym routine, a saved meal, a recipe).
--         That holds for a delete as for an edit;
--       - a delete carries no "before" at all, for any kind but food (whose
--         row is as it was). What goes with a run (photos, comments, kudos) is
--         for the runner's own card.
--   * public.mcp_change_question, public.mcp_answer_change_request and
--     public.mcp_change_request_status take the wider list. An answer in the
--     chat is taken only for a request whose question could be shown; any
--     other waits for the runner's own screen. Food keeps its own gate and its
--     own refusals, word for word. A delete is asked about only while it could
--     be restored (Recently deleted on, and on for runs when it is a run); a
--     yes that arrives after that was switched off answers `delete_off` and
--     deletes nothing.
--
-- All three still need the session, `mcp_own_data_write`, its consent page and
-- the level 'edit', and `mcp_chat_question` on: the question answers null and
-- the other two refuse while it is off.
--
-- Replaced from their latest definitions: public.mcp_change_question
-- (20280729300100), public.mcp_answer_change_request (20280728200000),
-- public.mcp_change_request_status (20280729300000).
--
-- SQLSTATE: MCPF1 switched off, revoked or not allowed.
--
-- Lock: functions only (docs/backend/migration_locks.md).

set local lock_timeout = '5s';

create or replace function private.mcp_chat_question_kinds()
returns text[]
language sql
immutable
set search_path = ''
as $$
  select array['food', 'gym_workout', 'gym_routine', 'saved_meal', 'recipe', 'water_day', 'run', 'setting'];
$$;

revoke execute on function private.mcp_chat_question_kinds() from public, anon, authenticated;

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
  -- by the day and the setting themselves.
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
  '(decisions § 3575).';

revoke execute on function private.mcp_change_question_row(public.change_requests) from public, anon, authenticated, service_role;

create or replace function public.mcp_change_question(p_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.mcp_own_data_write_gate();
  v_request public.change_requests;
begin
  perform private.mcp_require_level('edit');
  if not private.mcp_chat_question_enabled() then
    return null;
  end if;
  select c.* into v_request
    from public.change_requests c
   where c.id = p_id and c.user_id = v_uid and c.client_id = private.request_client_id()
     and c.status = 'waiting' and private.change_request_expires_at(c) > now()
     and c.item_kind = any (private.mcp_chat_question_kinds());
  if not found then
    return null;
  end if;
  if v_request.item_kind = 'food' then
    perform private.mcp_food_request_gate();
  end if;
  -- The question says a deleted item can be restored, so it is asked only
  -- while that is true.
  if v_request.action = 'delete'
     and not (private.recently_deleted_enabled()
              and (v_request.item_kind <> 'run' or private.recently_deleted_runs_enabled())) then
    return null;
  end if;
  return private.mcp_change_question_row(v_request);
end;
$$;

create or replace function public.mcp_answer_change_request(p_id uuid, p_approve boolean)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.mcp_own_data_write_gate();
  v_request public.change_requests;
begin
  -- The level first, as every write the connector can call checks it.
  perform private.mcp_require_level('edit');
  if not private.mcp_chat_question_enabled() then
    raise exception 'Answering a request in the chat is not switched on.' using errcode = 'MCPF1';
  end if;
  select c.* into v_request
    from public.change_requests c
   where c.id = p_id and c.user_id = v_uid and c.client_id = private.request_client_id()
     and c.status = 'waiting' and c.item_kind = any (private.mcp_chat_question_kinds());
  if not found then
    return jsonb_build_object('result', 'not_found');
  end if;
  if v_request.item_kind = 'food' then
    perform private.mcp_food_request_gate();
    if not private.health_data_consented(v_uid) then
      raise exception 'Turn on health data consent in Threkir to let a connected app ask to change food.' using errcode = 'MCPF1';
    end if;
  elsif private.mcp_change_question_row(v_request) is null then
    -- No question could have been shown for it, so no answer is taken here.
    return jsonb_build_object('result', 'not_found');
  end if;
  -- Switched off after the question was asked: said plainly, where the shared
  -- body would raise and leave the request looking as if it still waited.
  if p_approve and v_request.action = 'delete'
     and not (private.recently_deleted_enabled()
              and (v_request.item_kind <> 'run' or private.recently_deleted_runs_enabled())) then
    return jsonb_build_object('result', 'delete_off');
  end if;
  return jsonb_build_object('result', private.answer_change_request_as(v_uid, p_id, p_approve));
end;
$$;

create or replace function public.mcp_change_request_status(p_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.mcp_own_data_write_gate();
begin
  perform private.mcp_require_level('edit');
  if not private.mcp_chat_question_enabled() then
    raise exception 'Answering a request in the chat is not switched on.' using errcode = 'MCPF1';
  end if;
  return (
    select jsonb_build_object(
             'status', case when c.status = 'waiting' and private.change_request_expires_at(c) <= now() then 'expired' else c.status end)
      from public.change_requests c
     where c.id = p_id and c.user_id = v_uid and c.client_id = private.request_client_id()
       and c.item_kind = any (private.mcp_chat_question_kinds()));
end;
$$;

revoke execute on function public.mcp_change_question(uuid) from public, anon, authenticated;
revoke execute on function public.mcp_answer_change_request(uuid, boolean) from public, anon, authenticated;
revoke execute on function public.mcp_change_request_status(uuid) from public, anon, authenticated;
grant execute on function public.mcp_change_question(uuid) to mcp_connector, service_role;
grant execute on function public.mcp_answer_change_request(uuid, boolean) to mcp_connector, service_role;
grant execute on function public.mcp_change_request_status(uuid) to mcp_connector, service_role;
