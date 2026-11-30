-- The outlier queue can no longer lose a re-queued time or a time whose check
-- hit a transient error, and one bad row can no longer stall it (issue #1455,
-- decisions § 2647; replaces the trigger and sweep functions of
-- 20280112100000, this round's own).
--
-- 1. Lost recheck. The queue was keyed by effort_id and the trigger did
--    `on conflict (effort_id) do nothing`. While the sweep held X's row and
--    checked X's old time, a re-score lowering X's time found the row there,
--    queued nothing, and the sweep then deleted the row: the faster time was
--    never checked. Now every write adds its own row (an identity id; a plain
--    index on effort_id), and the sweep deletes only the ids it took. A row a
--    re-score adds mid-check survives for the next minute, and the check
--    reads the effort's current time when it runs. Several rows for one
--    effort are taken and checked once.
--
-- 2. Transient failures and stalls. A failing check was a WARNING and its row
--    was deleted, so a deadlock or lock timeout cost the time its check for
--    good; and a query_canceled, which OTHERS does not catch, rolled back the
--    whole batch, so the same oldest rows came back every minute. Now each
--    effort's check runs in its own subtransaction that catches OTHERS and
--    query_canceled (no scorer write is at stake in the sweep, so swallowing
--    a cancel costs one check, not a write); a failure keeps the rows and
--    adds one to attempts, and the effort is dropped with a WARNING after
--    private.segment_effort_outlier_max_attempts() (5) failures. The sweep
--    takes efforts fewest attempts first, then oldest, so rows that keep
--    failing go behind fresh ones and cannot block them.
--
-- ── Online safety (docs/backend/migration_locks.md) ──
-- private.segment_effort_outlier_queue is this round's own queue, small and
-- not a guarded table: its ALTERs and index are instant on a near-empty table.
-- The rest is function DDL. No lock on global_segment_efforts.

-- ─── 1. the queue ─────────────────────────────────────────────────────────

alter table private.segment_effort_outlier_queue
  drop constraint segment_effort_outlier_queue_pkey;
alter table private.segment_effort_outlier_queue
  add column id bigint generated always as identity;
alter table private.segment_effort_outlier_queue
  add constraint segment_effort_outlier_queue_pkey primary key (id);
alter table private.segment_effort_outlier_queue
  add column attempts integer not null default 0;
create index if not exists segment_effort_outlier_queue_effort
  on private.segment_effort_outlier_queue (effort_id);

comment on table private.segment_effort_outlier_queue is
  'Park course times waiting for the automatic outlier check (decisions § 2647). One row per write; '
  'filled by the global_segment_efforts outlier triggers, drained every minute by pg_cron '
  'segment-effort-outlier-sweep, which retries a failed check up to five times.';

create or replace function private.segment_effort_outlier_max_attempts()
returns integer
language sql
immutable
set search_path = ''
as $$
  -- Failed checks of one queued time before the sweep gives up on it.
  -- Decisions § 2647.
  select 5;
$$;

revoke execute on function private.segment_effort_outlier_max_attempts() from public, anon, authenticated;

-- ─── 2. the triggers add a row per write ──────────────────────────────────

create or replace function private.global_segment_efforts_outlier_check()
returns trigger
language plpgsql
security definer
set search_path = public, private, pg_temp
as $$
begin
  -- One insert, no read of any other row and no conflict to wait on. Even
  -- its failure never fails the write.
  begin
    insert into private.segment_effort_outlier_queue (effort_id) values (new.id);
  exception when others then
    raise warning 'segment effort outlier check could not queue %: %', new.id, sqlerrm;
  end;
  return null;
end;
$$;

revoke execute on function private.global_segment_efforts_outlier_check() from public, anon, authenticated;

-- ─── 3. the sweep ─────────────────────────────────────────────────────────

create or replace function private.drain_segment_effort_outlier_queue(p_limit integer default 200)
returns integer
language plpgsql
security definer
set search_path = public, private, pg_temp
as $$
declare
  v_effort   uuid;
  v_ids      bigint[];
  v_attempts integer;
  v_error    text;
  v_taken    integer := 0;
begin
  for v_effort in
    select q.effort_id
      from private.segment_effort_outlier_queue q
     group by q.effort_id
     order by max(q.attempts), min(q.id)
     limit greatest(p_limit, 0)
  loop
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
    begin
      perform private.check_segment_effort_outlier(v_effort);
      delete from private.segment_effort_outlier_queue where id = any(v_ids);
    exception
      when query_canceled then
        v_error := sqlerrm;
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
  end loop;
  return v_taken;
end;
$$;

revoke execute on function private.drain_segment_effort_outlier_queue(integer) from public, anon, authenticated;

comment on function private.drain_segment_effort_outlier_queue(integer) is
  'Runs the automatic outlier check (decisions § 2641, § 2647) on up to p_limit queued park course times, '
  'fewest attempts then oldest first, and removes the rows it took. A failing check (any error, including a '
  'cancel) keeps the rows for a retry and gives up after five attempts; it never changes the time. '
  'Scheduled by pg_cron entry `segment-effort-outlier-sweep` (every minute). 20280112100000, 20280112100100.';
