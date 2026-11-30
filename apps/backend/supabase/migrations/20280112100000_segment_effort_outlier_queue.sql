-- The park course outlier check moves off the scorer's write path into a
-- queue a pg_cron sweep drains, and its rules read only what they need
-- (issue #1455, decisions § 2647, amends § 2641; replaces three functions
-- 20280111120000 added).
--
-- Why. 20280111120000 ran the check inside an AFTER ROW trigger on
-- global_segment_efforts and caught its failures with `exception when
-- others`. PL/pgSQL's OTHERS does not match query_canceled (57014), so a
-- statement_timeout or a cancel that landed while the check was reading
-- aborted the scorer's whole upsert, and the time was lost: the opposite of
-- what the header promised. A bounded local timeout cannot fix that (a SET of
-- statement_timeout inside a running statement does not re-arm its timer),
-- and catching query_canceled would swallow a real cancel of the scorer's own
-- statement. The check also aggregated every effort on the course, calling
-- private.effort_counts_on_boards per row, inside every insert.
--
-- 1. private.segment_effort_outlier_queue (effort_id primary key,
--    queued_at). The trigger function now only enqueues the effort
--    (`on conflict do nothing`), still wrapped so even that cannot fail the
--    write. It reads no other row, so nothing slow runs in the write.
--    No foreign key: an effort deleted before the sweep leaves a row the
--    sweep drops (the rules return nothing for a missing effort), and the new
--    table takes no lock on global_segment_efforts.
--
-- 2. private.drain_segment_effort_outlier_queue(p_limit default 200): takes
--    up to p_limit queued efforts, oldest first, `for update skip locked`,
--    runs private.check_segment_effort_outlier on each in its own exception
--    block (a failing check raises a WARNING and the effort is dropped from
--    the queue, its time untouched), deletes each processed row and returns
--    how many it took. A cancel or timeout of the sweep itself rolls the
--    batch back into the queue for the next minute; no time is ever at stake
--    there. pg_cron `segment-effort-outlier-sweep`, every minute.
--
-- 3. private.segment_effort_outlier_reasons is rewritten to the same outputs
--    with less reading (the rules, thresholds and sentences are § 2641's):
--      * rule a reads the runner's own earlier times on the course only;
--      * rule b looks at the account first (one auth.users row, at most
--        _few_prior_runs() earlier runs through runs_user_started_at) and
--        stops for an established account, the common case;
--      * for a new account it counts the runners strictly faster (a range
--        of global_segment_efforts_segment below the time: a handful for a
--        top time), works out how many other runners the course needs for
--        that place to be in the top share, and counts other runners only
--        up to that number. The exact count, for the note, is read only when
--        the rule fires.
--    "Runners whose best counting time is faster" equals "runners with any
--    counting time faster", so the faster count needs no per-runner minimum.
--    No new index: the reads above use global_segment_efforts_segment,
--    global_segment_efforts_user and runs_user_started_at, and an index
--    build would hold SHARE on a write-hot table.
--
-- The triggers themselves (global_segment_efforts_outlier_check and _recheck)
-- are unchanged; only the function they call is replaced, so this file takes
-- no lock on global_segment_efforts.
--
-- ── Online safety (docs/backend/migration_locks.md) ──
-- A new table, function DDL and a cron row. Nothing on a populated table.

-- ─── 1. the queue ─────────────────────────────────────────────────────────

create table if not exists private.segment_effort_outlier_queue (
  effort_id uuid primary key,
  queued_at timestamptz not null default now()
);

comment on table private.segment_effort_outlier_queue is
  'Park course times waiting for the automatic outlier check (decisions § 2647). Filled by the '
  'global_segment_efforts outlier triggers, drained every minute by pg_cron segment-effort-outlier-sweep.';

alter table private.segment_effort_outlier_queue enable row level security;
revoke all on table private.segment_effort_outlier_queue from public, anon, authenticated;

-- ─── 2. the rules, reading less ───────────────────────────────────────────

create or replace function private.segment_effort_outlier_reasons(p_effort_id uuid)
returns text[]
language plpgsql
stable
security definer
set search_path = public, private, pg_temp
as $$
declare
  v_effort      global_segment_efforts%rowtype;
  v_reasons     text[] := '{}';
  v_prior_best  numeric;
  v_others      bigint;
  v_faster      bigint;
  v_need        bigint;
  v_top_places  bigint;
  v_account_at  timestamptz;
  v_run_start   timestamptz;
  v_prior_runs  bigint;
  v_age_days    integer;
begin
  select * into v_effort from global_segment_efforts where id = p_effort_id;
  if not found or not private.effort_counts_on_boards(v_effort.run_id, v_effort.state) then
    return v_reasons;
  end if;

  -- a. The runner's own best on this course from before this effort.
  select min(e.time_seconds) into v_prior_best
    from global_segment_efforts e
   where e.global_segment_id = v_effort.global_segment_id
     and e.user_id = v_effort.user_id
     and e.id <> v_effort.id
     and e.started_at < v_effort.started_at
     and private.effort_counts_on_boards(e.run_id, e.state);

  if v_prior_best is not null
     and v_effort.time_seconds
         <= v_prior_best * (1 - private.segment_effort_outlier_improvement_fraction()) then
    v_reasons := v_reasons || format(
      'Sudden improvement: %s%% faster than this runner''s earlier best on this course (%s s before, %s s now).',
      round((1 - v_effort.time_seconds / v_prior_best) * 100),
      round(v_prior_best, 1),
      round(v_effort.time_seconds, 1));
  end if;

  -- b. The account first: an established one cannot fire the rule. Earlier
  -- runs are counted only up to the threshold here.
  select u.created_at into v_account_at from auth.users u where u.id = v_effort.user_id;
  select r.started_at into v_run_start from runs r where r.id = v_effort.run_id;
  select count(*) into v_prior_runs
    from (
      select 1
        from runs r
       where r.user_id = v_effort.user_id
         and r.id <> v_effort.run_id
         and r.started_at < v_run_start
       limit private.segment_effort_outlier_few_prior_runs()
    ) p;
  v_age_days := floor(extract(epoch from (now() - v_account_at)) / 86400);

  if v_age_days >= private.segment_effort_outlier_new_account_days()
     and v_prior_runs >= private.segment_effort_outlier_few_prior_runs() then
    return v_reasons;
  end if;

  -- Other runners with a counting time strictly faster: the same number as
  -- those whose best is faster, read from the fast end of the course index.
  select count(distinct e.user_id) into v_faster
    from global_segment_efforts e
   where e.global_segment_id = v_effort.global_segment_id
     and e.user_id <> v_effort.user_id
     and e.time_seconds < v_effort.time_seconds
     and private.effort_counts_on_boards(e.run_id, e.state);

  -- The fewest other runners for which place v_faster + 1 is within the top
  -- share: ceil((others + 1) * f) >= v_faster + 1 exactly when
  -- others >= floor(v_faster / f). Count other runners only that far.
  v_need := greatest(
    private.segment_effort_outlier_min_runners()::bigint,
    floor(v_faster / private.segment_effort_outlier_top_fraction())::bigint);

  select count(*) into v_others
    from (
      select e.user_id
        from global_segment_efforts e
       where e.global_segment_id = v_effort.global_segment_id
         and e.user_id <> v_effort.user_id
         and private.effort_counts_on_boards(e.run_id, e.state)
       group by e.user_id
       limit v_need
    ) o;

  if v_others < v_need then
    return v_reasons;
  end if;

  -- The rule's place condition holds; read the exact figures the note names.
  select count(distinct e.user_id) into v_others
    from global_segment_efforts e
   where e.global_segment_id = v_effort.global_segment_id
     and e.user_id <> v_effort.user_id
     and private.effort_counts_on_boards(e.run_id, e.state);

  select count(*) into v_prior_runs
    from runs r
   where r.user_id = v_effort.user_id
     and r.id <> v_effort.run_id
     and r.started_at < v_run_start;

  v_top_places := ceil((v_others + 1) * private.segment_effort_outlier_top_fraction());

  if v_others >= private.segment_effort_outlier_min_runners()
     and v_faster + 1 <= v_top_places
     and (v_age_days < private.segment_effort_outlier_new_account_days()
          or v_prior_runs < private.segment_effort_outlier_few_prior_runs()) then
    v_reasons := v_reasons || format(
      'Top time from a new account: place %s of %s runners on this course, from an account %s days old with %s earlier runs.',
      v_faster + 1, v_others + 1, v_age_days, v_prior_runs);
  end if;

  return v_reasons;
end;
$$;

revoke execute on function private.segment_effort_outlier_reasons(uuid) from public, anon, authenticated;

-- ─── 3. the triggers only enqueue ─────────────────────────────────────────

create or replace function private.global_segment_efforts_outlier_check()
returns trigger
language plpgsql
security definer
set search_path = public, private, pg_temp
as $$
begin
  -- One primary-key insert, no read of any other row: nothing here can run
  -- long enough to meet a timeout. Even its failure never fails the write.
  begin
    insert into private.segment_effort_outlier_queue (effort_id)
    values (new.id)
    on conflict (effort_id) do nothing;
  exception when others then
    raise warning 'segment effort outlier check could not queue %: %', new.id, sqlerrm;
  end;
  return null;
end;
$$;

revoke execute on function private.global_segment_efforts_outlier_check() from public, anon, authenticated;

-- ─── 4. the sweep ─────────────────────────────────────────────────────────

create or replace function private.drain_segment_effort_outlier_queue(p_limit integer default 200)
returns integer
language plpgsql
security definer
set search_path = public, private, pg_temp
as $$
declare
  v_id    uuid;
  v_taken integer := 0;
begin
  for v_id in
    select q.effort_id
      from private.segment_effort_outlier_queue q
     order by q.queued_at, q.effort_id
     limit greatest(p_limit, 0)
       for update skip locked
  loop
    begin
      perform private.check_segment_effort_outlier(v_id);
    exception when others then
      -- The check is auxiliary: a failure costs this time its check, never
      -- the time. The effort is not touched.
      raise warning 'segment effort outlier check failed for %: %', v_id, sqlerrm;
    end;
    delete from private.segment_effort_outlier_queue where effort_id = v_id;
    v_taken := v_taken + 1;
  end loop;
  return v_taken;
end;
$$;

revoke execute on function private.drain_segment_effort_outlier_queue(integer) from public, anon, authenticated;

comment on function private.drain_segment_effort_outlier_queue(integer) is
  'Runs the automatic outlier check (decisions § 2641, § 2647) on up to p_limit queued park course times, '
  'oldest first, and removes them from the queue. A failing check raises a warning and never changes the time. '
  'Scheduled by pg_cron entry `segment-effort-outlier-sweep` (every minute). 20280112100000.';

-- Every minute: a time reaches the admin queue within a minute or two of
-- being scored, as near to the trigger's immediacy as pg_cron goes.
select cron.schedule(
  'segment-effort-outlier-sweep',
  '* * * * *',
  $$select private.drain_segment_effort_outlier_queue()$$
);
