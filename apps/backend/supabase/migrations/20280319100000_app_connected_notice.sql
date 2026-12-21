-- Tell the runner when an app is connected to their account (issue #1672 K1).
--
-- Supabase Auth writes one auth.oauth_consents row per (user, client) when the
-- runner approves a client on /oauth/consent, and approving it again after a
-- revoke updates the same row (revoked_at back to null). Each of those moments
-- enqueues a `security_email` job (template `app_connected`) naming the app,
-- what a connected app can do and where to remove it. A re-approval of a client
-- that is still connected sends nothing: nothing new was granted.
--
-- No opt-out, like the other account-change notices: a stranger connecting an
-- app to an account is exactly what the runner must hear about.
--
-- The trigger traps every error, so a failed enqueue can never fail a consent.
--
-- Auth owns the table. The other triggers on Auth's tables are created plainly
-- (20270804000002, 20271110000001), but they sit on auth.users and
-- auth.sessions, which every Auth has and postgres is known to hold TRIGGER
-- on. oauth_consents is Auth's newer table: one that is missing, shaped
-- otherwise or not granted costs this notice and a warning, never the release.

create or replace function private.enqueue_app_connected_notice(
  p_user_id uuid,
  p_client_id text,
  p_connected_at timestamptz
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
begin
  if p_user_id is null or p_client_id is null then
    return false;
  end if;
  if exists (
    select 1 from auth.users u
     where u.id = p_user_id and coalesce(u.is_anonymous, false)
  ) then
    return false;
  end if;

  insert into public.jobs (kind, payload)
  values (
    'security_email',
    jsonb_build_object(
      'user_id', p_user_id::text,
      'template', 'app_connected',
      'app_name', coalesce(private.oauth_client_name(p_client_id), ''),
      'connected_at', to_char(coalesce(p_connected_at, now()) at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"')
    )
  );
  return true;
end;
$$;

revoke execute on function private.enqueue_app_connected_notice(uuid, text, timestamptz)
  from public, anon, authenticated;
grant execute on function private.enqueue_app_connected_notice(uuid, text, timestamptz)
  to service_role;

create or replace function private.oauth_consent_app_connected()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  begin
    if new.revoked_at is null
       and (tg_op = 'INSERT' or old.revoked_at is not null) then
      perform private.enqueue_app_connected_notice(new.user_id, new.client_id::text, new.granted_at);
    end if;
  exception when others then
    -- SQLSTATE only: the message text can carry row values (PII rule).
    raise warning 'oauth_consent_app_connected failed: %', sqlstate;
  end;
  return new;
end;
$$;

revoke execute on function private.oauth_consent_app_connected() from public, anon, authenticated;

-- Answers whether the trigger is there. Kept so a database that came up
-- without it can be given it by a later migration's one call.
create or replace function private.install_app_connected_trigger()
returns boolean
language plpgsql
set search_path = ''
as $$
begin
  if to_regclass('auth.oauth_consents') is null then
    raise warning 'app_connected notice not installed: Auth has no oauth_consents table';
    return false;
  end if;
  create or replace trigger oauth_consents_app_connected
    after insert or update of revoked_at on auth.oauth_consents
    for each row
    execute function private.oauth_consent_app_connected();
  return true;
exception when insufficient_privilege or undefined_table or undefined_column then
  raise warning 'app_connected notice not installed: %', sqlstate;
  return false;
end;
$$;

revoke execute on function private.install_app_connected_trigger() from public, anon, authenticated;

select private.install_app_connected_trigger();
