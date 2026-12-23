-- A Strava deauthorization is checked and acted on under one row lock
-- (issue #1638, decisions § 3183).
--
-- Both webhook receivers read the link, dropped its tokens and stamped the row
-- in three requests, so tokens a runner stored by connecting again in between
-- were dropped with the old ones. disconnect_deauthorized_athlete() locks each
-- live link to the athlete and only then compares `updated_at`, which moves
-- when tokens are stored (§ 3171), with the event:
--
--   stored more than 2 minutes after it    kept: only a new connect stores
--                                          tokens on a revoked grant
--   stored more than 2 minutes before it   disconnected
--   in between                             undecided, since the two clocks may
--                                          disagree: nothing is written and
--                                          the caller asks Strava
--
-- A caller Strava has refused passes that link's user and `updated_at` back as
-- p_refused_*. The link is then disconnected only if `updated_at` has not
-- moved. A redelivered event finds no live link, or a newer one.
--
-- The connect side has to wait for the same lock. set_integration_tokens read
-- the Vault ids without it, so a teardown committing next left it writing ids
-- that no longer exist and the connect failed. It now locks the row first, as
-- set_integration_tokens_cas does, and so does delete_user_provider_secrets,
-- which took Vault before the row and could deadlock with either. Both are
-- otherwise unchanged, and `create or replace` keeps their grants.
--
-- The functions the receivers called before stay, so an older worker or Edge
-- Function works on.
--
-- Lock: functions and grants only (docs/backend/migration_locks.md).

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
          updated_at = now();
end;
$$;

create or replace function public.delete_user_provider_secrets(
  p_user_id uuid,
  p_provider text
)
returns int
language plpgsql
security definer
set search_path = public, vault
as $$
declare
  v_secret_ids uuid[];
  v_deleted int;
begin
  if p_provider is null or p_provider = '' then
    raise exception 'delete_user_provider_secrets: provider required'
      using errcode = '22023';
  end if;

  perform 1 from integrations
    where user_id = p_user_id and provider = p_provider
    for update;

  select array_remove(
    array_agg(access_token_secret_id) || array_agg(refresh_token_secret_id),
    null
  )
    into v_secret_ids
  from integrations
  where user_id = p_user_id and provider = p_provider;

  if v_secret_ids is null or cardinality(v_secret_ids) = 0 then
    return 0;
  end if;

  delete from vault.secrets where id = any(v_secret_ids);
  get diagnostics v_deleted = row_count;

  -- Clear the FK columns on the integrations row so a re-connect
  -- doesn't trip a stale-vault-id reference. The row itself stays
  -- (the disconnect-flow stamps `disconnected_at` separately so
  -- the UI can show Reconnect Strava).
  update integrations
    set access_token_secret_id = null,
        refresh_token_secret_id = null,
        token_expiry = null
    where user_id = p_user_id and provider = p_provider;

  return v_deleted;
end;
$$;

create or replace function public.disconnect_deauthorized_athlete(
  p_provider text,
  p_external_id text,
  p_event_time bigint,
  p_refused_user_id uuid default null,
  p_refused_updated_at timestamptz default null
)
returns table (user_id uuid, outcome text, updated_at timestamptz)
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  c_clock_skew constant interval := interval '2 minutes';
  v_event_at timestamptz := to_timestamp(p_event_time);
  v_link record;
begin
  if p_provider is null or p_external_id is null or p_event_time is null then
    raise exception 'disconnect_deauthorized_athlete: provider, external id and event time required'
      using errcode = '22023';
  end if;

  for v_link in
    select i.id, i.user_id, i.updated_at
      from public.integrations i
     where i.provider = p_provider
       and i.external_id = p_external_id
       and i.disconnected_at is null
     order by i.id
       for update
  loop
    user_id := v_link.user_id;
    updated_at := v_link.updated_at;

    if v_link.updated_at > v_event_at + c_clock_skew then
      outcome := 'kept';
    elsif v_link.updated_at >= v_event_at - c_clock_skew
      and (v_link.user_id, v_link.updated_at) is distinct from (p_refused_user_id, p_refused_updated_at)
    then
      outcome := 'undecided';
    else
      perform public.delete_user_provider_secrets(v_link.user_id, p_provider);
      update public.integrations i
         set disconnected_at = now(),
             disconnected_reason = 'athlete_deauthorized',
             sync_cursor = null
       where i.id = v_link.id;
      outcome := 'disconnected';
    end if;
    return next;
  end loop;
end;
$$;

revoke execute on function public.disconnect_deauthorized_athlete(text, text, bigint, uuid, timestamptz)
  from public, anon, authenticated;
grant execute on function public.disconnect_deauthorized_athlete(text, text, bigint, uuid, timestamptz)
  to service_role;

comment on function public.disconnect_deauthorized_athlete(text, text, bigint, uuid, timestamptz) is
  'Acts on an athlete revoking our access at the provider: each live link to the '
  'athlete is locked, then disconnected (Vault tokens dropped, row stamped), kept '
  'when its tokens are newer than the event, or left undecided for the caller to '
  'ask the provider. Service role only. Decisions § 3183.';
