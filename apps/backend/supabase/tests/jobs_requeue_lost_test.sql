-- Pins 20280331110000 (decisions § 3178): a job running longer than any live
-- attempt can last goes back in the queue in a row of its own, within its
-- attempts, and a report on a row that is not running changes nothing.

begin;
select plan(30);

-- Rows of the stack this runs against are not part of the count.
delete from jobs where status in ('queued', 'running');

create temp table lost (name text primary key, id bigint);
do $$
declare
  f record;
  v_id bigint;
begin
  for f in
    select * from (values
      ('match',   'map_match',       '{"run_id":"7a000000-0000-4000-8000-000000000001","user_id":"7a000000-0000-4000-8000-0000000000a1"}', 2, 5, interval '11 minutes'),
      ('live',    'map_match',       '{"run_id":"7a000000-0000-4000-8000-000000000002","user_id":"7a000000-0000-4000-8000-0000000000a1"}', 1, 5, interval '9 minutes'),
      ('spent',   'photo_process',   '{"storage_path":"7a/x.jpg"}', 5, 5, interval '11 minutes'),
      ('digest',  'weekly_digest',   '{"user_id":"7a000000-0000-4000-8000-0000000000a1"}', 1, 5, interval '11 minutes'),
      ('old',     'safety_email',    '{"template":"overdue","contact_email":"c@lost.local.test"}', 1, 5, interval '25 hours'),
      ('export',  'data_export',     '{"export_job_id":"7a000000-0000-4000-8000-0000000000e1"}', 1, 2, interval '19 minutes'),
      ('export2', 'data_export',     '{"export_job_id":"7a000000-0000-4000-8000-0000000000e2"}', 1, 2, interval '21 minutes'),
      ('climb',   'run_climb',       '{"run_id":"7a000000-0000-4000-8000-000000000003"}', 1, 5, interval '11 minutes'),
      ('receipt', 'lifecycle_email', '{"template":"account_deleted","email":"gone@lost.local.test","locale":"de"}', 1, 5, interval '11 minutes')
    ) as v(name, kind, payload, attempts, max_attempts, age)
  loop
    insert into jobs (kind, payload, status, attempts, max_attempts, locked_by, locked_at)
    values (f.kind, f.payload::jsonb, 'running', f.attempts, f.max_attempts, 'dead-worker', now() - f.age)
    returning id into v_id;
    insert into lost values (f.name, v_id);
  end loop;
end;
$$;
-- The same climb was asked for again while the first one was running.
insert into jobs (kind, payload) values ('run_climb', '{"run_id":"7a000000-0000-4000-8000-000000000003"}');

create temp table mark as select max(id) as id from jobs;

select is(private.requeue_lost_jobs(), '{"requeued": 4, "failed": 3}'::jsonb,
  'four lost jobs go back and three fail');

select results_eq(
  $$ select status, last_error from jobs where id = (select id from lost where name = 'match') $$,
  $$ values ('cancelled', 'worker lost: dead-worker reported nothing on attempt 2 of 5; put back in the queue as a new job') $$,
  'the lost attempt keeps its row, closed, saying why');
create temp table again as
select * from jobs where id > (select id from mark);
select results_eq(
  $$ select status, attempts::int, max_attempts::int, locked_by, scheduled_at <= now() from again where kind = 'map_match' $$,
  $$ values ('queued', 2, 5, null::text, true) $$,
  'the work goes on in a new row, due now, with the attempts already spent');
select is(
  (select payload from again where kind = 'map_match'),
  (select payload from jobs where id = (select id from lost where name = 'match')),
  'and the same payload');
select is(
  (select last_error from again where kind = 'map_match'),
  (select 'worker lost: dead-worker reported nothing on attempt 2 of 5 (job ' || id || ')' from lost where name = 'match'),
  'and names the row it came from');
select is((select status from jobs where id = (select id from lost where name = 'live')), 'running',
  'a job inside its own clock is left alone');
select is((select status from jobs where id = (select id from lost where name = 'export')), 'running',
  'so is an export at 19 minutes');
select is((select status from jobs where id = (select id from lost where name = 'export2')), 'cancelled',
  'but not at 21');
select results_eq(
  $$ select status, last_error, finished_at is not null from jobs where id = (select id from lost where name = 'spent') $$,
  $$ values ('failed', 'worker lost: dead-worker reported nothing on attempt 5 of 5; no attempts left', true) $$,
  'a job out of attempts fails');
select results_eq(
  $$ select status, last_error from jobs where id = (select id from lost where name = 'digest') $$,
  $$ values ('failed', 'worker lost: dead-worker reported nothing on attempt 1 of 5; this kind is not safe to run twice') $$,
  'a kind that is not safe to run twice fails');
select results_eq(
  $$ select status, last_error from jobs where id = (select id from lost where name = 'old') $$,
  $$ values ('failed', 'worker lost: dead-worker reported nothing on attempt 1 of 30; lost for more than a day') $$,
  'a message lost for more than a day is not sent now');
select is((select count(*)::int from again where kind in ('photo_process', 'weekly_digest', 'safety_email')), 0,
  'and none of the three comes back');
