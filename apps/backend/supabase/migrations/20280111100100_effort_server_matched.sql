-- A verified time is one the server's matcher wrote, stamped where it writes
-- (issue #1455, decisions § 2639, amends 20280111100000).
--
-- 20280111100000 read "the server pass saw this row" as created_at <=
-- run_track_extents.scored_at. That does not hold: record_segment_match only
-- deletes or updates efforts on the segments in p_candidates (those near the
-- run's track), and the owner's insert policy has no geometry check. An owner
-- who inserted a fast effort on a far-away course before the async pass ran
-- kept it through the pass, under an earlier created_at, and the board called
-- it verified.
--
-- 1. global_segment_efforts.server_matched_at: when a record_segment_match
--    pass last matched this effort from the stored track. Null for a row no
--    pass has matched (a web-fallback row on a course the matcher never
--    considered, a row written before this release, a tombstone restore).
--    A nullable column with no default: a catalog-only change, no rewrite.
--
-- 2. private.global_segment_efforts_keep_server_stamp(), BEFORE INSERT OR
--    UPDATE (attached by 20280111100101): a client role (anon,
--    authenticated) never sets the stamp. On INSERT it is forced null; on
--    UPDATE it keeps the stored value (clients hold no UPDATE grant today;
--    this holds if one is ever added). A trigger rather than a column-level
--    revoke, because authenticated holds a table-level INSERT grant, under
--    which a column revoke is a no-op.
--
-- 3. record_segment_match stamps server_matched_at = now() on every effort it
--    inserts or re-matches (the INSERT's column list and its ON CONFLICT DO
--    UPDATE set list gain the column). Nothing else in
--    20280109210000's body changes. A client row on a course the pass did
--    match is overwritten with the server's time and stamped, which is right:
--    the server matched that course on that track.
--
-- 4. private.effort_is_verified keys on server_matched_at is not null in
--    place of the created_at comparison; the run_track_extents join goes.
--    Otherwise 20280111100000's body.
--
-- Existing rows start unverified (null stamp) and are stamped by the
-- owner-approved re-score (decisions § 2621), as the mocked-fix rule already
-- required. No backfill: a backfill could not tell a fabricated row from a
-- matched one, which is the bug.
--
-- ── Online safety (docs/backend/migration_locks.md) ──
-- ADD COLUMN nullable without a default: ACCESS EXCLUSIVE for a catalog
-- change only, no scan or rewrite. Function DDL otherwise; the trigger is
-- attached in its own file.

-- ─── 1. the stamp ─────────────────────────────────────────────────────────

alter table public.global_segment_efforts
  add column server_matched_at timestamptz;

comment on column public.global_segment_efforts.server_matched_at is
  'When a record_segment_match pass last matched this effort from the stored track; null when no server pass has. Never set by a client (trigger). Decisions § 2639.';

-- ─── 2. a client never sets it ────────────────────────────────────────────

create or replace function private.global_segment_efforts_keep_server_stamp()
returns trigger
language plpgsql
security invoker
set search_path = public, pg_temp
as $$
begin
  if current_user in ('anon', 'authenticated') then
    if tg_op = 'UPDATE' then
      new.server_matched_at := old.server_matched_at;
    else
      new.server_matched_at := null;
    end if;
  end if;
  return new;
end;
$$;
revoke execute on function private.global_segment_efforts_keep_server_stamp() from public, anon, authenticated;

-- ─── 3. the matcher stamps what it matched ────────────────────────────────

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
    (global_segment_id, run_id, user_id, time_seconds, started_at, matched_by, server_matched_at)
  select gs.id, p_run_id, v_user_id, (m ->> 'time_seconds')::numeric, (m ->> 'started_at')::timestamptz,
         coalesce(m ->> 'matched_by', 'zone'), now()
    from jsonb_array_elements(p_efforts) m
    join public.global_segments gs
      on gs.id = (m ->> 'global_segment_id')::uuid
     and gs.is_active = true
   where gs.id = any (coalesce(p_candidates, '{}'::uuid[]))
     and not private.global_segment_course_closed(gs.id)
  on conflict (global_segment_id, run_id) do update
     set time_seconds = excluded.time_seconds,
         started_at = excluded.started_at,
         matched_by = excluded.matched_by,
         server_matched_at = excluded.server_matched_at;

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

-- ─── 4. verified means server-matched ─────────────────────────────────────

create or replace function private.effort_is_verified(p_effort_id uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(
    (select private.effort_counts_on_boards(e.run_id, e.state)
            and r.source in ('app', 'watch')
            and not (coalesce(r.metadata, '{}'::jsonb) ? 'import_provenance')
            and h.rewritten_after_scoring_at is null
            and e.server_matched_at is not null
       from public.global_segment_efforts e
       join public.runs r on r.id = e.run_id
       join private.run_track_scored_hash h on h.run_id = e.run_id
      where e.id = p_effort_id),
    false
  );
$$;
revoke execute on function private.effort_is_verified(uuid) from public, anon, authenticated;
grant execute on function private.effort_is_verified(uuid) to service_role;

comment on function private.effort_is_verified(uuid) is
  'True when a catalogue effort holds a board place, was recorded live by the app or a watch (no import provenance), was matched from the stored track by a mocked-fix-aware segment-match pass (server_matched_at), and its scored track was never rewritten by the owner. Decisions § 2639.';
