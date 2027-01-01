-- Pins migration 20280824100000 (issue #1684, decisions § 3755): a switch on
-- for testers can also be on for accounts created from a UTC day.
--
--   1. No day: testers only.
--   2. With a day: testers, and accounts created at or after 00:00 UTC that
--      day, to the second, whatever the session's time zone.
--   3. The connector's own gate and tool list agree, for the caller's account.
--   4. Fail closed: off, an unknown account, a null account.
begin;
select plan(14);

-- A: a tester with an old account. B: created a second before the day.
-- C: created at its first moment. D: a week later.
insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values
  ('3a990000-0000-4000-8000-0000000000a1', 'authenticated', 'authenticated', 'a@newaccounts.local', '', '2026-06-01 00:00:00+00', now()),
  ('3a990000-0000-4000-8000-0000000000b2', 'authenticated', 'authenticated', 'b@newaccounts.local', '', '2027-01-01 23:59:59+00', now()),
  ('3a990000-0000-4000-8000-0000000000c3', 'authenticated', 'authenticated', 'c@newaccounts.local', '', '2027-01-02 00:00:00+00', now()),
  ('3a990000-0000-4000-8000-0000000000d4', 'authenticated', 'authenticated', 'd@newaccounts.local', '', '2027-01-09 12:00:00+00', now());
insert into app_admins (user_id) values ('3a990000-0000-4000-8000-0000000000a1');

create function pg_temp.on_for(p_who text) returns boolean language sql as $$
  select private.feature_flag_on_for('mcp_training_write', ('3a990000-0000-4000-8000-0000000000' || p_who)::uuid);
$$;

select private.apply_feature_flag_state('mcp_training_write', 'testers');
select is(pg_temp.on_for('a1'), true, 'no day: on for a tester');
select is(pg_temp.on_for('d4'), false, 'no day: off for a new account');

select private.apply_feature_flag_state('mcp_training_write', 'testers', '2027-01-02');
select is(pg_temp.on_for('a1'), true, 'a day: still on for a tester with an old account');
select is(pg_temp.on_for('b2'), false, 'a day: off for an account created a second before it');
select is(pg_temp.on_for('c3'), true, 'a day: on for an account created at its first moment');
select is(pg_temp.on_for('d4'), true, 'a day: on for an account created later');
set local time zone 'Pacific/Auckland';
select is(pg_temp.on_for('b2'), false, 'the day is UTC, whatever the session time zone');
select is(pg_temp.on_for('c3'), true, 'and starts at 00:00 UTC');
set local time zone 'UTC';

select is(private.feature_flag_on_for('mcp_training_write', null), false, 'a null account is off');
select is(pg_temp.on_for('ff'), false, 'an account that does not exist is off');

select set_config('request.jwt.claims', '{"sub":"3a990000-0000-4000-8000-0000000000c3","role":"authenticated"}', true);
select is(private.mcp_training_write_enabled(), true, 'the gate is open for the new account');
select is((mcp_tool_flags() ->> 'training_write')::boolean, true, 'and its tools are listed');
select set_config('request.jwt.claims', '{"sub":"3a990000-0000-4000-8000-0000000000b2","role":"authenticated"}', true);
select is(private.mcp_training_write_enabled(), false, 'the gate is shut for the older account');

select private.apply_feature_flag_state('mcp_training_write', 'off');
select is(pg_temp.on_for('d4'), false, 'off is off for a new account too');

select * from finish();
rollback;
