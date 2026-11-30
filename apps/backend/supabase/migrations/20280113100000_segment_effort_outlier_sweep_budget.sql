-- The outlier sweep is bounded in time: it stops taking efforts when its
-- budget is spent, a check cannot wait on a lock for long, the whole run has
-- a statement timeout, and a cancel ends the run instead of being swallowed
-- (issue #1455, decisions § 2654, amends § 2647; replaces
-- private.drain_segment_effort_outlier_queue of 20280112100000 and
-- 20280112100100, this round's own).
--
-- Why. pg_cron `segment-effort-outlier-sweep` ran
-- private.drain_segment_effort_outlier_queue(200) every minute with no time
-- limit. A check that hung (a lock wait, a slow plan) kept the run going until
-- something else cancelled it, and pg_cron queues the next minute's run behind
-- a running one, so runs piled up. And since 20280112100100 the per-effort
-- block catches query_canceled, so a timeout or an operator's cancel landing
-- in a check cost that check and then the loop carried on, unbounded: the
-- statement timer had already fired and is not re-armed.
--
-- A `SET LOCAL statement_timeout` (or set_config) inside the function cannot
-- bound one check: Postgres arms the statement timer when the top-level
-- statement starts, from the value then in force, and a later change does not
-- re-arm it. A function-level `SET statement_timeout` clause has the same
-- problem. So the bounds are layered by what each mechanism can actually do:
--
-- 1. A wall-clock budget, p_budget (default 20 s), read with clock_timestamp()
--    (now() is frozen at the transaction start) before each effort is taken.
--    Once it is spent the sweep takes no new effort and returns; untaken
--    efforts keep their rows and attempts for the next run. Works however the
--    function is called.
-- 2. `lock_timeout = 5s` as a function SET clause. lock_timeout is read at
--    each lock wait, so unlike statement_timeout it does apply mid-statement:
--    a check stuck behind a scorer's or an admin's lock fails with 55P03
--    after five seconds, which the per-effort block counts as a failed attempt.
-- 3. The cron command sets `statement_timeout = '50s'` for the run, below the
--    one-minute interval. pg_cron sends the command as one simple query over
--    libpq (its default mode), and since Postgres 13 each statement of a
--    multi-statement query gets its own timer, armed from the value in force
--    when it starts, so the SET applies to the drain call. This is the hard
--    stop for a check that is slow without waiting on a lock. (In pg_cron's
--    background-worker mode the timer is armed once before the string runs,
--    so this SET would not apply there; layers 1, 2 and 4 still hold.)
-- 4. A query_canceled caught in a check (the timeout of layer 3 or a
--    pg_cancel_backend) is recorded as a failed attempt for that effort and
--    then ENDS the run: the sweep returns what it took, and the commit keeps
--    the attempt and every effort already checked. The 5-attempt give-up is
--    unchanged, so an effort whose check keeps timing out is dropped after
--    five runs, behind fresh rows (fewest attempts first).
--
-- Overlap. pg_cron never starts a job while its previous run is active (the
-- due run waits), and the 50 s timeout and 20 s budget end a run inside the
-- minute. A sweep started by hand alongside it is still safe: each effort's
-- rows are locked `for update skip locked` before its check, so an effort is
-- checked by one sweep; the other skips it. Rows added after one sweep locked
-- an effort's rows are unlocked and may be checked by the other at the same
-- time, which costs nothing: private.check_segment_effort_outlier files no
-- second pending report.
--
-- The signature gains p_budget, so the old (integer) function is dropped
-- rather than overloaded (a call with one argument would be ambiguous). The
-- cron entry is rescheduled by name (cron.schedule upserts on jobname).
--
-- ── Online safety (docs/backend/migration_locks.md) ──
-- Function DDL and a cron row only. No lock on global_segment_efforts.

drop function if exists private.drain_segment_effort_outlier_queue(integer);

create or replace function private.drain_segment_effort_outlier_queue(
  p_limit  integer  default 200,
  p_budget interval default interval '20 seconds'
)
returns integer
language plpgsql
security definer
set search_path = public, private, pg_temp
set lock_timeout = '5s'
as $$
declare
  v_started  timestamptz := clock_timestamp();
  v_effort   uuid;
  v_ids      bigint[];
  v_attempts integer;
  v_error    text;
  v_canceled boolean;
  v_taken    integer := 0;
begin
  for v_effort in
    select q.effort_id
      from private.segment_effort_outlier_queue q
     group by q.effort_id
     order by max(q.attempts), min(q.id)
     limit greatest(p_limit, 0)
  loop
    -- The budget is checked before an effort is taken, never during its
    -- check: an effort left here keeps its rows and attempts untouched.
    exit when clock_timestamp() - v_started >= coalesce(p_budget, interval '20 seconds');

    -- The rows for this effort that exist now. A row a re-score adds after
    -- this is not among them and stays for the next sweep.
    select array_agg(t.id), coalesce(max(t.attempts), 0)
      into v_ids, v_attempts
      from (
        select q.id, q.attempts
          from private.segment_effort_outlier_queue q
         where q.effort_id = v_effort
           for update skip locked
      ) t;
    continue when v_ids is null;

    v_error := null;
    v_canceled := false;
    begin
      perform private.check_segment_effort_outlier(v_effort);
      delete from private.segment_effort_outlier_queue where id = any(v_ids);
    exception
      when query_canceled then
        v_error := sqlerrm;
        v_canceled := true;
      when others then
        v_error := sqlerrm;
    end;

    if v_error is not null then
      -- The check is auxiliary: a failure never touches the time.
      if v_attempts + 1 >= private.segment_effort_outlier_max_attempts() then
        raise warning 'segment effort outlier check gave up on % after % attempts: %',
          v_effort, v_attempts + 1, v_error;
        delete from private.segment_effort_outlier_queue where id = any(v_ids);
      else
        raise warning 'segment effort outlier check failed for % (attempt %), will retry: %',
          v_effort, v_attempts + 1, v_error;
        update private.segment_effort_outlier_queue
           set attempts = v_attempts + 1
         where id = any(v_ids);
      end if;
    end if;

    v_taken := v_taken + 1;

    -- A timeout or cancel means stop: the statement timer does not re-arm,
    -- so carrying on would run the rest of the batch unbounded.
    exit when v_canceled;
  end loop;
  return v_taken;
end;
$$;

revoke execute on function private.drain_segment_effort_outlier_queue(integer, interval) from public, anon, authenticated;

comment on function private.drain_segment_effort_outlier_queue(integer, interval) is
  'Runs the automatic outlier check (decisions § 2641, § 2647, § 2654) on up to p_limit queued park course times, '
  'fewest attempts then oldest first, and removes the rows it took. Takes no new effort once p_budget (default 20 s, '
  'clock_timestamp) is spent; each lock wait is capped by lock_timeout 5s; a cancel or timeout counts one attempt '
  'and ends the run. A failing check keeps the rows for a retry and gives up after five attempts; it never changes '
  'the time. Scheduled by pg_cron entry `segment-effort-outlier-sweep` (every minute, statement_timeout 50s). '
  '20280112100000, 20280112100100, 20280113100000.';

-- Every minute, with a statement timeout below the interval for the run.
select cron.schedule(
  'segment-effort-outlier-sweep',
  '* * * * *',
  $$set statement_timeout = '50s'; select private.drain_segment_effort_outlier_queue()$$
);
