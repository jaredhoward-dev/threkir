-- Signal-quality findings per scored run, LOG-ONLY (issue #1455 Phase 3,
-- decisions § 2640).
--
-- segment-match computes, for each run it scores against at least one
-- catalogue segment, what the stored track says about its own signal: the
-- per-fix accuracy, the receiver's satellite summary (`metadata.gnss_signal`),
-- cadence against speed, how regular the timestamps are and how straight the
-- line is (`segment-match/signal_quality.ts`). The thresholds behind its
-- flags have no primary source, so the findings are only stored here to tune
-- them on real tracks; nothing reads them to change an effort, its state, a
-- board, a record or a badge.
--
-- Service-role only, in the `private` schema: no client role holds a grant
-- and PostgREST does not expose the schema. The runner cannot see the row,
-- deliberately, while it is unenforced and untuned (a flag the runner can
-- neither act on nor contest is noise). Keyed by run: one row per run,
-- replaced on every pass, gone with the run (ON DELETE CASCADE, so with the
-- account too). No owner column, so the Art 20 export guard does not apply;
-- the row is derived from the run's track, not data the runner provided
-- (docs/compliance/retention.md).
--
-- Locks (docs/backend/migration_locks.md): a new table and a new function.
-- Nothing on a populated table.

create table private.run_signal_quality (
  run_id           uuid primary key references public.runs (id) on delete cascade,
  track_version    text not null,
  detector_version smallint not null
                     constraint run_signal_quality_detector_version_check check (detector_version > 0),
  findings         jsonb not null
                     constraint run_signal_quality_findings_object check (jsonb_typeof(findings) = 'object'),
  flags            text[] not null default '{}',
  computed_at      timestamptz not null default now()
);

comment on table private.run_signal_quality is
  'Signal-quality findings per scored run, log-only and untuned (issue #1455, decisions § 2640). '
  'Written by record_run_signal_quality as the service role; read by no client. 20280111110000.';

alter table private.run_signal_quality enable row level security;
revoke all on table private.run_signal_quality from public, anon, authenticated;

-- Replaces a run's findings with the processor's. Refused as 'stale' when the
-- track bytes changed under the pass, exactly as record_park_course_attempts
-- is, and 'missing' when the run is gone.
create or replace function public.record_run_signal_quality(
  p_run_id uuid,
  p_track_version text,
  p_detector_version integer,
  p_findings jsonb,
  p_flags text[]
)
returns text
language plpgsql
security definer
set search_path = public, private, pg_temp
as $$
declare
  v_track_url text;
begin
  if p_findings is null or jsonb_typeof(p_findings) <> 'object' then
    raise exception 'record_run_signal_quality: p_findings must be an object' using errcode = '22023';
  end if;
  if p_detector_version is null or p_detector_version < 1 or p_detector_version > 32767 then
    raise exception 'record_run_signal_quality: p_detector_version must be 1..32767' using errcode = '22023';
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

  insert into private.run_signal_quality (run_id, track_version, detector_version, findings, flags, computed_at)
  values (p_run_id, p_track_version, p_detector_version::smallint, p_findings, coalesce(p_flags, '{}'), now())
  on conflict (run_id) do update
    set track_version = excluded.track_version,
        detector_version = excluded.detector_version,
        findings = excluded.findings,
        flags = excluded.flags,
        computed_at = excluded.computed_at;

  return 'recorded';
end;
$$;

revoke execute on function public.record_run_signal_quality(uuid, text, integer, jsonb, text[])
  from public, anon, authenticated;
grant execute on function public.record_run_signal_quality(uuid, text, integer, jsonb, text[])
  to service_role;
