-- Watch runs attested by the paired phone that uploads them (issue #1455,
-- decisions § 2677), on § 2670's request hash and § 2671's App Attest.
--
-- An Apple Watch run reaches the server only through the paired iPhone: the
-- watch hands the finished run over WatchConnectivity and the phone's
-- WatchIngestQueue saves it (the watch's direct path is a DEBUG build only).
-- So the iPhone attests the bytes it uploaded with its own App Attest key,
-- exactly as it does for a run it recorded, and the verdict says so:
--
-- 1. private.run_attestations.recorder: 'phone' or 'watch', from the run's
--    `source` at the moment the verdict is stored (record_run_attestation
--    reads it under the row lock; the caller does not choose it). `source` is
--    what the uploading client declared on the row, so this names the
--    declared recorder, not a proven device.
-- 2. private.run_attestations.attested_by: 'recorder' (the device that
--    recorded the run attested it) or 'paired_phone' (a watch run attested by
--    the phone that relayed it, which vouches for the bytes it received and
--    uploaded, not for the watch). Derived here, never passed: an App Attest
--    verdict on a watch run is the relaying iPhone's (App Attest keys are
--    bound to the iPhone app's App ID), anything else is the recorder's. A
--    CHECK keeps 'paired_phone' to watch runs.
-- 3. public.record_run_attestation keeps its signature and derives both.
--
-- private.effort_is_verified is unchanged: it already admits `source` 'app'
-- and 'watch' and, with the gate on, any passing attestation of the scored
-- bytes, so a relayed watch run now has a path to "verified".
--
-- Locks: ADD COLUMN with a constant default is metadata-only; the CHECKs
-- validate against rows written only while the park_course_attestation gate
-- (seeded off) was on, so the table is empty or small, and every existing row
-- takes the defaults, which satisfy them.

-- ─── 1-2. the recorder and the attester ──────────────────────────────────

alter table private.run_attestations
  add column recorder text not null default 'phone'
    constraint run_attestations_recorder_check check (recorder in ('phone', 'watch')),
  add column attested_by text not null default 'recorder'
    constraint run_attestations_attested_by_check check (attested_by in ('recorder', 'paired_phone'));

alter table private.run_attestations
  add constraint run_attestations_paired_phone_watch_only
    check (attested_by = 'recorder' or recorder = 'watch');

comment on column private.run_attestations.recorder is
  'phone or watch: the recorder the run''s declared (client-written) source named when the verdict was stored. Decisions § 2677.';
comment on column private.run_attestations.attested_by is
  'recorder (the recording device attested) or paired_phone (a watch run attested by the iPhone that relayed and uploaded it, i.e. an app_attest verdict on a watch run). Derived by record_run_attestation. Decisions § 2677.';

-- ─── 3. the write derives both ───────────────────────────────────────────

create or replace function public.record_run_attestation(
  p_run_id            uuid,
  p_track_version     text,
  p_platform          text,
  p_passed            boolean,
  p_reasons           text[],
  p_device_verdicts   text[],
  p_verifier_version  integer,
  p_app_verdict       text default null,
  p_licensing_verdict text default null,
  p_token_issued_at   timestamptz default null
)
returns text
language plpgsql
security definer
set search_path = public, private, pg_temp
as $$
declare
  v_track_url   text;
  v_source      text;
  v_recorder    text;
  v_attested_by text;
begin
  select r.track_url, r.source into v_track_url, v_source
    from public.runs r where r.id = p_run_id for update;
  if not found then
    return 'missing';
  end if;
  if v_track_url is null
     or p_track_version is null
     or public.runs_track_object_version(v_track_url) is distinct from p_track_version then
    return 'stale';
  end if;
  v_recorder := case when v_source = 'watch' then 'watch' else 'phone' end;
  v_attested_by := case when v_recorder = 'watch' and p_platform = 'app_attest'
                        then 'paired_phone' else 'recorder' end;

  insert into private.run_attestations as a (
    run_id, platform, track_version, passed, reasons, app_verdict,
    device_verdicts, licensing_verdict, token_issued_at, verifier_version, checked_at,
    recorder, attested_by
  ) values (
    p_run_id, p_platform, p_track_version, p_passed, coalesce(p_reasons, '{}'),
    p_app_verdict, coalesce(p_device_verdicts, '{}'), p_licensing_verdict,
    p_token_issued_at, p_verifier_version, now(),
    v_recorder, v_attested_by
  )
  on conflict (run_id) do update
     set platform          = excluded.platform,
         track_version     = excluded.track_version,
         passed            = excluded.passed,
         reasons           = excluded.reasons,
         app_verdict       = excluded.app_verdict,
         device_verdicts   = excluded.device_verdicts,
         licensing_verdict = excluded.licensing_verdict,
         token_issued_at   = excluded.token_issued_at,
         verifier_version  = excluded.verifier_version,
         checked_at        = excluded.checked_at,
         recorder          = excluded.recorder,
         attested_by       = excluded.attested_by;
  return 'recorded';
end;
$$;

revoke execute on function public.record_run_attestation(uuid, text, text, boolean, text[], text[], integer, text, text, timestamptz)
  from public, anon, authenticated;
grant execute on function public.record_run_attestation(uuid, text, text, boolean, text[], text[], integer, text, text, timestamptz)
  to service_role;

comment on function public.record_run_attestation(uuid, text, text, boolean, text[], text[], integer, text, text, timestamptz) is
  'Stores the summary of one attestation verdict for a run''s track bytes at p_track_version, with the recorder read from the run''s declared source and the attester derived from it and the platform (paired_phone for an app_attest verdict on a watch run); returns stale when the bytes changed since the caller hashed them, missing for an unknown run. Service role only (the run-attest Edge Function). Decisions § 2670, § 2677.';
