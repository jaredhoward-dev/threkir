-- Consent page 5 (issue #1684 P0.1 and P0.6, decisions § 3571).
--
-- The page a runner approves a connected app on now says what the page before
-- it did not: reading run titles and notes is each app's own
-- choice, off until the runner turns it on, and notes can hold health details;
-- logging food, asking to change food the runner logged and saving a body
-- weight are separate statements, as are adding water, logging a saved meal
-- and creating a nutrition plan; and Threkir may show its question about a
-- change inside the chat, where only the runner's own tap counts and the
-- change can still be approved in Threkir.
--
--   * private.mcp_newest_consent_page() answers 5, so the page can record it.
--   * 'chat_question' is first listed on page 5 in
--     private.mcp_first_page_listing. Nothing else moves: every capability
--     keeps the page that first listed it, so an app approved on page 4 keeps
--     all that page 4 listed, run titles and notes included, and is refused
--     nothing it had.
--   * private.mcp_chat_question_enabled() asks the page as well as the
--     `mcp_chat_question` switch. For an app approved on an older page
--     public.mcp_change_question answers null and
--     public.mcp_answer_change_request refuses, so its requests wait under
--     "Waiting for you" in Threkir as they did, until the runner connects the
--     app again and chooses Allow on page 5.
--
-- Replaced, each from its latest definition: private.mcp_newest_consent_page
-- (20280625100000), private.mcp_first_page_listing (20280727100000) and
-- private.mcp_chat_question_enabled (20280728200000).
--
-- No switch is turned on here.
--
-- Lock: functions only (docs/backend/migration_locks.md).

set local lock_timeout = '5s';

-- CONSENT_PAGE_VERSION in apps/web/src/lib/oauth/consent.ts; consent.test.ts
-- fails when the two differ.
create or replace function private.mcp_newest_consent_page()
returns integer
language sql
immutable
set search_path = ''
as $$
  select 5;
$$;

-- From 20280727100000, plus chat_question. Page 5 is the first whose text says
-- Threkir may ask about a change inside the chat.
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
    when 'run_notes' then 4
    when 'chat_question' then 5
  end;
$$;

-- From 20280728200000, plus the page.
create or replace function private.mcp_chat_question_enabled()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select private.feature_flag_on_for('mcp_chat_question', auth.uid())
     and private.mcp_page_lists('chat_question');
$$;

revoke execute on function private.mcp_chat_question_enabled() from public, anon, authenticated;
grant execute on function private.mcp_chat_question_enabled() to service_role;
