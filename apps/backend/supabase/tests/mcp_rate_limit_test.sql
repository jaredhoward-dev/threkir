-- Pins migration 20280220120000 (decisions § 3043): the Claude connector's
-- per-user ceiling on tool calls, spent as the token's user through
-- public.mcp_spend_tool_call().
--
--   1. 30 calls a minute run, the 31st is refused with a wait inside the
--      minute, and a refused call spends nothing in either window.
--   2. Another user's buckets are their own.
--   3. A new window starts a new count.
--   4. The day cap refuses even with the minute fresh, without spending it.
--   5. No live grant session, or no user, is refused (42501).
--   6. Only mcp_connector and service_role may call it.

begin;
select plan(15);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values
  ('3d000000-0000-4000-8000-0000000000a1', 'authenticated', 'authenticated', 'a@mcprl.local', '', now(), now()),
  ('3d000000-0000-4000-8000-0000000000b2', 'authenticated', 'authenticated', 'b@mcprl.local', '', now(), now());

select tests.confirm_consent();

insert into auth.sessions (id, user_id, created_at, updated_at)
values
  ('3d000000-0000-4000-8000-00000000005a', '3d000000-0000-4000-8000-0000000000a1', now(), now()),
  ('3d000000-0000-4000-8000-00000000005b', '3d000000-0000-4000-8000-0000000000b2', now(), now());

-- ── 1. The minute ──
-- pgTAP lives in `extensions`, which the role is (rightly) not granted;
-- this grant lasts only for the test's own transaction.
grant usage on schema extensions to mcp_connector;

set local role mcp_connector;
set local "request.jwt.claims" = '{"sub":"3d000000-0000-4000-8000-0000000000a1","role":"mcp_connector","session_id":"3d000000-0000-4000-8000-00000000005a","client_id":"c1"}';

-- A loop of separate calls: a set-returning call inside one query is planned
-- once, so it would spend one slot, not thirty.
select lives_ok(
  $$ do $d$
     begin
       for i in 1..30 loop
         if not (select allowed from mcp_spend_tool_call()) then
           raise exception 'call % of 30 was refused', i;
         end if;
       end loop;
     end
     $d$ $$,
  '30 calls in a minute all run');

select results_eq(
  $$ select allowed, retry_after_seconds between 1 and 60 from mcp_spend_tool_call() $$,
  $$ values (false, true) $$,
  'the 31st call in the minute is refused with a wait inside the minute');

reset role;
select is(
  (select r.count from rate_limits r
    where user_id = '3d000000-0000-4000-8000-0000000000a1' and bucket = 'mcp_tool_call_burst'),
  30,
  'the refused call spent nothing in the minute');
select is(
  (select r.count from rate_limits r
    where user_id = '3d000000-0000-4000-8000-0000000000a1' and bucket = 'mcp_tool_call_day'),
  30,
  'the refused call spent nothing in the day either');

-- ── 2. Another user ──
set local role mcp_connector;
set local "request.jwt.claims" = '{"sub":"3d000000-0000-4000-8000-0000000000b2","role":"mcp_connector","session_id":"3d000000-0000-4000-8000-00000000005b","client_id":"c1"}';
select is((select allowed from mcp_spend_tool_call()), true, 'another user is unaffected by A''s spent minute');

reset role;
select is(
  (select sum(r.count)::int from rate_limits r where user_id = '3d000000-0000-4000-8000-0000000000b2'),
  2,
  'B''s call counted once in each of B''s own buckets');

-- ── 3. A new window ──
-- now() is fixed inside the transaction, so the spent minute is moved into
-- the past instead of waiting for the clock.
update rate_limits set window_start = window_start - interval '60 seconds'
 where user_id = '3d000000-0000-4000-8000-0000000000a1' and bucket = 'mcp_tool_call_burst';

set local role mcp_connector;
set local "request.jwt.claims" = '{"sub":"3d000000-0000-4000-8000-0000000000a1","role":"mcp_connector","session_id":"3d000000-0000-4000-8000-00000000005a","client_id":"c1"}';
select is((select allowed from mcp_spend_tool_call()), true, 'a new minute starts a new count');

-- ── 4. The day ──
reset role;
update rate_limits set count = 1000
 where user_id = '3d000000-0000-4000-8000-0000000000a1' and bucket = 'mcp_tool_call_day';

set local role mcp_connector;
select results_eq(
  $$ select allowed, retry_after_seconds between 1 and 86400 from mcp_spend_tool_call() $$,
  $$ values (false, true) $$,
  'past 1000 calls in the day the call is refused, with the minute still fresh');

reset role;
select is(
  (select r.count from rate_limits r
    where user_id = '3d000000-0000-4000-8000-0000000000a1' and bucket = 'mcp_tool_call_burst'
      and window_start > now() - interval '60 seconds'),
  1,
  'a day refusal spends nothing in the minute');

-- ── 5. No live session, no user ──
delete from auth.sessions where id = '3d000000-0000-4000-8000-00000000005a';
set local role mcp_connector;
select throws_ok(
  $$ select * from mcp_spend_tool_call() $$,
  '42501', null,
  'a revoked grant (session row gone) is refused');

set local "request.jwt.claims" = '{"sub":"3d000000-0000-4000-8000-0000000000b2","role":"mcp_connector","client_id":"c1"}';
select throws_ok(
  $$ select * from mcp_spend_tool_call() $$,
  '42501', null,
  'a token without session_id is refused');

set local "request.jwt.claims" = '{"role":"mcp_connector"}';
select throws_ok(
  $$ select * from mcp_spend_tool_call() $$,
  '42501', null,
  'a token without a user is refused');

-- ── 6. Who may call it ──
reset role;
select ok(
  has_function_privilege('mcp_connector', 'public.mcp_spend_tool_call()', 'execute')
  and has_function_privilege('service_role', 'public.mcp_spend_tool_call()', 'execute'),
  'mcp_connector and service_role may execute it');
select ok(
  not has_function_privilege('authenticated', 'public.mcp_spend_tool_call()', 'execute')
  and not has_function_privilege('anon', 'public.mcp_spend_tool_call()', 'execute'),
  'authenticated and anon may not execute it');

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"3d000000-0000-4000-8000-0000000000b2","role":"authenticated","session_id":"3d000000-0000-4000-8000-00000000005b"}';
select throws_ok(
  $$ select * from mcp_spend_tool_call() $$,
  '42501', null,
  'a first-party session cannot call it');

reset role;
select * from finish();
rollback;
