-- App attestation for the verified tier (issue #1455, decisions § 2670).
--
-- § 2639 shipped "verified" without attestation: `runs.source` is what the
-- client declared at insert, so a hand-built upload claiming `app` verified.
-- This adds the server-checked half, behind a gate that is off:
--
-- 1. private.run_attestations: one row per run, the SUMMARY of a platform
--    verdict (Play Integrity now; App Attest and the watches slot in by
--    `platform`). The raw token is never stored. `track_version` is the
--    Storage version of the bytes whose hash the token was bound to, so an
--    attestation covers exactly the bytes a segment-match pass scored
--    (`private.run_track_scored_hash.scored_version`), and a rewrite after
--    attesting leaves the run unattested for the new bytes.
-- 2. public.run_attestation_source / public.record_run_attestation: the
--    `run-attest` Edge Function's read and write, service role only. The write
--    refuses (returns 'stale') when the track's bytes changed since the
--    function hashed them, the same test record_segment_match makes.
-- 3. Gate: `park_course_attestation` in private.feature_flags, seeded off.
--    Off, the Edge Function answers 409 without calling Google, the phone
--    never requests a token (public.run_attestation_enabled), and
--    private.effort_is_verified is exactly § 2639's rule. On, the rule gains a
--    fifth condition: a passing attestation of the scored bytes.
--
-- Locks: new table and functions only; CREATE OR REPLACE of
-- private.effort_is_verified takes no table lock. The flag row is one insert
-- into a tiny table.

-- ─── 1. the gate ──────────────────────────────────────────────────────────

insert into private.feature_flags (name, enabled)
values ('park_course_attestation', false)
on conflict (name) do nothing;

create or replace function private.run_attestation_required()
returns boolean
language sql
stable
security definer
set search_path = public, private
as $$
  select coalesce(
    (select f.enabled from private.feature_flags f where f.name = 'park_course_attestation'),
    false
  );
$$;

revoke execute on function private.run_attestation_required() from public, anon, authenticated;
grant execute on function private.run_attestation_required() to service_role;

-- What the phone reads before it asks the platform for a token: no token is
-- requested, and nothing reaches Google, while this is false.
create or replace function public.run_attestation_enabled()
returns boolean
language sql
stable
security definer
set search_path = public, private
as $$
  select private.run_attestation_required();
$$;

revoke execute on function public.run_attestation_enabled() from public, anon;
grant execute on function public.run_attestation_enabled() to authenticated, service_role;

comment on function public.run_attestation_enabled() is
  'True when the park_course_attestation gate is on, so a client may request a platform attestation token for a run it uploaded. Decisions § 2670.';

-- ─── 2. the verdict summaries ─────────────────────────────────────────────

create table private.run_attestations (
  run_id            uuid primary key references public.runs(id) on delete cascade,
  platform          text not null check (platform in ('play_integrity')),
  track_version     text not null,
  passed            boolean not null,
  reasons           text[] not null default '{}',
  app_verdict       text,
  device_verdicts   text[] not null default '{}',
  licensing_verdict text,
  token_issued_at   timestamptz,
  verifier_version  integer not null,
  checked_at        timestamptz not null default now()
);

alter table private.run_attestations enable row level security;
revoke all on private.run_attestations from public, anon, authenticated;
grant select on private.run_attestations to service_role;

comment on table private.run_attestations is
  'Per run: the summary of the newest platform attestation verdict for the track bytes at track_version (never the raw token). Written only by record_run_attestation. Decisions § 2670.';

-- ─── 3. the Edge Function's read and write ────────────────────────────────

create or replace function public.run_attestation_source(p_run_id uuid)
returns table (user_id uuid, source text, track_url text, track_version text)
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  select r.user_id, r.source, r.track_url, public.runs_track_object_version(r.track_url)
    from public.runs r
   where r.id = p_run_id;
$$;

revoke execute on function public.run_attestation_source(uuid) from public, anon, authenticated;
grant execute on function public.run_attestation_source(uuid) to service_role;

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
  v_track_url text;
begin
  select r.track_url into v_track_url from public.runs r where r.id = p_run_id for update;
  if not found then
    return 'missing';
  end if;
  if v_track_url is null
     or p_track_version is null
     or public.runs_track_object_version(v_track_url) is distinct from p_track_version then
    return 'stale';
  end if;

  insert into private.run_attestations as a (
    run_id, platform, track_version, passed, reasons, app_verdict,
    device_verdicts, licensing_verdict, token_issued_at, verifier_version, checked_at
  ) values (
    p_run_id, p_platform, p_track_version, p_passed, coalesce(p_reasons, '{}'),
    p_app_verdict, coalesce(p_device_verdicts, '{}'), p_licensing_verdict,
    p_token_issued_at, p_verifier_version, now()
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
         checked_at        = excluded.checked_at;
  return 'recorded';
end;
$$;

revoke execute on function public.record_run_attestation(uuid, text, text, boolean, text[], text[], integer, text, text, timestamptz)
  from public, anon, authenticated;
grant execute on function public.record_run_attestation(uuid, text, text, boolean, text[], text[], integer, text, text, timestamptz)
  to service_role;

comment on function public.record_run_attestation(uuid, text, text, boolean, text[], text[], integer, text, text, timestamptz) is
  'Stores the summary of one attestation verdict for a run''s track bytes at p_track_version; returns stale when the bytes changed since the caller hashed them, missing for an unknown run. Service role only (the run-attest Edge Function). Decisions § 2670.';

-- ─── 4. verified needs an attestation when the gate is on ─────────────────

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
            and (not private.run_attestation_required()
                 or exists (select 1
                              from private.run_attestations a
                             where a.run_id = e.run_id
                               and a.passed
                               and a.track_version = h.scored_version))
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
  'True when a catalogue effort holds a board place, was recorded live by the app or a watch (no import provenance), was matched from the stored track by a mocked-fix-aware segment-match pass (server_matched_at), its scored track was never rewritten by the owner, and, while the park_course_attestation gate is on, a platform attestation passed for the exact bytes scored. Decisions § 2639, § 2670.';
