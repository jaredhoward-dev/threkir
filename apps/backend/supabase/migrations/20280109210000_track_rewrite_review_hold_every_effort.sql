-- Track-rewrite review: hold every ok effort of a rewritten run, whether or
-- not it counts on a board at that moment, and keep the hold through the
-- re-score (issue #1455, decisions § 2631, amending 20280108180000 and
-- 20280108200000).
--
-- 1. The review held only efforts with a board place at the moment of the
--    rewrite (private.effort_counts_on_boards), and a new effort on a
--    rewritten run arrived held only when the run counted then
--    (private.run_counts_on_boards). A run that did not count at that
--    moment (a `manual` or other non-recorded import_provenance, or a ride)
--    kept its `ok` efforts; the re-score's ON CONFLICT DO UPDATE kept that
--    `ok` state and took the rewritten time, and putting the run back on the
--    boards (clearing the provenance, retyping the activity) published the
--    rewritten time. Whether a run counts is a property the owner, an
--    importer or a later rule can change at any time; the track's bytes are
--    what the review is about. So:
--      - private.runs_track_object_review holds every `ok` effort of the run;
--      - a new effort on a rewritten run is held whatever the run's current
--        standing, by an AFTER INSERT trigger
--        (private.global_segment_efforts_hold_rewritten, attached by
--        20280109210001 in place of the BEFORE INSERT trigger
--        global_segment_efforts_rewritten_track), logged as a system
--        decision and, for an effort that counts, revoking / notifying as
--        every other hold does (see below). AFTER,
--        not BEFORE, because the owner's insert policy checks the row as
--        written (`state = 'ok'`): the web fallback writer's row is accepted
--        and then held, instead of failing its batch with 42501;
--      - record_segment_match, on a rewritten run, holds any `ok` effort that
--        has never had a decision (no state log row) after its upsert. An
--        effort an admin restored to `ok` has a log row and is left alone;
--        one that slipped past the review (a pass that committed alongside
--        the upload, or a row from before this migration) is held before its
--        rewritten time can count.
--    Every hold goes through private.hold_rewritten_effort: an effort that
--    counts on boards before the hold goes through
--    private.set_segment_effort_state (revocation, month notices, the
--    runner's `effort_off_board`); one on a run that does not count earned
--    nothing and was never on a board, so it is set `under_review` directly
--    (the state log still records it, with the system decider) and the runner
--    is not told a time left a board it was never on.
--    Rejected: making private.run_counts_on_boards refuse a rewritten run.
--    There is no run-level "reviewed" state, and decisions are per effort
--    (an admin restores one time and excludes another), so a run-level rule
--    would either keep a restored time off the board or need a second
--    clearing path; it would also add a lookup to every board row. The
--    effort state is the one place every board, badge and notice reads.
--
-- 2. The review found the run with `r.track_url = new.name`. runs.track_url
--    is owner-writable (the `users own their runs` policy, full UPDATE grant)
--    and may be null, so with it cleared a rewrite matched no run and nothing
--    was held; restoring it re-queued the re-score. runs_track_url_path_shape
--    (20260621_001) pins a non-null track_url to `{user_id}/{run_id}.json.gz`,
--    so the run is now found from the path alone: its run id, and the user id
--    that must own it. A scored run's bytes are reviewed at that path whatever
--    its track_url says now.
--
-- ── Online safety (docs/backend/migration_locks.md) ──
-- Function DDL only; every existing signature is unchanged, so `create or
-- replace` keeps grants and attached triggers. The new trigger function is
-- attached in 20280109210001.

-- ─── 1. the one hold of a rewritten track ────────────────────────────────

create or replace function private.hold_rewritten_effort(p_effort_id uuid, p_reason text)
returns void
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_run_id uuid;
  v_state text;
begin
  select e.run_id, e.state into v_run_id, v_state
    from public.global_segment_efforts e
   where e.id = p_effort_id
   for update;
  if not found or v_state <> 'ok' then
    return;
  end if;

  if private.effort_counts_on_boards(v_run_id, v_state) then
    perform private.set_segment_effort_state(p_effort_id, 'under_review', p_reason);
  else
    update public.global_segment_efforts
       set state = 'under_review',
           state_reason = p_reason
     where id = p_effort_id;
  end if;
end;
$$;

revoke execute on function private.hold_rewritten_effort(uuid, text) from public, anon, authenticated;

-- ─── 1 + 2. an owner rewrite of a scored track ───────────────────────────
-- Body as 20280108200000 apart from the run lookup and the effort filter.

create or replace function private.runs_track_object_review()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_uid uuid := (select auth.uid());
  v_op text := coalesce(current_setting('storage.operation', true), '');
  v_run_id uuid;
  v_path_user text;
  v_extent_version text;
  v_hash_version text;
  v_scored_etag text;
  v_new_etag text := new.metadata ->> 'eTag';
  v_effort_id uuid;
begin
  -- A server write: no end-user JWT, and either not through storage-api at
  -- all, a plain upload by the service role (whose upsert keeps the old
  -- owner_id), or a write that names no owner. A signed upload names the
  -- token's owner and is reviewed.
  if v_uid is null
     and (v_op = ''
          or (v_op in ('storage.object.upload', 'storage.object.upload_update')
              and (select auth.role()) = 'service_role')
          or new.owner_id is null) then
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
  v_path_user := split_part(new.name, '/', 1);

  -- Found by the path, not by runs.track_url, which the owner can clear.
  select x.track_version, h.scored_version, h.scored_etag
    into v_extent_version, v_hash_version, v_scored_etag
    from public.runs r
    join public.run_track_extents x on x.run_id = r.id
    left join private.run_track_scored_hash h on h.run_id = r.id
   where r.id = v_run_id
     and r.user_id::text = v_path_user;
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

  -- Every ok effort, whether or not the run counts on a board right now.
  perform set_config('threkir.effort_state_system', 'on', true);
  for v_effort_id in
    select e.id
      from public.global_segment_efforts e
     where e.run_id = v_run_id
       and e.state = 'ok'
     order by e.id
  loop
    perform private.hold_rewritten_effort(
      v_effort_id,
      'This time is off the board while it is checked, because the run''s track was changed after the time was scored.');
  end loop;
  perform set_config('threkir.effort_state_system', '', true);

  return null;
end;
$$;

-- ─── 1. a new effort on a rewritten track ─────────────────────────────────

create or replace function private.global_segment_efforts_hold_rewritten()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_prev text := coalesce(current_setting('threkir.effort_state_system', true), '');
begin
  if not exists (
    select 1 from private.run_track_scored_hash h
     where h.run_id = new.run_id
       and h.rewritten_after_scoring_at is not null
  ) then
    return null;
  end if;

  perform set_config('threkir.effort_state_system', 'on', true);
  perform private.hold_rewritten_effort(
    new.id,
    'This time is off the board while it is checked, because it comes from a track that was changed after the run was first scored.');
  perform set_config('threkir.effort_state_system', v_prev, true);
  return null;
end;
$$;

revoke execute on function private.global_segment_efforts_hold_rewritten() from public, anon, authenticated;

-- ─── 1. the re-score keeps the hold ───────────────────────────────────────
-- Body as 20280108163636 apart from the hold after the upsert.

create or replace function public.record_segment_match(
  p_run_id uuid,
  p_track_version text,
  p_min_lat double precision,
  p_min_lng double precision,
  p_max_lat double precision,
  p_max_lng double precision,
  p_candidates uuid[],
  p_efforts jsonb
)
returns text
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_user_id uuid;
  v_track_url text;
  v_effort_id uuid;
begin
  if p_efforts is null or jsonb_typeof(p_efforts) <> 'array' then
    raise exception 'record_segment_match: p_efforts must be an array' using errcode = '22023';
  end if;

  select r.user_id, r.track_url into v_user_id, v_track_url
    from public.runs r
   where r.id = p_run_id
   for share;
  if not found then
    return 'missing';
  end if;

  if v_track_url is null
     or p_track_version is null
     or public.runs_track_object_version(v_track_url) is distinct from p_track_version then
    return 'stale';
  end if;

  insert into public.run_track_extents (run_id, track_version, min_lat, min_lng, max_lat, max_lng, scored_at)
  values (p_run_id, p_track_version, p_min_lat, p_min_lng, p_max_lat, p_max_lng, now())
  on conflict (run_id) do update
     set track_version = excluded.track_version,
         min_lat = excluded.min_lat,
         min_lng = excluded.min_lng,
         max_lat = excluded.max_lat,
         max_lng = excluded.max_lng,
         scored_at = excluded.scored_at;

  delete from public.global_segment_efforts e
   where e.run_id = p_run_id
     and e.global_segment_id = any (coalesce(p_candidates, '{}'::uuid[]))
     and not exists (
       select 1 from jsonb_array_elements(p_efforts) m
        where m ->> 'global_segment_id' = e.global_segment_id::text
     )
     and not private.global_segment_course_closed(e.global_segment_id)
     and e.state = 'ok';

  insert into public.global_segment_efforts
    (global_segment_id, run_id, user_id, time_seconds, started_at, matched_by)
  select gs.id, p_run_id, v_user_id, (m ->> 'time_seconds')::numeric, (m ->> 'started_at')::timestamptz,
         coalesce(m ->> 'matched_by', 'zone')
    from jsonb_array_elements(p_efforts) m
    join public.global_segments gs
      on gs.id = (m ->> 'global_segment_id')::uuid
     and gs.is_active = true
   where gs.id = any (coalesce(p_candidates, '{}'::uuid[]))
     and not private.global_segment_course_closed(gs.id)
  on conflict (global_segment_id, run_id) do update
     set time_seconds = excluded.time_seconds,
         started_at = excluded.started_at,
         matched_by = excluded.matched_by;

  -- A rewritten run: an ok effort nobody has decided on takes the hold (a
  -- conflicting row keeps its state above, so a hold the review missed would
  -- otherwise publish the rewritten time). A restored effort has a log row.
  if exists (
    select 1 from private.run_track_scored_hash h
     where h.run_id = p_run_id
       and h.rewritten_after_scoring_at is not null
  ) then
    perform set_config('threkir.effort_state_system', 'on', true);
    for v_effort_id in
      select e.id
        from public.global_segment_efforts e
       where e.run_id = p_run_id
         and e.state = 'ok'
         and not exists (
           select 1 from private.segment_effort_state_log l where l.effort_id = e.id
         )
       order by e.id
    loop
      perform private.hold_rewritten_effort(
        v_effort_id,
        'This time is off the board while it is checked, because the run''s track was changed after the time was scored.');
    end loop;
    perform set_config('threkir.effort_state_system', '', true);
  end if;

  return 'recorded';
end;
$$;
