-- Says when the Claude connector starts failing (issue #1672 N2, decisions
-- § 3114).
--
-- mcp_tool_calls (20280222100000) already records how every call ended, and
-- nothing read it. A summary function answers the question, and a ten-minute
-- pg_cron job runs it through private.raise_when_alerting, which raises when
-- it alerts. pg_cron keeps only a row count or command tag in
-- cron.job_run_details.return_message for a statement that succeeds, never the
-- value a function returned, so a raise is the one way the run shows up: its
-- status is `failed` and return_message carries the summary. The scraper
-- routes on a failed run of the job. 20280310150000 moves the queue alerts,
-- which assumed otherwise, onto the same helper.
--
-- A failure is our fault: `error` (the tool threw) or `limit_unavailable` (the
-- limiter could not be asked). `refused` and `rate_limited` are answers, so
-- they count as calls and not as failures.
--
-- `alerting` needs both at least 5 failures and at least a tenth of the
-- window's calls: five alone would page on a busy hour's noise, a tenth alone
-- on one bad call in a quiet one. It is an absolute level, not a rise over the
-- day before, so an outage that outlasts a day does not become its own normal;
-- `previous_failure_rate`, the 24 hours before the window, is there to read
-- the rise from.
--
-- Counts and tool names only: no runner, client or argument name.
--
-- What it cannot see: a failure that also stops the audit row being written
-- (the database down, a token refused at the door). The function reports those
-- to Sentry itself.
--
-- Locks: CREATE FUNCTION and a cron.job row. The scan is bounded by
-- mcp_tool_calls_created_idx.

create or replace function public.mcp_tool_failures_summary(p_within interval default '01:00:00'::interval)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  with recent as (
    select c.tool, c.user_id, c.outcome in ('error', 'limit_unavailable') as failed
      from public.mcp_tool_calls c
     where c.created_at > now() - p_within
  ),
  totals as (
    select count(*) as calls,
           count(*) filter (where failed) as failures,
           count(distinct user_id) filter (where failed) as runners
      from recent
  ),
  earlier as (
    select count(*) as calls,
           count(*) filter (where c.outcome in ('error', 'limit_unavailable')) as failures
      from public.mcp_tool_calls c
     where c.created_at <= now() - p_within
       and c.created_at > now() - p_within - interval '24 hours'
  )
  select jsonb_build_object(
    'alerting',              t.failures >= 5 and t.failures * 10 >= t.calls,
    'failed_count',          t.failures,
    'call_count',            t.calls,
    'failure_rate',          coalesce(round(t.failures::numeric / nullif(t.calls, 0), 3), 0),
    'previous_failure_rate', coalesce(round(e.failures::numeric / nullif(e.calls, 0), 3), 0),
    'runners_affected',      t.runners,
    'by_tool',               coalesce(
      (select jsonb_object_agg(b.tool, b.n)
         from (select r.tool, count(*) as n from recent r where r.failed group by r.tool) b),
      '{}'::jsonb
    ),
    'window_s',              extract(epoch from p_within)::int,
    'checked_at',            now()
  )
  from totals t cross join earlier e;
$$;

revoke execute on function public.mcp_tool_failures_summary(interval) from public, anon, authenticated;
grant execute on function public.mcp_tool_failures_summary(interval) to service_role;

comment on function public.mcp_tool_failures_summary(interval) is
  'How many Claude connector calls failed through a fault of ours (error, '
  'limit_unavailable) inside the window, for the observability scraper. Counts '
  'and tool names only. Route the scraper on alerting = true.';

-- Shared by every alert job: pass the summary through, or fail the run with
-- the counts in it. The message stays in cron.job_run_details, which nothing
-- purges, so it carries numbers, flags and `by_*` tallies only: never a sample,
-- an id, a worker name or an error's text (jobs_failed_summary's sample holds
-- each job's last_error), whatever a summary adds later.
create or replace function private.raise_when_alerting(p_job text, p_summary jsonb, p_alerting boolean)
returns jsonb
language plpgsql
stable
set search_path = ''
as $$
declare
  v_counts jsonb;
begin
  if coalesce(p_alerting, false) then
    select coalesce(jsonb_object_agg(e.key, e.value), '{}'::jsonb)
      into v_counts
      from jsonb_each(p_summary) e
     where jsonb_typeof(e.value) in ('number', 'boolean')
        or (e.key like 'by\_%'
            and jsonb_typeof(e.value) = 'object'
            and not exists (
              select 1 from jsonb_each(e.value) t where jsonb_typeof(t.value) <> 'number'));
    raise exception '% alerting: %', p_job, v_counts using errcode = 'P0001';
  end if;
  return p_summary;
end;
$$;

revoke execute on function private.raise_when_alerting(text, jsonb, boolean) from public, anon, authenticated;

select cron.schedule(
  'mcp-tool-failures-alert',
  '*/10 * * * *',
  $$select private.raise_when_alerting('mcp-tool-failures-alert', s, (s ->> 'alerting')::boolean) from public.mcp_tool_failures_summary() s$$
);
