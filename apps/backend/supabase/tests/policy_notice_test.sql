-- The policy change notice (migrations 20280422120000 - 20280422120200, issue
-- #1684 P0.2, decisions § 3204):
--
--   * nothing goes out until an operator tests and then starts it;
--   * a test reaches one account, and start refuses before a test email went;
--   * each account gets one inbox row and one email, however often the tick,
--     the job or the operator repeats, and a stopped send resumes;
--   * who cannot be mailed is counted, a marketing opt-out does not count;
--   * the send date is the later of the last inbox row and the last email, set
--     only once every account has been dealt with;
--   * starting needs the day new accounts are left out from, or a plain choice
--     to leave nobody out, and neither changes afterwards (decisions § 3757);
--   * an account created from 00:00 UTC that day gets neither the inbox row nor
--     the email, and the totals say so;
--   * no client role can read it or run it.

begin;

select plan(77);

-- West of UTC, where midnight comes hours later: only the UTC day may count.
set local timezone = 'America/Los_Angeles';

insert into auth.users (id, email, encrypted_password, email_confirmed_at, created_at, instance_id, aud, role)
select ('a0710000-0000-4000-8000-00000000000' || v.n)::uuid, v.email, '', v.confirmed, now() - interval '10 days',
       '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated'
  from (values
    ('1', 'notice-tester@example.com', now()),
    ('2', 'notice-plain@example.com', now()),
    ('3', 'notice-unverified@example.com', null::timestamptz),
    ('4', null, null),
    ('5', 'notice-bounced@example.com', now()),
    ('6', 'notice-optout@example.com', now()),
    ('7', 'notice-refused@example.com', now()),
    ('8', 'notice-lost@example.com', now())
  ) as v (n, email, confirmed);

create temporary table cutoff as
  select (now() at time zone 'UTC')::date - 5 as day;
update private.feature_flags set new_accounts_from = null;
update private.feature_flags set enabled = false, testers = true, new_accounts_from = (select day from cutoff)
 where name = 'mcp_training_write';
-- An earlier day on a switch the notice is not about changes nothing.
update private.feature_flags set enabled = false, testers = true, new_accounts_from = (select day - 30 from cutoff)
 where name = 'saved_place';
insert into auth.users (id, email, encrypted_password, email_confirmed_at, created_at, instance_id, aud, role)
select ('a0710000-0000-4000-8000-00000000000' || v.n)::uuid, v.email, '', now(),
       (c.day::timestamp at time zone 'UTC') + v.after_midnight,
       '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated'
  from cutoff c, (values
    ('a', 'notice-day-before@example.com', interval '-1 microsecond'),
    ('b', 'notice-midnight@example.com', interval '0'),
    ('c', 'notice-that-day@example.com', interval '12 hours')
  ) as v (n, email, after_midnight);

insert into public.email_suppressions (email, reason) values
  ('notice-bounced@example.com', 'bounce'),
  ('notice-optout@example.com', 'unsubscribe');
insert into public.user_settings (user_id, prefs) values
  ('a0710000-0000-4000-8000-000000000006',
   '{"email_notifications": "off", "locale": "fr"}')
on conflict (user_id) do update set prefs = excluded.prefs;

create function pg_temp.acct(p_n text) returns uuid language sql immutable as
  $$ select ('a0710000-0000-4000-8000-00000000000' || p_n)::uuid $$;
create function pg_temp.status(p_n text) returns text language sql stable as
  $$ select d.email_status from private.policy_notice_deliveries d
      where d.notice_key = 'connector_changes' and d.user_id = pg_temp.acct(p_n) $$;
create function pg_temp.inbox(p_n text) returns integer language sql stable as
  $$ select count(*)::int from public.notifications n
      where n.kind = 'policy_notice' and n.user_id = pg_temp.acct(p_n) $$;
create function pg_temp.mail_jobs(p_n text) returns integer language sql stable as
  $$ select count(*)::int from public.jobs j
      where j.kind = 'lifecycle_email' and j.payload ->> 'template' = 'policy_notice'
        and j.payload ->> 'user_id' = pg_temp.acct(p_n)::text $$;
create function pg_temp.info(p_field text) returns text language sql stable as
  $$ select private.policy_notice_status('connector_changes') ->> p_field $$;
create function pg_temp.tally(p_field text) returns integer language sql stable as
  $$ select (private.policy_notice_status('connector_changes') -> 'counts' ->> p_field)::int $$;
-- Ends every notice job and ages the waiting rows, as time would.
create function pg_temp.jobs_end() returns void language sql as $$
  update public.jobs set status = 'done'
   where kind = 'lifecycle_email' and payload ->> 'template' = 'policy_notice';
  update private.policy_notice_deliveries set email_updated_at = email_updated_at - interval '2 hours'
   where email_status in ('queued', 'sending');
$$;

-- ── nothing without an operator ─────────────────────────────────────────────

select is(pg_temp.info('state'), 'not_started', 'the notice is registered and not started');
select private.advance_policy_notices();
select is((select count(*)::int from private.policy_notice_deliveries), 0, 'the tick sends nothing by itself');
select is(pg_temp.info('sent_on'), null, 'and there is no send date');
select throws_ok(
  $$ select private.start_policy_notice('connector_changes', 'https://github.com/jaredhoward-dev/threkir/issues/1684', (select day from cutoff)) $$,
  '55000', null, 'a notice nobody tested does not start');
select throws_ok(
  $$ select private.send_policy_notice_test('no_such_notice', pg_temp.acct('1')) $$,
  '22023', null, 'an unknown notice is refused by name');

-- ── one test account ────────────────────────────────────────────────────────

delete from public.app_admins;
select throws_ok(
  $$ select private.send_policy_notice_test('connector_changes') $$,
  '22023', null, 'with no admin a test has to name its account');
insert into public.app_admins (user_id) values (pg_temp.acct('1')), (pg_temp.acct('2'));
select throws_ok(
  $$ select private.send_policy_notice_test('connector_changes') $$,
  '22023', null, 'and with two it does not guess');
delete from public.app_admins where user_id = pg_temp.acct('2');

select private.send_policy_notice_test('connector_changes');
select private.send_policy_notice_test('connector_changes');
select private.advance_policy_notices();
select is(
  (select array_agg(user_id) from private.policy_notice_deliveries),
  array[pg_temp.acct('1')], 'a test reaches the one admin account and nobody else, even repeated');
select is(pg_temp.inbox('1'), 1, 'with one inbox row');
select is(pg_temp.mail_jobs('1'), 1, 'and one email job');
select is(pg_temp.info('state'), 'not_started', 'a test starts nothing');

create temporary table claim_1 as
  select public.claim_policy_notice_email('connector_changes', 'a0710000-0000-4000-8000-000000000001') as c;
select is((select c ->> 'email' from claim_1), 'notice-tester@example.com', 'the claim carries the address');
select is(
  public.claim_policy_notice_email('connector_changes', pg_temp.acct('1')) ->> 'send', 'false',
  'a second claim of the same email is refused');
select throws_ok(
  $$ select private.start_policy_notice('connector_changes', 'https://github.com/jaredhoward-dev/threkir/issues/1684', (select day from cutoff)) $$,
  '55000', null, 'a test email still on its way is not a tested notice');
select public.finish_policy_notice_email('connector_changes', pg_temp.acct('1'), 'sent');

savepoint corrected_text;
select private.send_policy_notice_test('connector_changes');
select is(pg_temp.mail_jobs('1'), 2, 'a test repeated after its email went out sends another');
select throws_ok(
  $$ select private.start_policy_notice('connector_changes', 'https://github.com/jaredhoward-dev/threkir/issues/1684', (select day from cutoff)) $$,
  '55000', null, 'and starting waits for that one, so a corrected text is seen first');
rollback to savepoint corrected_text;

-- ── starting ────────────────────────────────────────────────────────────────

select throws_ok(
  $$ select private.start_policy_notice('connector_changes', 'approved', (select day from cutoff)) $$,
  '22023', null, 'starting needs the link to the sign-off');
select throws_like(
  $$ select private.start_policy_notice('connector_changes', 'https://github.com/jaredhoward-dev/threkir/issues/1684') $$,
  '%needs the day from which new accounts are left out%', 'starting needs a choice about new accounts');
select throws_ok(
  $$ select private.start_policy_notice('connector_changes', 'https://github.com/jaredhoward-dev/threkir/issues/1684', null, null) $$,
  '22023', null, 'an empty choice is no choice');
select throws_ok(
  $$ select private.start_policy_notice('connector_changes', 'https://github.com/jaredhoward-dev/threkir/issues/1684', (select day from cutoff), true) $$,
  '22023', null, 'nor is a day together with leaving nobody out');
select throws_ok(
  $$ select private.start_policy_notice('connector_changes', 'https://github.com/jaredhoward-dev/threkir/issues/1684', '-infinity') $$,
  '22023', null, 'and the day is a real one');
select throws_like(
  $$ select private.start_policy_notice('connector_changes', 'https://github.com/jaredhoward-dev/threkir/issues/1684', (select day - 1 from cutoff)) $$,
  '%the first connector switch on for new accounts is on from%', 'a day before any switch was on would leave out people nobody told');
select throws_like(
  $$ select private.start_policy_notice('connector_changes', 'https://github.com/jaredhoward-dev/threkir/issues/1684', (select day + 1 from cutoff)) $$,
  '%the first connector switch on for new accounts is on from%', 'a later day would mail people a switch is already on for');
savepoint no_switch;
update private.feature_flags set new_accounts_from = null;
select throws_like(
  $$ select private.start_policy_notice('connector_changes', 'https://github.com/jaredhoward-dev/threkir/issues/1684', (select day from cutoff)) $$,
  '%is on from no day', 'with no such switch there is nobody to leave out');
rollback to savepoint no_switch;
select throws_ok(
  $$ update private.policy_notices set started_at = now(), signoff = 'https://github.com/jaredhoward-dev/threkir/issues/1684' where key = 'connector_changes' $$,
  '23514', null, 'nor does the table take a start without the choice');
select is(pg_temp.info('state'), 'not_started', 'every refusal leaves it not started');
select is(pg_temp.info('new_accounts_from'), null, 'with no day');

savepoint nobody_left_out;
select is(
  private.start_policy_notice('connector_changes', 'https://github.com/jaredhoward-dev/threkir/issues/1684', p_include_new_accounts => true) ->> 'new_accounts_included',
  'true', 'the operator can choose to leave nobody out');
select private.advance_policy_notices(100000);
select is(
  array[pg_temp.inbox('a'), pg_temp.inbox('b'), pg_temp.inbox('c')], array[1, 1, 1],
  'and then every account that exists gets it');
select is(pg_temp.tally('left_out'), 0, 'with none left out');
rollback to savepoint nobody_left_out;

savepoint new_tester;
select private.send_policy_notice_test('connector_changes', pg_temp.acct('c'));
select is(
  array[pg_temp.inbox('c'), pg_temp.mail_jobs('c')], array[1, 1],
  'a test reaches the account it names, however new');
select public.claim_policy_notice_email('connector_changes', pg_temp.acct('c'));
select public.finish_policy_notice_email('connector_changes', pg_temp.acct('c'), 'sent');
select private.start_policy_notice('connector_changes', 'https://github.com/jaredhoward-dev/threkir/issues/1684', (select day from cutoff));
select private.advance_policy_notices(100000);
select is(
  array[pg_temp.inbox('c'), pg_temp.mail_jobs('c'), pg_temp.inbox('b')], array[1, 1, 0],
  'and the send adds nothing to it');
select is(
  pg_temp.tally('left_out'),
  (select count(*)::int from auth.users u, cutoff c
    where u.deleted_at is null and u.created_at >= c.day::timestamp at time zone 'UTC'
      and u.id <> pg_temp.acct('c')),
  'it counts as told, not as left out');
rollback to savepoint new_tester;

create temporary table accounts_at_start as
  select u.id, coalesce(u.created_at >= c.day::timestamp at time zone 'UTC', false) as is_new
    from auth.users u, cutoff c where u.deleted_at is null;
select is(
  private.start_policy_notice('connector_changes', 'https://github.com/jaredhoward-dev/threkir/issues/1684', (select day from cutoff)) ->> 'state',
  'sending', 'a tested notice starts');
select is(
  private.start_policy_notice('connector_changes', 'https://github.com/jaredhoward-dev/threkir/issues/1') ->> 'signoff',
  'https://github.com/jaredhoward-dev/threkir/issues/1684', 'starting it again changes nothing');
select throws_ok(
  $$ select private.send_policy_notice_test('connector_changes', pg_temp.acct('2')) $$,
  '55000', null, 'and there are no more tests');
select is(
  pg_temp.info('new_accounts_from'), (select to_char(day, 'YYYY-MM-DD') from cutoff), 'the status names the day');
select throws_ok(
  $$ update private.policy_notices set new_accounts_from = new_accounts_from + 1 where key = 'connector_changes' $$,
  '55000', null, 'which cannot move once the notice has started');
select throws_ok(
  $$ update private.policy_notices set new_accounts_from = null, new_accounts_included = true where key = 'connector_changes' $$,
  '55000', null, 'or be dropped');
select throws_ok(
  $$ update private.policy_notices set started_at = null where key = 'connector_changes' $$,
  '55000', null, 'and the notice cannot be set back to start again');
select is(
  (private.start_policy_notice('connector_changes', 'https://github.com/jaredhoward-dev/threkir/issues/1', null, true)
     ->> 'new_accounts_from')::date,
  (select day from cutoff), 'starting it again with another choice changes nothing');

insert into auth.users (id, email, encrypted_password, email_confirmed_at, created_at, instance_id, aud, role)
values (pg_temp.acct('9'), 'notice-later@example.com', '', now(), clock_timestamp() + interval '1 minute',
        '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated');

-- ── batches, pause and resume ───────────────────────────────────────────────

create temporary table left_at_start as
  select pg_temp.info('accounts_left')::int as n;
select is(
  (select n from left_at_start), (select count(*)::int - 1 from accounts_at_start where not is_new),
  'everyone from before the day is left to do but the tester, who has it');
select private.advance_policy_notices(2);
select is(pg_temp.info('accounts_left')::int, (select n - 2 from left_at_start), 'a tick adds one batch');
select private.advance_policy_notices(2);
select is(pg_temp.info('accounts_left')::int, (select n - 2 from left_at_start),
  'and no more while that batch waits for the worker');

select private.set_policy_notice_paused('connector_changes', true);
select private.advance_policy_notices(1000);
select is(pg_temp.info('accounts_left')::int, (select n - 2 from left_at_start), 'a paused notice adds nobody');
select is(pg_temp.info('state'), 'paused', 'and says it is paused');
select is(
  (select public.claim_policy_notice_email('connector_changes', d.user_id) ->> 'send'
     from private.policy_notice_deliveries d where d.email_status = 'queued' limit 1),
  'false', 'and hands out no email');

select private.set_policy_notice_paused('connector_changes', false);
select private.advance_policy_notices(100000);
select is(pg_temp.info('accounts_left')::int, 0, 'resumed, it reaches everyone who was left');
select private.advance_policy_notices(100000);
select is(
  (select max(c)::int from (select count(*) as c from public.notifications where kind = 'policy_notice' group by user_id) x),
  1, 'nobody has two inbox rows');
select is(pg_temp.inbox('9'), 0, 'an account made after the start is left out');
select is(
  array[pg_temp.inbox('a'), pg_temp.mail_jobs('a')], array[1, 1],
  'an account made in the last moment before the day gets both');
select is(
  array[pg_temp.inbox('b'), pg_temp.mail_jobs('b'), pg_temp.inbox('c'), pg_temp.mail_jobs('c')], array[0, 0, 0, 0],
  'one made at 00:00 UTC that day, or later, gets neither');
select is(pg_temp.info('sent_on'), null, 'no send date while emails wait');

-- ── what becomes of each email ──────────────────────────────────────────────

-- Everyone the seed brought: mailed, so the rest of the file is about ours.
select public.claim_policy_notice_email('connector_changes', d.user_id)
  from private.policy_notice_deliveries d
 where d.email_status = 'queued' and d.user_id::text not like 'a0710000-%';
select public.finish_policy_notice_email('connector_changes', d.user_id, 'sent')
  from private.policy_notice_deliveries d
 where d.email_status = 'sending' and d.user_id::text not like 'a0710000-%';

select public.claim_policy_notice_email('connector_changes', pg_temp.acct('a'));
select public.finish_policy_notice_email('connector_changes', pg_temp.acct('a'), 'sent');

create temporary table claims as
  select n, public.claim_policy_notice_email('connector_changes', pg_temp.acct(n)) as c
    from unnest(array['2', '3', '4', '5', '6', '7', '8']) as n;
select is(
  (select string_agg(n || ':' || (c ->> 'send'), ' ' order by n) from claims),
  '2:true 3:false 4:false 5:false 6:true 7:true 8:true',
  'an unconfirmed, missing or bounced address is not mailed; a marketing opt-out and email_notifications off are');
select is((select c ->> 'locale' from claims where n = '6'), 'fr', 'in the runner''s language');
select is(
  array[pg_temp.status('3'), pg_temp.status('4'), pg_temp.status('5')],
  array['unverified', 'no_address', 'suppressed'], 'each with its reason');
select is(
  array[pg_temp.inbox('3'), pg_temp.inbox('4'), pg_temp.inbox('5')],
  array[1, 1, 1], 'and each still has the inbox row');

select public.finish_policy_notice_email('connector_changes', pg_temp.acct('2'), 'sent');
select public.finish_policy_notice_email('connector_changes', pg_temp.acct('6'), 'sent');
select public.finish_policy_notice_email('connector_changes', pg_temp.acct('2'), 'refused', 'smtp_451');
select is(pg_temp.status('2'), 'sent', 'a late second answer does not reopen a sent email');

-- A refused email is queued again by the tick, once its job is over.
select public.finish_policy_notice_email('connector_changes', pg_temp.acct('7'), 'refused', 'smtp_451');
select private.advance_policy_notices();
select is(pg_temp.mail_jobs('7'), 1, 'a refused email waits before it is tried again');
select pg_temp.jobs_end();
select private.advance_policy_notices();
select private.advance_policy_notices();
select is(pg_temp.mail_jobs('7'), 2, 'then gets one new job, not one a tick');

-- The worker that claimed account 8 never answered.
select is(pg_temp.status('8'), 'unconfirmed', 'a claim with no answer is not sent again');
select is(pg_temp.mail_jobs('8'), 1, 'and gets no second job');

do $$
begin
  for i in 1..4 loop
    perform public.claim_policy_notice_email('connector_changes', 'a0710000-0000-4000-8000-000000000007');
    perform public.finish_policy_notice_email('connector_changes', 'a0710000-0000-4000-8000-000000000007', 'refused', 'smtp_451');
  end loop;
end $$;
select private.advance_policy_notices();
select is(pg_temp.info('state'), 'needs_attention', 'five refusals stop and ask for the operator');
select is(pg_temp.info('sent_on'), null, 'with no send date meanwhile');

select private.retry_policy_notice_failures('connector_changes');
select is(pg_temp.status('7'), 'queued', 'the operator can have them tried again');
update private.policy_notice_deliveries set email_status = 'failed' where user_id = pg_temp.acct('7');
select private.give_up_policy_notice_failures('connector_changes');

-- ── the send date ───────────────────────────────────────────────────────────

select private.advance_policy_notices();
select is(pg_temp.info('state'), 'sent', 'with everyone dealt with the notice is sent');
select ok(
  (select n.sent_at = greatest(n.last_in_app_at, n.last_email_at) and n.last_email_at > n.last_in_app_at
     from private.policy_notices n where n.key = 'connector_changes'),
  'the send date is the later of the last inbox row and the last email');
select is(
  pg_temp.info('sent_on'),
  (select to_char(n.last_email_at at time zone 'UTC', 'YYYY-MM-DD') from private.policy_notices n where n.key = 'connector_changes'),
  'given as a UTC day');
select is(
  array[pg_temp.tally('no_address') >= 1, pg_temp.tally('unverified') >= 1, pg_temp.tally('suppressed') >= 1]
    || array[pg_temp.tally('gave_up') = 1, pg_temp.tally('email_unconfirmed') = 1],
  array[true, true, true, true, true], 'and who could not be reached is counted');

select is(
  array[pg_temp.tally('in_app'), pg_temp.tally('left_out')],
  (select array[
     count(*) filter (where exists (
       select 1 from public.notifications n where n.kind = 'policy_notice' and n.user_id = s.id))::int,
     count(*) filter (where s.is_new)::int] from accounts_at_start s),
  'the totals are the accounts that got it and the new ones that did not');
select is(
  pg_temp.tally('in_app') + pg_temp.tally('left_out'), (select count(*)::int from accounts_at_start),
  'which together are every account there was at the start');

create temporary table sent_before as
  select n.sent_at, n.counts, (select count(*) from public.jobs) as jobs
    from private.policy_notices n where n.key = 'connector_changes';
delete from auth.users where id = pg_temp.acct('2');
select private.advance_policy_notices();
select ok(
  not exists (select 1 from private.policy_notice_deliveries where user_id = pg_temp.acct('2'))
  and (select n.sent_at = b.sent_at and n.counts = b.counts from private.policy_notices n, sent_before b
        where n.key = 'connector_changes'),
  'a deleted account leaves the list and changes neither the date nor the counts');

-- ── retention and access ────────────────────────────────────────────────────

select is(private.purge_policy_notice_deliveries(), 0, 'the list is kept while it is recent');
update private.policy_notices set completed_at = now() - interval '366 days' where key = 'connector_changes';
select ok(
  private.purge_policy_notice_deliveries() > 0
  and pg_temp.info('sent_on') is not null and pg_temp.tally('emailed') > 0,
  'after a year it goes, and the date and counts stay');

select is(
  (select count(*)::int
     from (values ('anon'), ('authenticated')) as r (role)
     cross join (
       select p.oid from pg_proc p join pg_namespace n on n.oid = p.pronamespace
        where (n.nspname = 'private' and p.proname like '%policy_notice%')
           or (n.nspname = 'public' and p.proname in ('claim_policy_notice_email', 'finish_policy_notice_email'))
     ) f
    where has_function_privilege(r.role, f.oid, 'execute')),
  0, 'no client role can run any of it');
select ok(
  has_function_privilege('service_role', 'public.claim_policy_notice_email(text, uuid)', 'execute')
  and has_function_privilege('service_role', 'public.finish_policy_notice_email(text, uuid, text, text)', 'execute'),
  'the worker can make its two calls');
select is(
  (select count(*)::int
     from (values ('anon'), ('authenticated'), ('service_role')) as r (role)
     cross join (values ('private.policy_notices'), ('private.policy_notice_deliveries')) as t (name)
    where has_table_privilege(r.role, t.name, 'select, insert, update, delete')),
  0, 'or read or write the tables');

select * from finish();
rollback;
