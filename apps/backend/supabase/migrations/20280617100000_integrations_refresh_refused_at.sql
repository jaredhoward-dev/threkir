-- A refused token refresh is recorded on the link, and a link is ended only
-- while it still holds the refresh token that was refused (decisions § 3366).
--
-- The hourly sweep reads links by `token_expiry`, soonest first. One whose
-- refused refresh is kept (§ 3357) never moves its expiry, so it was asked
-- again every hour, ahead of every healthy link. `refresh_refused_at` says when
-- a sweep was last refused, and the sweep leaves the link alone for a day.
-- Storing tokens clears it, through either setter, so a refresh that works and
-- a new connect both put the link back in the sweep.
--
-- record_integration_refresh_refusal() writes both outcomes of a refusal. Two
-- refreshes at once send the same refresh token, and Strava may refuse the
-- second by name because the first replaced it. The sweep then stamped
-- `disconnected_at` on a healthy link. The function locks the row, as both
-- setters do, and writes only when the stored refresh token is the refused one.
-- The refusal can also arrive first, while the stored token is still the
-- refused one, and then the link is ended. set_integration_tokens_cas therefore
-- takes back an `invalid_grant` end when it stores the pair that won.
--
-- record_integration_refresh_refusal() takes the token in the request body, as
-- set_integration_tokens_cas does. It leaves `updated_at` alone: that says when tokens were last stored, and
-- disconnect_deauthorized_athlete() (§ 3183) judges a link by it.
--
-- Both setters are otherwise unchanged: set_integration_tokens is
-- 20280401100000's, set_integration_tokens_cas is 20261006_001's. `create or
-- replace` keeps their grants.
--
-- Lock: a nullable column with no default, so ACCESS EXCLUSIVE on
-- `integrations` for a catalogue change only (docs/backend/migration_locks.md).
-- No index: the sweep already reads one provider's expiring rows.

alter table public.integrations
  add column if not exists refresh_refused_at timestamptz;

comment on column public.integrations.refresh_refused_at is
  'When the token sweep was last refused a refresh it did not end the link for. '
  'The sweep skips the link for a day after it. NULL once tokens are stored. '
  'Decisions § 3366.';

create or replace function public.set_integration_tokens(
  p_user_id uuid,
  p_provider text,
  p_access_token text,
  p_refresh_token text,
  p_token_expiry timestamptz default null
)
returns void
language plpgsql
security definer
set search_path = public, vault
as $$
declare
  v_caller uuid := auth.uid();
  v_jwt_claims text := current_setting('request.jwt.claims', true);
  v_role text := coalesce(
    nullif(current_setting('request.jwt.claim.role', true), ''),
    case
      when v_jwt_claims is null or v_jwt_claims = '' then null
      else nullif(v_jwt_claims::jsonb ->> 'role', '')
    end,
    ''
  );
  v_access_id uuid;
  v_refresh_id uuid;
  v_existing_access uuid;
  v_existing_refresh uuid;
begin
  if v_role <> 'service_role' and v_caller is distinct from p_user_id then
    raise exception 'forbidden: cannot write tokens for another user';
  end if;

  select access_token_secret_id, refresh_token_secret_id
    into v_existing_access, v_existing_refresh
    from integrations
    where user_id = p_user_id and provider = p_provider
    for update;

  -- Access token. Update in place when a vault row already exists so
  -- the secret_id stays stable across token refreshes; otherwise
  -- create a new secret. Verbatim from 20260603_001.
  if p_access_token is not null then
    if v_existing_access is not null then
      perform vault.update_secret(v_existing_access, p_access_token);
      v_access_id := v_existing_access;
    else
      v_access_id := vault.create_secret(
        p_access_token,
        format('integration_access_%s_%s', p_user_id, p_provider),
        format('OAuth access token for user=%s provider=%s', p_user_id, p_provider)
      );
    end if;
  else
    v_access_id := v_existing_access;
  end if;

  -- Refresh token, same shape.
  if p_refresh_token is not null then
    if v_existing_refresh is not null then
      perform vault.update_secret(v_existing_refresh, p_refresh_token);
      v_refresh_id := v_existing_refresh;
    else
      v_refresh_id := vault.create_secret(
        p_refresh_token,
        format('integration_refresh_%s_%s', p_user_id, p_provider),
        format('OAuth refresh token for user=%s provider=%s', p_user_id, p_provider)
      );
    end if;
  else
    v_refresh_id := v_existing_refresh;
  end if;

  insert into integrations (user_id, provider, access_token_secret_id, refresh_token_secret_id, token_expiry, updated_at)
    values (p_user_id, p_provider, v_access_id, v_refresh_id, p_token_expiry, now())
    on conflict (user_id, provider) do update
      set access_token_secret_id = excluded.access_token_secret_id,
          refresh_token_secret_id = excluded.refresh_token_secret_id,
          token_expiry = coalesce(excluded.token_expiry, integrations.token_expiry),
          refresh_refused_at = null,
          updated_at = now();
