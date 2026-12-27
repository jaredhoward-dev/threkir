-- Pins 20280310130000 and 20280310150000 (decisions § 3114): every alert job
-- fails its pg_cron run when it alerts, because pg_cron keeps no returned
-- value in cron.job_run_details, only an error's text.

begin;
select plan(6);

select is(private.raise_when_alerting('probe', '{"n": 0}'::jsonb, false), '{"n": 0}'::jsonb,
  'a quiet check passes its summary through');
select is(private.raise_when_alerting('probe', '{"n": 0}'::jsonb, null), '{"n": 0}'::jsonb,
  'an unknown condition does not raise');
select throws_ok($$ select private.raise_when_alerting('probe', '{"n": 3}'::jsonb, true) $$,
  'P0001', 'probe alerting: {"n": 3}', 'an alerting check fails the run, with its summary as the message');
-- jobs_failed_summary's shape: a job's last_error can hold personal data, and
-- cron.job_run_details keeps the message with no purge.
select throws_ok($$ select private.raise_when_alerting('probe',
    '{"failed_count": 2, "by_kind": {"safety_email": 2}, "by_note": {"a": "text"}, "late": true,
      "sample": [{"id": 7, "kind": "safety_email", "last_error": "smtp refused runner@example.com"}],
      "checked_at": "2026-12-20T00:00:00Z"}'::jsonb, true) $$,
  'P0001', 'probe alerting: {"late": true, "by_kind": {"safety_email": 2}, "failed_count": 2}',
  'the message keeps counts, flags and numeric tallies, never a sample, an error''s text or a time');

select is(
  (select count(*)::int from cron.job
    where jobname in ('jobs-stuck-alert', 'jobs-failed-alert', 'jobs-backlog-alert',
                      'export-retention-overrun-alert', 'mcp-tool-failures-alert',
                      'payment-problems-alert')
      and command like 'select private.raise_when_alerting(''' || jobname || ''', s, %'),
  6,
  'all six alert jobs run through the helper, under their own name');
select ok(
  not has_function_privilege('authenticated', 'private.raise_when_alerting(text, jsonb, boolean)', 'execute')
  and not has_function_privilege('anon', 'private.raise_when_alerting(text, jsonb, boolean)', 'execute'),
  'no client role may call it');

select * from finish();
rollback;
