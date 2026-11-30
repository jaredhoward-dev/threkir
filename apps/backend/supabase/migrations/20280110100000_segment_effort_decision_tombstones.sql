-- A decision on a catalogue effort outlives the run it was on, but not the
-- account (issue #1455, decisions § 2636, follows § 2626 and § 2631).
--
-- A non-ok effort (excluded or under review) cannot be deleted by its owner
-- (the delete policy covers only `ok` rows, 20280108154723), but deleting the
-- RUN cascades the effort away, and its decision log
-- (private.segment_effort_state_log) with it. The same activity uploaded or
-- imported again then scored a fresh `ok` effort with no trace of the
-- decision.
--
-- 1. private.segment_effort_decision_tombstones keeps, per deleted non-ok
--    effort: the runner, the segment, the effort's start and time, its state
--    and reason, when it was decided (the latest log row, read before the
--    cascade removes it) and when it was deleted. No run id (the run is
--    gone), no decider. Written by a BEFORE DELETE trigger on
--    global_segment_efforts (BEFORE, because the log's own cascade is an
--    AFTER trigger that fires first among the AFTER triggers and would leave
--    nothing to read).
--
-- 2. Erasure wins. The tombstone cascades with the account (auth.users) and
--    with the catalogue segment, and the trigger writes nothing when the
--    account or the segment is already gone in the same statement, so the
--    account-deletion cascade neither leaves a tombstone nor fails on one.
--
-- 3. A new effort for the same runner and segment whose start is within
--    private.segment_effort_tombstone_start_tolerance() (60 s) and whose time
--    is within private.segment_effort_tombstone_time_tolerance() (2 s) of a
--    tombstone takes the tombstone's state, by an AFTER INSERT trigger
--    (AFTER, so the owner's insert policy checks the row as the web fallback
--    writer sent it, as global_segment_efforts_hold_rewritten does). It is a
--    system decision (threkir.effort_state_system on, null decider), through
--    private.set_segment_effort_state when the effort counts on boards
--    (revocation, month notices, the runner's notice) and a direct update
--    otherwise (the state log records it either way), with a reason that
--    names the earlier decision's date and repeats its reason. The tombstone
--    is then deleted: the decision lives on the new effort and its log again,
--    so an admin restore of the new effort is not undone by a later upload.
--    The trigger is named to fire before global_segment_efforts_hold_rewritten
--    (row triggers fire in name order), and both re-read the row's state
--    under a row lock, so whichever runs second leaves a non-ok row alone.
--
-- Service-role only: no grant to anon or authenticated; the functions are
-- SECURITY DEFINER with a pinned search_path and revoked from client roles.
--
-- ── Online safety (docs/backend/migration_locks.md) ──
-- The table is new and empty: its foreign keys take SHARE ROW EXCLUSIVE on
-- auth.users and global_segments for an instant and scan only the empty
-- table. The two CREATE TRIGGERs take SHARE ROW EXCLUSIVE on
-- global_segment_efforts, no scan, held to this file's commit. Drop-then-
-- create, so a re-run ends in the same state.

-- ─── 1. the table ─────────────────────────────────────────────────────────

create table if not exists private.segment_effort_decision_tombstones (
  id                 bigint generated always as identity primary key,
  user_id            uuid not null references auth.users(id) on delete cascade,
  global_segment_id  uuid not null references public.global_segments(id) on delete cascade,
  started_at         timestamptz not null,
  time_seconds       numeric not null,
  state              text not null check (state in ('excluded', 'under_review')),
  reason             text not null check (char_length(reason) between 1 and 500),
  decided_at         timestamptz not null,
  deleted_at         timestamptz not null default now()
);

create index if not exists segment_effort_decision_tombstones_match
  on private.segment_effort_decision_tombstones (user_id, global_segment_id, started_at);

create index if not exists segment_effort_decision_tombstones_segment
  on private.segment_effort_decision_tombstones (global_segment_id);

revoke all on private.segment_effort_decision_tombstones from public, anon, authenticated;
grant select, delete on private.segment_effort_decision_tombstones to service_role;

comment on table private.segment_effort_decision_tombstones is
  'A non-ok catalogue effort''s decision (state, reason, decided_at) kept past the deletion of its run, keyed by runner, segment, start and time, so the same activity uploaded again takes the decision back. Cascades with the account and the segment; deleted when applied. Not readable by anon or authenticated. Decisions § 2636.';

-- ─── 3. the match tolerances, in one place ────────────────────────────────

create or replace function private.segment_effort_tombstone_start_tolerance()
returns interval
language sql
immutable
set search_path = ''
as $$
  -- How far apart two starts may be and still be the same effort: an
  -- importer or the matcher can place the start a few fixes differently.
  -- Decisions § 2636.
  select interval '60 seconds';
$$;

revoke execute on function private.segment_effort_tombstone_start_tolerance() from public, anon, authenticated;

create or replace function private.segment_effort_tombstone_time_tolerance()
returns numeric
language sql
immutable
set search_path = ''
as $$
  -- How far apart two efforts' times (seconds) may be and still be the same
  -- effort. Decisions § 2636.
  select 2::numeric;
$$;

revoke execute on function private.segment_effort_tombstone_time_tolerance() from public, anon, authenticated;

-- ─── 1, 2. a deleted non-ok effort leaves a tombstone ─────────────────────

create or replace function private.global_segment_efforts_keep_decision()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_decided_at timestamptz;
begin
  -- Account or segment deletion: erasure wins, and a tombstone would point
  -- at a row this statement already removed.
  if not exists (select 1 from auth.users u where u.id = old.user_id)
     or not exists (select 1 from public.global_segments gs where gs.id = old.global_segment_id) then
    return old;
  end if;

  select max(l.decided_at) into v_decided_at
    from private.segment_effort_state_log l
   where l.effort_id = old.id;

  insert into private.segment_effort_decision_tombstones
    (user_id, global_segment_id, started_at, time_seconds, state, reason, decided_at)
  values (
    old.user_id,
    old.global_segment_id,
    old.started_at,
    old.time_seconds,
    old.state,
    left(coalesce(nullif(btrim(old.state_reason), ''), 'This time was set aside.'), 500),
    coalesce(v_decided_at, now())
  );
  return old;
end;
$$;

revoke execute on function private.global_segment_efforts_keep_decision() from public, anon, authenticated;

-- ─── 3. the same effort uploaded again takes the decision back ───────────

create or replace function private.global_segment_efforts_apply_decision_tombstone()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_prev text := coalesce(current_setting('threkir.effort_state_system', true), '');
  v_tomb private.segment_effort_decision_tombstones%rowtype;
  v_run_id uuid;
  v_state text;
  v_reason text;
begin
  select t.* into v_tomb
    from private.segment_effort_decision_tombstones t
   where t.user_id = new.user_id
     and t.global_segment_id = new.global_segment_id
     and t.started_at between new.started_at - private.segment_effort_tombstone_start_tolerance()
                          and new.started_at + private.segment_effort_tombstone_start_tolerance()
     and abs(t.time_seconds - new.time_seconds) <= private.segment_effort_tombstone_time_tolerance()
   order by (t.state = 'excluded') desc,
            abs(extract(epoch from (t.started_at - new.started_at))),
            t.id
   limit 1
   for update;
  if not found then
    return null;
  end if;

  select e.run_id, e.state into v_run_id, v_state
    from public.global_segment_efforts e
   where e.id = new.id
   for update;
  if not found or v_state <> 'ok' then
    return null;
  end if;

  v_reason := format(
    'This time keeps the decision made on %s about the same time on a deleted run: %s',
    to_char(v_tomb.decided_at at time zone 'UTC', 'YYYY-MM-DD'),
    v_tomb.reason);
  if char_length(v_reason) > 500 then
    v_reason := left(v_reason, 499) || '…';
  end if;

  perform set_config('threkir.effort_state_system', 'on', true);
  if private.effort_counts_on_boards(v_run_id, v_state) then
    perform private.set_segment_effort_state(new.id, v_tomb.state, v_reason);
  else
    update public.global_segment_efforts
       set state = v_tomb.state,
           state_reason = v_reason
     where id = new.id;
  end if;
  perform set_config('threkir.effort_state_system', v_prev, true);

  delete from private.segment_effort_decision_tombstones where id = v_tomb.id;
  return null;
end;
$$;

revoke execute on function private.global_segment_efforts_apply_decision_tombstone() from public, anon, authenticated;

-- ─── triggers ─────────────────────────────────────────────────────────────

drop trigger if exists global_segment_efforts_keep_decision on public.global_segment_efforts;
create trigger global_segment_efforts_keep_decision
  before delete on public.global_segment_efforts
  for each row
  when (old.state <> 'ok')
  execute function private.global_segment_efforts_keep_decision();

drop trigger if exists global_segment_efforts_apply_decision_tombstone on public.global_segment_efforts;
create trigger global_segment_efforts_apply_decision_tombstone
  after insert on public.global_segment_efforts
  for each row
  when (new.state = 'ok')
  execute function private.global_segment_efforts_apply_decision_tombstone();