end;
$$;

create or replace function public.set_integration_tokens_cas(
  p_user_id uuid,
  p_provider text,
  p_expected_refresh_token text,
  p_access_token text,
  p_refresh_token text,
  p_token_expiry timestamptz default null
)
returns boolean
language plpgsql
security definer
set search_path = public, vault
as $$
declare
  v_caller uuid := auth.uid();
  v_role text := coalesce(
    nullif(current_setting('request.jwt.claim.role', true), ''),
    (nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'role'),
    ''
  );
  v_existing_access uuid;
  v_existing_refresh uuid;
  v_current_refresh text;
begin
  if v_role <> 'service_role' and v_caller is distinct from p_user_id then
    raise exception 'forbidden: cannot write tokens for another user'
      using errcode = '42501';
  end if;

  -- Lock the integrations row for the duration of this transaction
  -- so a concurrent CAS caller can't sneak between the read + write.
  -- `for update` blocks; that's fine — the network round-trip
  -- already happened before the caller invoked us, so this is a
  -- sub-millisecond local wait.
  select access_token_secret_id, refresh_token_secret_id
    into v_existing_access, v_existing_refresh
    from integrations
    where user_id = p_user_id and provider = p_provider
    for update;

  if v_existing_refresh is null then
    -- No vault row yet — caller's "expected" value is nonsensical;
    -- treat as a CAS failure rather than allowing a first-write
    -- through this RPC.
    return false;
  end if;

  -- Read the CURRENT plaintext refresh token from decrypted_secrets.
  -- This is the comparison material for CAS.
  select decrypted_secret into v_current_refresh
    from vault.decrypted_secrets
    where id = v_existing_refresh;

  if v_current_refresh is null or v_current_refresh <> p_expected_refresh_token then
    -- Race lost — another caller already rotated. The caller is
    -- expected to either re-read + retry, or treat this as success
    -- (the winning caller already wrote a fresh pair).
    return false;
  end if;

  -- Write path mirrors set_integration_tokens. Same in-place vault
  -- update semantics so secret_id stays stable across rotations.
  if p_access_token is not null then
    if v_existing_access is not null then
      perform vault.update_secret(v_existing_access, p_access_token);
    end if;
  end if;
  if p_refresh_token is not null then
    perform vault.update_secret(v_existing_refresh, p_refresh_token);
  end if;
  update integrations
    set token_expiry = coalesce(p_token_expiry, token_expiry),
        refresh_refused_at = null,
        updated_at = now()
    where user_id = p_user_id and provider = p_provider;

  -- A refresh of this same token that lost the race may have been refused, and
  -- have ended the link, before this pair was stored. The pair proves the grant
  -- alive. An end for any other reason stands, and so does this one when
  -- another account holds the athlete live by now
  -- (integrations_live_external_id_uniq); the tokens are stored either way.
  begin
    update integrations
      set disconnected_at = null,
          disconnected_reason = null
      where user_id = p_user_id
        and provider = p_provider
        and disconnected_at is not null
        and disconnected_reason = 'invalid_grant';
  exception when unique_violation then
    null;
  end;
  return true;
end;
$$;

create or replace function public.record_integration_refresh_refusal(
  p_user_id uuid,
  p_provider text,
  p_refused_refresh_token text,
  p_ends_link boolean
)
returns boolean
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_id uuid;
  v_secret_id uuid;
  v_stored text;
begin
  if p_user_id is null or p_provider is null or p_refused_refresh_token is null or p_ends_link is null then
    raise exception 'record_integration_refresh_refusal: user, provider, refused token and outcome required'
      using errcode = '22023';
  end if;

  select i.id, i.refresh_token_secret_id
    into v_id, v_secret_id
    from public.integrations i
   where i.user_id = p_user_id
     and i.provider = p_provider
     and i.disconnected_at is null
     for update;

  select s.decrypted_secret into v_stored
    from vault.decrypted_secrets s
   where s.id = v_secret_id;

  if v_stored is distinct from p_refused_refresh_token then
    return false;
  end if;

  if p_ends_link then
    update public.integrations
       set disconnected_at = now(),
           disconnected_reason = 'invalid_grant'
     where id = v_id;
  else
    update public.integrations
       set refresh_refused_at = now()
     where id = v_id;
  end if;
  return true;
end;
$$;

revoke execute on function public.record_integration_refresh_refusal(uuid, text, text, boolean)
  from public, anon, authenticated;
grant execute on function public.record_integration_refresh_refusal(uuid, text, text, boolean)
  to service_role;

comment on function public.record_integration_refresh_refusal(uuid, text, text, boolean) is
  'Records a refused token refresh on a live link: ended (disconnected_at, '
  'reason invalid_grant) or kept (refresh_refused_at). Writes only while the '
  'link still holds the refused refresh token, and returns whether it did. '
  'Service role only. Decisions § 3366.';
