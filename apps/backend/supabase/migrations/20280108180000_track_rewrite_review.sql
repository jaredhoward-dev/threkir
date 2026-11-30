-- A scored track rewritten by its owner puts the run's board times under
-- review (issue #1455 Phase 3, decisions § 2631).
--
-- The owner can write any object under `{uid}/` in the `runs` bucket, and the
-- track path never changes (20260621_001), so a rewrite in place used to be
-- re-scored like a fresh recording: a hand-edited track took the place the
-- recorded one had, or a place it never had. Nothing kept what was scored.
--
-- 1. private.run_track_scored_hash keeps, per run, the Storage version that
--    the last scoring pass read (run_track_extents.track_version) and the
--    object's eTag at that version (storage-api's MD5 of the stored bytes),
--    written by an AFTER trigger on run_track_extents, so record_segment_match
--    is not touched. A private table, not a runs or run_track_extents column:
--    no client role may read it, and a public column would need gen:types and
--    the Dart generator for nothing a client uses.
--
-- 2. private.runs_track_object_review(), AFTER INSERT OR UPDATE on
--    storage.objects (attached by 20280108180001): when an END USER (a
--    non-null auth.uid(), i.e. a write made with the owner's JWT) writes new
--    bytes to the canonical track path of a run that has been scored, and the
--    new eTag is not the scored one, it
--      - stamps rewritten_after_scoring_at on the run's hash row (sticky), and
--      - sets every `ok` effort of that run that holds a board place
--        (private.effort_counts_on_boards) to `under_review`, with a reason
--        naming the track change.
--    The state log trigger (20280108154723) records each change; decided_by
--    is null there, a system decision, because the owner's upload is what
--    triggered the review, not who decided it (the log function below reads
--    a transaction-local flag this function sets around its update).
--    Not reviewed: the first upload of a run (no scoring pass yet), a
--    re-upload of the same bytes (mobile sync re-sends the gzip of the same
--    track and gets the same MD5), and service-role writes (the job worker's
--    health-data HR erase and Strava re-sync; the server wrote those bytes).
--    A missing eTag on either side counts as a change. For a run scored
--    before this migration (no hash row), an in-place update compares
--    against the replaced object's eTag when that object was the scored
--    version; anything else counts as a change.
--    The existing enqueue trigger still queues a re-score, which runs:
--    record_segment_match keeps a non-ok row's state and takes the new time
--    (20280108163636), so the reviewer sees the time the new bytes give.
--    A failure here fails the upload rather than being swallowed: a review
--    silently skipped would let the re-score publish the rewritten time.
--
-- 3. private.global_segment_efforts_rewritten_track(), BEFORE INSERT on
--    global_segment_efforts (attached by 20280108180003): a NEW effort on a
--    run whose scored track was rewritten by its owner, and which would hold
--    a board place, is inserted `under_review`, so a rewrite cannot add a
--    course the recorded track never ran. On the re-match of an effort that
--    already exists the proposed row is discarded by ON CONFLICT DO UPDATE,
--    so an existing effort keeps its state.
--
-- ── Online safety (docs/backend/migration_locks.md) ──
-- CREATE TABLE on a new private table and function DDL only; the triggers are
-- attached in their own files so no transaction holds two hot tables. The new
-- table starts empty: no backfill (the in-place fallback in 2 covers runs
-- scored before this release).

-- ─── 1. what was scored ───────────────────────────────────────────────────

create table private.run_track_scored_hash (
  run_id                     uuid primary key references public.runs(id) on delete cascade,
  scored_version             text not null,
  scored_etag                text,
  rewritten_after_scoring_at timestamptz
);

revoke all on private.run_track_scored_hash from public, anon, authenticated;
grant select on private.run_track_scored_hash to service_role;

comment on table private.run_track_scored_hash is
  'Per run: the Storage version and eTag of the track bytes the last segment-match pass scored, and when the owner first rewrote a scored track (sticky). Not readable by anon or authenticated. Decisions § 2631.';

create or replace function private.run_track_extents_keep_scored_hash()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  insert into private.run_track_scored_hash (run_id, scored_version, scored_etag)
  select new.run_id, new.track_version, o.metadata ->> 'eTag'
    from public.runs r
    join storage.objects o
      on o.bucket_id = 'runs'
     and o.name = r.track_url
   where r.id = new.run_id
     and coalesce(o.version, o.id::text) = new.track_version
  on conflict (run_id) do update
     set scored_version = excluded.scored_version,
         scored_etag = excluded.scored_etag;
  return null;
end;
$$;

revoke execute on function private.run_track_extents_keep_scored_hash() from public, anon, authenticated;

-- ─── 2. an owner rewrite of a scored track ────────────────────────────────

create or replace function private.runs_track_object_review()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_uid uuid := (select auth.uid());
  v_run_id uuid;
  v_extent_version text;
  v_hash_version text;
  v_scored_etag text;
  v_new_etag text := new.metadata ->> 'eTag';
begin
  if v_uid is null then
    return null;
  end if;
  if tg_op = 'UPDATE'
     and new.name is not distinct from old.name
     and coalesce(new.version, new.id::text) is not distinct from coalesce(old.version, old.id::text) then
    return null;
  end if;

  v_run_id := substring(new.name from
    '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})\.json\.gz$')::uuid;
  if v_run_id is null then
    return null;
  end if;

  select x.track_version, h.scored_version, h.scored_etag
    into v_extent_version, v_hash_version, v_scored_etag
    from public.runs r
    join public.run_track_extents x on x.run_id = r.id
    left join private.run_track_scored_hash h on h.run_id = r.id
   where r.id = v_run_id
     and r.track_url = new.name;
  if not found then
    return null;
  end if;

  if v_hash_version is null
     and tg_op = 'UPDATE'
     and coalesce(old.version, old.id::text) = v_extent_version then
    v_scored_etag := old.metadata ->> 'eTag';
  end if;

  if v_new_etag is not null and v_new_etag = v_scored_etag then
    return null;
  end if;

  insert into private.run_track_scored_hash as h (run_id, scored_version, scored_etag, rewritten_after_scoring_at)
  values (v_run_id, v_extent_version, v_scored_etag, now())
  on conflict (run_id) do update
     set rewritten_after_scoring_at = coalesce(h.rewritten_after_scoring_at, now());

  perform set_config('threkir.effort_state_system', 'on', true);
  update public.global_segment_efforts e
     set state = 'under_review',
         state_reason = 'This time is off the board while it is checked, because the run''s track was changed after the time was scored.'
   where e.run_id = v_run_id
     and private.effort_counts_on_boards(e.run_id, e.state);
  perform set_config('threkir.effort_state_system', '', true);

  return null;
end;
$$;

revoke execute on function private.runs_track_object_review() from public, anon, authenticated;

-- The state log records a system decision as null. Body as 20280108154723
-- apart from decided_by.
create or replace function private.log_segment_effort_state()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  insert into private.segment_effort_state_log (effort_id, old_state, new_state, reason, decided_by)
  values (
    new.id,
    case when tg_op = 'UPDATE' then old.state end,
    new.state,
    new.state_reason,
    case when current_setting('threkir.effort_state_system', true) = 'on' then null
         else (select auth.uid()) end
  );
  return null;
end;
$$;

-- ─── 3. a new effort on a rewritten track ─────────────────────────────────

create or replace function private.global_segment_efforts_rewritten_track()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  if new.state = 'ok'
     and exists (
       select 1 from private.run_track_scored_hash h
        where h.run_id = new.run_id
          and h.rewritten_after_scoring_at is not null
     )
     and private.run_counts_on_boards(new.run_id) then
    new.state := 'under_review';
    new.state_reason := 'This time is off the board while it is checked, because it comes from a track that was changed after the run was first scored.';
  end if;
  return new;
end;
$$;

revoke execute on function private.global_segment_efforts_rewritten_track() from public, anon, authenticated;
