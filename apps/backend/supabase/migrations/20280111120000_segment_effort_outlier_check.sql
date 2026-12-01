-- An automatic outlier check on park course times that files a system report
-- for a person to look at, and never takes a time off the board by itself
-- (issue #1455, decisions § 2641; builds on § 2626, § 2634 and § 2635).
--
-- 1. reports takes a new reason, 'outlier', on the segment_effort target
--    only (reports_segment_effort_check now ties the target to its three
--    reasons). An outlier report names no reporter: reports_outlier_check
--    refuses a reporter_id or the signed-out flag on it, so a client's
--    direct insert through the "reporters insert their own reports" policy
--    (which must name the caller) can never file one, and the admin queue
--    can tell "the system filed this" from "the reporter deleted their
--    account" by the reason alone.
--
-- 2. Two transparent rules, each a named constant (no model, no weights):
--
--    a. Sudden improvement. The time is at most
--       (1 - private.segment_effort_outlier_improvement_fraction()) of the
--       runner's own best on that course from before this effort started,
--       counting only times that count on the boards. 0.30: a time 30 %
--       faster than the runner's own earlier best on the same course.
--
--    b. A top time from a new account. Among the best times of every other
--       runner whose time counts on the boards for that course (at least
--       private.segment_effort_outlier_min_runners(), 20, of them), the time
--       ranks within the fastest private.segment_effort_outlier_top_fraction()
--       (1 %, rounded up, so at least first place), and the account is
--       younger than private.segment_effort_outlier_new_account_days() (30)
--       or has fewer than private.segment_effort_outlier_few_prior_runs() (5)
--       runs that started before this one.
--
--    private.segment_effort_outlier_reasons(effort) returns the sentences of
--    the rules that fire (empty when none, or when the time does not count
--    on the boards). It only reads.
--
-- 3. private.check_segment_effort_outlier(effort) files one 'outlier'
--    report on the effort with those sentences as its note, unless one is
--    already pending for it, and returns the report id (null otherwise).
--    It never calls private.set_segment_effort_state and never updates the
--    effort: the time stays on the board until an admin decides on the
--    effort panel the queue already links (20280109230000 § 4). A null
--    reporter never counts towards flag_segment_effort's threshold (only
--    vetted reporters do, 20280110140002) nor auto_hide_target's (which
--    ignores segment_effort), so the report cannot hold the time indirectly
--    either.
--
-- 4. AFTER INSERT, and AFTER UPDATE OF time_seconds when the time got
--    faster (a re-score's upsert), on global_segment_efforts. Named to sort
--    after the tombstone, hold and log triggers, so it reads the state they
--    left: a held or excluded time is already a person's job and is skipped.
--    A failure in the check is caught and raised as a WARNING: the check
--    must never lose a scored time.
--
-- Existing efforts are not swept: only times scored from now on are checked.
-- An operator can run private.check_segment_effort_outlier on an older one.
--
-- ── Online safety (docs/backend/migration_locks.md) ──
-- The three constraints are added NOT VALID (an instant catalog change under
-- ACCESS EXCLUSIVE on reports); 20280111120001 validates them in its own
-- transaction. The triggers take a SHARE ROW EXCLUSIVE lock on
-- global_segment_efforts for the instant of the catalog change. Everything
-- else is function DDL.

-- ─── 1. the reason ────────────────────────────────────────────────────────

alter table reports drop constraint reports_reason_check;
alter table reports
  add constraint reports_reason_check
  check (reason in (
    'spam', 'harassment', 'inappropriate', 'impersonation', 'other', 'organiser_dispute',
    'course_hazard', 'course_closure', 'course_off_trail', 'land_manager_request',
    'rights_holder_request', 'questionable_data', 'appeal', 'outlier'
  ))
  not valid;

alter table reports drop constraint reports_segment_effort_check;
alter table reports
  add constraint reports_segment_effort_check
  check ((target_kind = 'segment_effort') = (reason in ('questionable_data', 'appeal', 'outlier')))
  not valid;

alter table reports
  add constraint reports_outlier_check
  check (reason <> 'outlier' or (reporter_id is null and not signed_out))
  not valid;

-- ─── 2. the thresholds, each in one place ─────────────────────────────────

create or replace function private.segment_effort_outlier_improvement_fraction()
returns numeric
language sql
immutable
set search_path = ''
as $$
  -- How much faster than the runner's own earlier best on the course a time
  -- must be to go to review. Decisions § 2641.
  select 0.30::numeric;
$$;

create or replace function private.segment_effort_outlier_top_fraction()
returns numeric
language sql
immutable
set search_path = ''
as $$
  -- The fastest share of a course's runners a new account's time must reach
  -- to go to review (rounded up, so at least first place). Decisions § 2641.
  select 0.01::numeric;
$$;

create or replace function private.segment_effort_outlier_min_runners()
returns integer
language sql
immutable
set search_path = ''
as $$
  -- Other runners with a board time a course needs before the top-share
  -- rule applies. Decisions § 2641.
  select 20;
$$;

create or replace function private.segment_effort_outlier_new_account_days()
returns integer
language sql
immutable
set search_path = ''
as $$
  -- An account younger than this many days is new. Decisions § 2641.
  select 30;
$$;

create or replace function private.segment_effort_outlier_few_prior_runs()
returns integer
language sql
immutable
set search_path = ''
as $$
  -- Fewer runs than this before the effort's run make an account new.
  -- Decisions § 2641.
  select 5;
$$;

revoke execute on function private.segment_effort_outlier_improvement_fraction() from public, anon, authenticated;
revoke execute on function private.segment_effort_outlier_top_fraction() from public, anon, authenticated;
revoke execute on function private.segment_effort_outlier_min_runners() from public, anon, authenticated;
revoke execute on function private.segment_effort_outlier_new_account_days() from public, anon, authenticated;
revoke execute on function private.segment_effort_outlier_few_prior_runs() from public, anon, authenticated;

-- ─── 2. the rules ─────────────────────────────────────────────────────────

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

  -- b. Every other runner's best on this course that counts on the boards.
  select count(*), count(*) filter (where b.best < v_effort.time_seconds)
    into v_others, v_faster
    from (
      select e.user_id, min(e.time_seconds) as best
        from global_segment_efforts e
       where e.global_segment_id = v_effort.global_segment_id
         and e.user_id <> v_effort.user_id
         and private.effort_counts_on_boards(e.run_id, e.state)
       group by e.user_id
    ) b;

  v_top_places := ceil((v_others + 1) * private.segment_effort_outlier_top_fraction());

  if v_others >= private.segment_effort_outlier_min_runners()
     and v_faster + 1 <= v_top_places then
    select u.created_at into v_account_at from auth.users u where u.id = v_effort.user_id;
    select r.started_at into v_run_start from runs r where r.id = v_effort.run_id;
    select count(*) into v_prior_runs
      from runs r
     where r.user_id = v_effort.user_id
       and r.id <> v_effort.run_id
       and r.started_at < v_run_start;
    v_age_days := floor(extract(epoch from (now() - v_account_at)) / 86400);

    if v_age_days < private.segment_effort_outlier_new_account_days()
       or v_prior_runs < private.segment_effort_outlier_few_prior_runs() then
      v_reasons := v_reasons || format(
        'Top time from a new account: place %s of %s runners on this course, from an account %s days old with %s earlier runs.',
        v_faster + 1, v_others + 1, v_age_days, v_prior_runs);
    end if;
  end if;

  return v_reasons;
end;
$$;

revoke execute on function private.segment_effort_outlier_reasons(uuid) from public, anon, authenticated;

-- ─── 3. filing the system report ──────────────────────────────────────────

create or replace function private.check_segment_effort_outlier(p_effort_id uuid)
returns uuid
language plpgsql
security definer
set search_path = public, private, pg_temp
as $$
declare
  v_reasons   text[];
  v_report_id uuid;
begin
  if exists (
    select 1 from reports r
     where r.target_kind = 'segment_effort'
       and r.target_id = p_effort_id
       and r.reason = 'outlier'
       and r.status = 'pending'
  ) then
    return null;
  end if;

  v_reasons := private.segment_effort_outlier_reasons(p_effort_id);
  if coalesce(array_length(v_reasons, 1), 0) = 0 then
    return null;
  end if;

  -- A report only. The effort's state is not touched here or anywhere this
  -- report reaches: an admin decides on the effort panel.
  insert into reports (reporter_id, target_kind, target_id, reason, notes)
  values (null, 'segment_effort', p_effort_id, 'outlier',
          'Automatic check. ' || array_to_string(v_reasons, ' '))
  returning id into v_report_id;

  return v_report_id;
end;
$$;

revoke execute on function private.check_segment_effort_outlier(uuid) from public, anon, authenticated;

-- ─── 4. the triggers ──────────────────────────────────────────────────────

create or replace function private.global_segment_efforts_outlier_check()
returns trigger
language plpgsql
security definer
set search_path = public, private, pg_temp
as $$
begin
  begin
    perform private.check_segment_effort_outlier(new.id);
  exception when others then
    raise warning 'segment effort outlier check failed for %: %', new.id, sqlerrm;
  end;
  return null;
end;
$$;

revoke execute on function private.global_segment_efforts_outlier_check() from public, anon, authenticated;

drop trigger if exists global_segment_efforts_outlier_check on public.global_segment_efforts;
create trigger global_segment_efforts_outlier_check
  after insert on public.global_segment_efforts
  for each row
  when (new.state = 'ok')
  execute function private.global_segment_efforts_outlier_check();

drop trigger if exists global_segment_efforts_outlier_recheck on public.global_segment_efforts;
create trigger global_segment_efforts_outlier_recheck
  after update of time_seconds on public.global_segment_efforts
  for each row
  when (new.state = 'ok' and new.time_seconds < old.time_seconds)
  execute function private.global_segment_efforts_outlier_check();
