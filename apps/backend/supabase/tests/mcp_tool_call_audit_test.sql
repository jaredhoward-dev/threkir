-- Pins migration 20280222100000 (decisions § 3051): one audit row per Claude
-- connector tool call, written through public.mcp_record_tool_call(), and
-- 20280729100000 / 20280729100100 (decisions § 3565): the 'asked' outcome.
--
--   1. A call records one row: the token's user and client, the tool, the
--      argument names sorted and deduplicated, a name that could carry a
--      value dropped, the outcome.
--   2. Two limiter refusals inside a minute keep one row.
--   3. The owner reads their rows; another user reads none; the connector
--      role cannot read the table at all.
--   4. Nobody writes directly: authenticated and mcp_connector inserts are
--      refused.
--   5. No live session, or no client_id, is refused (42501); an unknown
--      outcome is refused by the CHECK (23514).
--   6. Only mcp_connector and service_role may call the writer; only
--      service_role the purge.
--   7. The purge deletes rows past 90 days and keeps the rest.
--   8. A call that asked is recorded as 'asked', every time (it spent a call,
--      so it has no once-a-minute rule), and the widened CHECK is validated.

begin;
select plan(25);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values
  ('3e000000-0000-4000-8000-0000000000a1', 'authenticated', 'authenticated', 'a@mcpaudit.local', '', now(), now()),
  ('3e000000-0000-4000-8000-0000000000b2', 'authenticated', 'authenticated', 'b@mcpaudit.local', '', now(), now());

select tests.confirm_consent();

insert into auth.sessions (id, user_id, created_at, updated_at)
values
  ('3e000000-0000-4000-8000-00000000005a', '3e000000-0000-4000-8000-0000000000a1', now(), now()),
  ('3e000000-0000-4000-8000-00000000005b', '3e000000-0000-4000-8000-0000000000b2', now(), now());

-- pgTAP lives in `extensions`, which the role is (rightly) not granted;
-- this grant lasts only for the test's own transaction.
grant usage on schema extensions to mcp_connector;

-- ── 1. A call records one row, names only ──
set local role mcp_connector;
set local "request.jwt.claims" = '{"sub":"3e000000-0000-4000-8000-0000000000a1","role":"mcp_connector","session_id":"3e000000-0000-4000-8000-00000000005a","client_id":"claude-a"}';

select lives_ok(
  $$ select mcp_record_tool_call('list_food_log', array['to', 'from', 'to', 'Oats 300 kcal', 'runner@example.com'], 'ok') $$,
  'the connector records a call');

reset role;
select results_eq(
  $$ select user_id, client_id, tool, arg_keys, outcome from mcp_tool_calls
      where user_id = '3e000000-0000-4000-8000-0000000000a1' $$,
  $$ values ('3e000000-0000-4000-8000-0000000000a1'::uuid, 'claude-a', 'list_food_log', array['from', 'to'], 'ok') $$,
  'one row: the token''s user and client, the tool, the argument names sorted, nothing that could be a value');

-- ── 2. Limiter refusals are kept once a minute ──
set local role mcp_connector;
select lives_ok(
  $$ do $d$
     begin
       perform mcp_record_tool_call('list_recent_runs', '{}', 'rate_limited');
       perform mcp_record_tool_call('list_recent_runs', '{}', 'rate_limited');
       perform mcp_record_tool_call('get_weekly_totals', array['weeks'], 'rate_limited');
     end
     $d$ $$,
  'three refusals inside a minute are accepted');
reset role;
select is(
  (select count(*)::int from mcp_tool_calls
    where user_id = '3e000000-0000-4000-8000-0000000000a1' and outcome = 'rate_limited'),
  1,
  'three rate_limited calls inside a minute keep one row');

-- B's own row, for the isolation checks below.
set local role mcp_connector;
set local "request.jwt.claims" = '{"sub":"3e000000-0000-4000-8000-0000000000b2","role":"mcp_connector","session_id":"3e000000-0000-4000-8000-00000000005b","client_id":"claude-b"}';
select lives_ok(
  $$ select mcp_record_tool_call('log_food', array['entries', 'request_id'], 'refused') $$,
  'another user''s call is recorded');

-- ── 3. Who reads ──
set local role mcp_connector;
select throws_ok(
  $$ select count(*) from mcp_tool_calls $$,
  '42501', null,
  'the connector role cannot read the table');
select ok(
  not has_any_column_privilege('mcp_connector', 'public.mcp_tool_calls', 'select'),
  'mcp_connector holds no SELECT on any column of it');

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"3e000000-0000-4000-8000-0000000000a1","role":"authenticated"}';
select is(
  (select count(*)::int from mcp_tool_calls),
  2,
  'the owner reads their own rows');
select is(
  (select count(*)::int from mcp_tool_calls where user_id = '3e000000-0000-4000-8000-0000000000b2'),
  0,
  'the owner reads none of another user''s rows');

set local "request.jwt.claims" = '{"sub":"3e000000-0000-4000-8000-0000000000b2","role":"authenticated"}';
select is(
  (select array_agg(tool) from mcp_tool_calls),
  array['log_food'],
  'another user reads only their own row');

