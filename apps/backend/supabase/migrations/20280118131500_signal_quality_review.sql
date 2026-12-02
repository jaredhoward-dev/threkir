-- Signal-quality enforcement: a flag the detector version names puts a run's
-- park course times under review for a person to decide, behind a default-off
-- gate (issue #1455 Phase 3, decisions § 2694, follows § 2640, § 2650,
-- § 2653).
--
-- § 2640 logged the findings and said enforcement, once tuned, routes a flag
-- to `under_review`, never to `excluded`. This is that path; nothing changes
-- until both of these hold:
--   * the detector version's review set (segment-match/signal_quality.ts,
--     SIGNAL_QUALITY_REVIEW_FLAGS) names the flag. Version 1 names none,
--     because its thresholds are untuned: a flag goes in the set only in a
--     new version whose thresholds were tuned on the logged tracks.
--   * the `park_course_signal_quality_review` gate in private.feature_flags
--     is on. Seeded off here and declared off in ops/prod_config.json; turning
--     it on is an owner + counsel decision (automated holds shown to runners,
--     DSA statement of reasons), recorded as a pre-deploy item.
--
-- 1. The gate, seeded off.
--
-- 2. reports gains the `signal_quality` reason, a segment_effort reason like
--    `outlier`, filed by the system alone (reporter null, not signed out).
--    Each held time files one, so a person reviews it without the runner
--    having to appeal first; one pending per effort.
--
-- 3. public.review_run_signal_quality(run, track_version, detector_version,
--    review_flags): segment-match's call after record_run_signal_quality
--    stored the row, service role only. It reads the flags from the STORED
--    row for those bytes and that version (the caller's list only narrows
--    them to the version's review set), so it cannot hold a run on flags the
--    log does not carry. Returns 'disabled' (gate off), 'missing', 'stale'
--    (the bytes or the stored row moved under the pass), 'none' (no stored
--    flag is in the review set, or no time to hold), or 'held'.
--    It holds every `ok` effort of the run that has never had a decision (no
--    state log row), as record_segment_match does for a rewritten track, so
--    a time a person already restored is never held again: a review clears a
--    time for good. A time that counts on a board goes through
--    private.set_segment_effort_state (awards revoked, month notices, the
--    runner's `effort_off_board`) and gets the system report; one on a run
--    that does not count (a ride, a manual import) is set `under_review`
--    directly, so retyping the run later cannot publish it, and files no
--    report for a time no board shows. All as a system decision
--    (threkir.effort_state_system on: null decider in the log).
--
-- Locks (docs/backend/migration_locks.md): `reports` is not a high-volume
-- table, but the three constraints still land NOT VALID (ACCESS EXCLUSIVE for
-- a catalog flip, no scan) and are validated by 20280118131501 in its own
-- transaction. Nothing touches global_segment_efforts or runs. The flag row
-- is one insert into a tiny table; the rest is new functions.

-- ─── 1. the gate ──────────────────────────────────────────────────────────

insert into private.feature_flags (name, enabled)
values ('park_course_signal_quality_review', false)
on conflict (name) do nothing;

create or replace function private.signal_quality_review_enabled()
returns boolean
language sql
stable
security definer
set search_path = public, private, pg_temp
as $$
  select coalesce(
    (select f.enabled from private.feature_flags f where f.name = 'park_course_signal_quality_review'),
    false
  );
$$;

revoke execute on function private.signal_quality_review_enabled() from public, anon, authenticated;

-- ─── 2. the report reason ─────────────────────────────────────────────────

alter table reports drop constraint reports_reason_check;
alter table reports
  add constraint reports_reason_check
  check (reason in (
    'spam', 'harassment', 'inappropriate', 'impersonation', 'other', 'organiser_dispute',
    'course_hazard', 'course_closure', 'course_off_trail', 'land_manager_request',
    'rights_holder_request', 'questionable_data', 'appeal', 'outlier', 'signal_quality'
  ))
  not valid;

alter table reports drop constraint reports_segment_effort_check;
alter table reports
  add constraint reports_segment_effort_check
  check ((target_kind = 'segment_effort') = (reason in ('questionable_data', 'appeal', 'outlier', 'signal_quality')))
  not valid;

alter table reports
  add constraint reports_signal_quality_check
  check (reason <> 'signal_quality' or (reporter_id is null and not signed_out))
  not valid;

-- ─── 3. the review ────────────────────────────────────────────────────────

-- The one sentence the runner reads on the held time. The card offers "Ask
-- for a review" beside it.
create or replace function private.signal_quality_hold_reason()
returns text
language sql
immutable
set search_path = ''
as $$
  select 'This time is off the board while a person checks it, because the run''s GPS recording looked unusual.'::text;
$$;

revoke execute on function private.signal_quality_hold_reason() from public, anon, authenticated;

create or replace function public.review_run_signal_quality(
  p_run_id uuid,
  p_track_version text,
  p_detector_version integer,
  p_review_flags text[]
)
returns text
language plpgsql
security definer
set search_path = public, private, pg_temp
as $$
declare
  v_track_url text;
  v_flags     text[];
  v_effort_id uuid;
  v_state     text;
  v_counts    boolean;
  v_prev      text := coalesce(current_setting('threkir.effort_state_system', true), '');
  v_held      integer := 0;
begin
  if not private.signal_quality_review_enabled() then
    return 'disabled';
  end if;

  select r.track_url into v_track_url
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

  -- The stored row for these bytes and this version, never the caller's list
  -- alone. A row another pass replaced in between reads as stale.
  select array(
           select f from unnest(q.flags) f
            where f = any (coalesce(p_review_flags, '{}'::text[]))
            order by f)
    into v_flags
    from private.run_signal_quality q
   where q.run_id = p_run_id
     and q.track_version = p_track_version
     and q.detector_version = p_detector_version;
  if not found then
    return 'stale';
  end if;
  if coalesce(array_length(v_flags, 1), 0) = 0 then
    return 'none';
  end if;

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
    select e.state into v_state
      from public.global_segment_efforts e
     where e.id = v_effort_id
       for update;
    if not found or v_state <> 'ok' then
      continue;
    end if;

    v_counts := private.effort_counts_on_boards(p_run_id, v_state);
    if v_counts then
      perform private.set_segment_effort_state(v_effort_id, 'under_review', private.signal_quality_hold_reason());
      if not exists (
        select 1 from reports r
         where r.target_kind = 'segment_effort'
           and r.target_id = v_effort_id
           and r.reason = 'signal_quality'
           and r.status = 'pending'
      ) then
        insert into reports (reporter_id, target_kind, target_id, reason, notes)
        values (null, 'segment_effort', v_effort_id, 'signal_quality',
                format('Automatic signal-quality check, detector version %s: %s. The findings are on /admin/signal-quality.',
                       p_detector_version, array_to_string(v_flags, ', ')));
      end if;
    else
      update public.global_segment_efforts
         set state = 'under_review',
             state_reason = private.signal_quality_hold_reason()
       where id = v_effort_id;
    end if;
    v_held := v_held + 1;
  end loop;
  perform set_config('threkir.effort_state_system', v_prev, true);

  return case when v_held > 0 then 'held' else 'none' end;
end;
$$;

revoke execute on function public.review_run_signal_quality(uuid, text, integer, text[])
  from public, anon, authenticated;
grant execute on function public.review_run_signal_quality(uuid, text, integer, text[])
  to service_role;

comment on function public.review_run_signal_quality(uuid, text, integer, text[]) is
  'segment-match: while the park_course_signal_quality_review gate is on, holds every undecided ok effort of a run under_review when its stored signal-quality row carries a flag in the detector version''s review set, filing a system signal_quality report for each time that counts on a board. Service role only. Decisions § 2694.';