select is(
  (select count(*)::int from jobs where kind = 'run_climb' and status = 'queued'
      and payload ->> 'run_id' = '7a000000-0000-4000-8000-000000000003'),
  1, 'work queued again meanwhile is not queued twice');
select is((select status from jobs where id = (select id from lost where name = 'climb')), 'cancelled',
  'and its lost attempt is closed');
select is((select payload ->> 'email' from again where kind = 'lifecycle_email'), 'gone@lost.local.test',
  'a deletion receipt put back keeps the address it is sent to');
select ok(
  not (select payload ? 'email' from jobs where id = (select id from lost where name = 'receipt')),
  'and its closed row does not');
select is(private.requeue_lost_jobs(), '{"requeued": 0, "failed": 0}'::jsonb, 'a second sweep finds nothing');

-- ── the worker that was not dead after all ────────────────────────────────
select is(defer_job((select id from lost where name = 'match'), 0, 'late'), null,
  'a late deferral is refused');
do $$
begin
  perform finish_job((select id from lost where name = 'match'), 'done', null);
  perform finish_job((select id from lost where name = 'spent'), 'done', null);
end;
$$;
select is((select status from jobs where id = (select id from lost where name = 'match')), 'cancelled',
  'a late finish does not reopen or rewrite the closed row');
select is((select status from jobs where id = (select id from lost where name = 'spent')), 'failed',
  'nor hide a failure');
select is((select status from jobs where id = (select id from again where kind = 'map_match')), 'queued',
  'and the newer attempt is untouched');

create temp table claimed as select * from claim_next_job('w2', 'map_match');
select is((select attempts::int from claimed where id = (select id from again where kind = 'map_match')), 3,
  'the new row is claimed as the next attempt');

-- ── who runs it ───────────────────────────────────────────────────────────
select is(private.job_repeatable('a_kind_nobody_answered_for'), false, 'an unknown kind is not repeated');
select is(
  (select schedule || ' ' || command from cron.job where jobname = 'requeue-lost-jobs'),
  '*/5 * * * * select private.requeue_lost_jobs()', 'the sweep runs every five minutes');
select ok(
  not has_function_privilege('anon', 'private.requeue_lost_jobs()', 'execute')
  and not has_function_privilege('authenticated', 'private.requeue_lost_jobs()', 'execute')
  and not has_function_privilege('authenticated', 'private.job_lost_after(text)', 'execute')
  and not has_function_privilege('authenticated', 'private.job_repeatable(text)', 'execute'),
  'no client role may run it');
select ok(
  not has_function_privilege('anon', 'public.finish_job(bigint, text, text)', 'execute')
  and not has_function_privilege('authenticated', 'public.finish_job(bigint, text, text)', 'execute')
  and not has_function_privilege('anon', 'public.defer_job(bigint, integer, text)', 'execute')
  and not has_function_privilege('authenticated', 'public.defer_job(bigint, integer, text)', 'execute'),
  'nor report on a job');
select ok(
  has_function_privilege('service_role', 'public.finish_job(bigint, text, text)', 'execute')
  and has_function_privilege('service_role', 'public.defer_job(bigint, integer, text)', 'execute'),
  'which stays with the worker');

-- ── an export that fails here tells its owner ────────────────────────────
insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
select ('7a000000-0000-4000-8000-0000000000b' || n)::uuid, 'authenticated', 'authenticated',
       'export' || n || '@lost.local.test', '', now(), now()
  from generate_series(1, 2) n;
insert into data_export_jobs (id, user_id, format, status)
select ('7a000000-0000-4000-8000-0000000000f' || n)::uuid,
       ('7a000000-0000-4000-8000-0000000000b' || n)::uuid, 'backup', 'running'
  from generate_series(1, 2) n;
insert into jobs (kind, payload, status, attempts, max_attempts, locked_by, locked_at)
values
  ('data_export', '{"export_job_id":"7a000000-0000-4000-8000-0000000000f1"}', 'running', 2, 2, 'dead-worker', now() - interval '21 minutes'),
  ('data_export', '{"export_job_id":"7a000000-0000-4000-8000-0000000000f2"}', 'running', 1, 2, 'dead-worker', now() - interval '25 hours'),
  ('data_export', '{"export_job_id":"not an id"}', 'running', 2, 2, 'dead-worker', now() - interval '21 minutes');
select is((private.requeue_lost_jobs() ->> 'failed')::int, 3, 'exports with no attempt left, or lost for a day, fail');
select results_eq(
  $$ select status, error_code from data_export_jobs where id::text like '7a000000-0000-4000-8000-0000000000f%' $$,
  $$ values ('failed', 'worker_lost'), ('failed', 'worker_lost') $$,
  'and so does what the person sees');
select results_eq(
  $$ select user_id::text from notifications where kind = 'data_export_failed' and user_id::text like '7a000000-%' $$,
  $$ values ('7a000000-0000-4000-8000-0000000000b1') $$,
  'who is told, unless it was lost days ago');

select * from finish();
rollback;