set local role anon;
set local "request.jwt.claims" = '{"role":"anon"}';
select throws_ok(
  $$ select count(*) from mcp_tool_calls $$,
  '42501', null,
  'anon cannot read the table');

-- ── 4. Nobody writes directly ──
set local role authenticated;
set local "request.jwt.claims" = '{"sub":"3e000000-0000-4000-8000-0000000000a1","role":"authenticated"}';
select throws_ok(
  $$ insert into mcp_tool_calls (user_id, client_id, tool, outcome)
     values ('3e000000-0000-4000-8000-0000000000a1', 'x', 'list_recent_runs', 'ok') $$,
  '42501', null,
  'a signed-in account cannot insert a row');
select throws_ok(
  $$ delete from mcp_tool_calls $$,
  '42501', null,
  'a signed-in account cannot delete rows');

set local role mcp_connector;
set local "request.jwt.claims" = '{"sub":"3e000000-0000-4000-8000-0000000000a1","role":"mcp_connector","session_id":"3e000000-0000-4000-8000-00000000005a","client_id":"claude-a"}';
select throws_ok(
  $$ insert into mcp_tool_calls (user_id, client_id, tool, outcome)
     values ('3e000000-0000-4000-8000-0000000000a1', 'x', 'list_recent_runs', 'ok') $$,
  '42501', null,
  'the connector role cannot insert a row');

-- ── 5. Refusals ──
select throws_ok(
  $$ select mcp_record_tool_call('list_recent_runs', '{}', 'maybe') $$,
  '23514', null,
  'an outcome outside the vocabulary is refused');

-- ── 8. A call that asked ──
select lives_ok(
  $$ do $d$
     begin
       perform mcp_record_tool_call('request_food_entry_edit', array['request_id', 'entry_id'], 'asked');
       perform mcp_record_tool_call('request_food_entry_edit', array['request_id', 'entry_id'], 'asked');
     end
     $d$ $$,
  'a call whose reply was Threkir''s question is recorded as asked');
reset role;
select is(
  (select count(*)::int from mcp_tool_calls
    where user_id = '3e000000-0000-4000-8000-0000000000a1' and outcome = 'asked'
      and tool = 'request_food_entry_edit' and arg_keys = array['entry_id', 'request_id']),
  2,
  'two asked calls inside a minute keep two rows');
select ok(
  (select c.convalidated from pg_catalog.pg_constraint c
    where c.conrelid = 'public.mcp_tool_calls'::regclass and c.conname = 'mcp_tool_calls_outcome_check'),
  'the widened outcome CHECK is validated');
set local role mcp_connector;

set local "request.jwt.claims" = '{"sub":"3e000000-0000-4000-8000-0000000000a1","role":"mcp_connector","session_id":"3e000000-0000-4000-8000-00000000005a"}';
select throws_ok(
  $$ select mcp_record_tool_call('list_recent_runs', '{}', 'ok') $$,
  '42501', null,
  'a token without client_id is refused');

reset role;
delete from auth.sessions where id = '3e000000-0000-4000-8000-00000000005a';
set local role mcp_connector;
set local "request.jwt.claims" = '{"sub":"3e000000-0000-4000-8000-0000000000a1","role":"mcp_connector","session_id":"3e000000-0000-4000-8000-00000000005a","client_id":"claude-a"}';
select throws_ok(
  $$ select mcp_record_tool_call('list_recent_runs', '{}', 'ok') $$,
  '42501', null,
  'a revoked grant (session row gone) is refused');

-- ── 6. Who may call what ──
reset role;
select is(
  array(select r from unnest(array['anon', 'authenticated', 'mcp_connector', 'service_role']) r
         where has_function_privilege(r, 'public.mcp_record_tool_call(text, text[], text)', 'execute')
         order by r),
  array['mcp_connector', 'service_role'],
  'mcp_record_tool_call is callable by mcp_connector and service_role only');
select is(
  array(select r from unnest(array['anon', 'authenticated', 'mcp_connector', 'service_role']) r
         where has_function_privilege(r, 'public.purge_stale_mcp_tool_calls()', 'execute')
         order by r),
  array['service_role'],
  'purge_stale_mcp_tool_calls is callable by service_role only');

-- ── 7. Retention ──
insert into mcp_tool_calls (user_id, client_id, tool, outcome, created_at)
values
  ('3e000000-0000-4000-8000-0000000000a1', 'claude-a', 'list_recent_runs', 'ok', now() - interval '91 days'),
  ('3e000000-0000-4000-8000-0000000000a1', 'claude-a', 'get_weekly_totals', 'ok', now() - interval '89 days');

select is(public.purge_stale_mcp_tool_calls(), 1, 'the purge deletes the one row past 90 days');
select is(
  (select count(*)::int from mcp_tool_calls
    where user_id = '3e000000-0000-4000-8000-0000000000a1' and created_at < now() - interval '90 days'),
  0,
  'no row older than 90 days is left');
select is(
  (select count(*)::int from mcp_tool_calls where user_id in (
     '3e000000-0000-4000-8000-0000000000a1', '3e000000-0000-4000-8000-0000000000b2')),
  6,
  'the rows inside 90 days stay');

select * from finish();
rollback;
