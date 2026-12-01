-- iOS App Attest for the verified tier (issue #1455, decisions § 2671), on
-- § 2670's contract: the clientDataHash is the same request hash a Play
-- Integrity token is bound to, and the verdict lands in the same
-- private.run_attestations summary under a new platform value.
--
-- 1. private.run_attestations.platform also takes 'app_attest'. The table is
--    written only while the park_course_attestation gate (seeded off) is on,
--    so it is empty or tiny: the re-added CHECK scans nothing worth a split.
-- 2. private.app_attest_keys: one row per App Attest key an account attested
--    — its public key (SubjectPublicKeyInfo, base64, read from the credential
--    certificate; unique, so one device key cannot sit under two ids) and the
--    newest assertion counter, which only moves up, so a
--    replayed assertion fails. Never the attestation object or receipt.
-- 3. public.app_attest_key / register_app_attest_key /
--    advance_app_attest_counter: run-attest's key-store reads and writes,
--    service role only.
--
-- Locks: a CHECK swap on a private table no client writes; a new table and
-- new functions.

-- ─── 1. the platform value ────────────────────────────────────────────────

alter table private.run_attestations drop constraint run_attestations_platform_check;
alter table private.run_attestations
  add constraint run_attestations_platform_check check (platform in ('play_integrity', 'app_attest'));

-- ─── 2. the key store ─────────────────────────────────────────────────────

create table private.app_attest_keys (
  key_id      text primary key check (key_id ~ '^[A-Za-z0-9+/]{42}[AEIMQUYcgkosw048]=$'),
  user_id     uuid not null references auth.users(id) on delete cascade,
  public_key  text not null unique,
  environment text not null check (environment in ('production', 'development')),
  sign_count  bigint not null default 0 check (sign_count >= 0),
  attested_at timestamptz not null default now(),
  last_used_at timestamptz
);

create index app_attest_keys_user_id on private.app_attest_keys (user_id);

alter table private.app_attest_keys enable row level security;
revoke all on private.app_attest_keys from public, anon, authenticated;
grant select on private.app_attest_keys to service_role;

comment on table private.app_attest_keys is
  'Per iOS App Attest key an account attested: its public key and newest assertion counter. Written only through register_app_attest_key / advance_app_attest_counter (the run-attest Edge Function). Decisions § 2671.';

-- ─── 3. the Edge Function's key-store reads and writes ────────────────────

create or replace function public.app_attest_key(p_key_id text, p_user_id uuid)
returns table (public_key text, sign_count bigint, environment text)
language sql
stable
security definer
set search_path = public, private, pg_temp
as $$
  select k.public_key, k.sign_count, k.environment
    from private.app_attest_keys k
   where k.key_id = p_key_id
     and k.user_id = p_user_id;
$$;

revoke execute on function public.app_attest_key(text, uuid) from public, anon, authenticated;
grant execute on function public.app_attest_key(text, uuid) to service_role;

comment on function public.app_attest_key(text, uuid) is
  'The public key, assertion counter and environment of an App Attest key the user registered, or no row. Service role only (run-attest). Decisions § 2671.';

create or replace function public.register_app_attest_key(
  p_key_id      text,
  p_user_id     uuid,
  p_public_key  text,
  p_environment text
)
returns text
language plpgsql
security definer
set search_path = public, private, pg_temp
as $$
declare
  v_owner uuid;
begin
  -- Either conflict refuses: the key id, or the public key under another id
  -- (one device key must not register twice). A refused id has no row, so
  -- v_owner is null and the answer is taken.
  insert into private.app_attest_keys (key_id, user_id, public_key, environment)
  values (p_key_id, p_user_id, p_public_key, p_environment)
  on conflict do nothing;
  select k.user_id into v_owner from private.app_attest_keys k where k.key_id = p_key_id;
  return case when v_owner = p_user_id then 'registered' else 'taken' end;
end;
$$;

revoke execute on function public.register_app_attest_key(text, uuid, text, text) from public, anon, authenticated;
grant execute on function public.register_app_attest_key(text, uuid, text, text) to service_role;

comment on function public.register_app_attest_key(text, uuid, text, text) is
  'Registers a verified App Attest key for the user; returns taken when another account holds that key id or any row already holds that public key, and leaves an existing registration (and its counter) as it was. Service role only (run-attest). Decisions § 2671.';

create or replace function public.advance_app_attest_counter(p_key_id text, p_user_id uuid, p_sign_count bigint)
returns boolean
language plpgsql
security definer
set search_path = public, private, pg_temp
as $$
begin
  update private.app_attest_keys k
     set sign_count = p_sign_count,
         last_used_at = now()
   where k.key_id = p_key_id
     and k.user_id = p_user_id
     and k.sign_count < p_sign_count;
  return found;
end;
$$;

revoke execute on function public.advance_app_attest_counter(text, uuid, bigint) from public, anon, authenticated;
grant execute on function public.advance_app_attest_counter(text, uuid, bigint) to service_role;

comment on function public.advance_app_attest_counter(text, uuid, bigint) is
  'Moves a key''s stored assertion counter up to p_sign_count; false when the counter was already there or past it (a replayed assertion). Service role only (run-attest). Decisions § 2671.';
