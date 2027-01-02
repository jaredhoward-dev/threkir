-- Pins 20280906110000: a safety alert has thirty attempts whoever queues it, and
-- is still waiting for one after the five every other job gets.

begin;
select plan(5);

create temp table sa_jobs on commit drop as
with queued as (
  insert into public.jobs (kind, payload)
  values ('safety_email', '{"template":"overdue","contact_email":"sa@sa.local"}'),
         ('safety_sms', '{"template":"overdue","contact_phone":"+10000000000"}'),
         ('notification_email', '{}')
  returning id, kind, max_attempts
)
select * from queued;

select is((select max_attempts::int from sa_jobs where kind = 'safety_email'), 30, 'a safety mail has thirty attempts');
select is((select max_attempts::int from sa_jobs where kind = 'safety_sms'), 30, 'a safety text has thirty attempts');
select is((select max_attempts::int from sa_jobs where kind = 'notification_email'), 5, 'other mail keeps five');

update public.jobs set status = 'running', attempts = 5 where id in (select id from sa_jobs);
select is(defer_job((select id from sa_jobs where kind = 'safety_email'), 30, 'mail server down'), 'queued',
  'a safety mail refused five times is tried again');
select is(defer_job((select id from sa_jobs where kind = 'notification_email'), 30, 'mail server down'), 'failed',
  'other mail has then used its attempts');

select * from finish();
rollback;
