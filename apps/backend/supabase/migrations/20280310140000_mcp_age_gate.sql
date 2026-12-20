-- The Claude connector is for adults (issue #1672 K4, decisions § 3114).
--
-- Threkir takes runners from 16 and Claude takes adults only, so a runner of
-- 16 or 17 could hand their training data to a service that does not accept
-- them. Nothing new is collected; the two facts already held decide:
--
--   * a birth date that makes them under 18, by the test people search uses
--     (search_user_profiles, 20270817000031): the user_profiles.date_of_birth
--     age record or the older user_settings.prefs mirror -> 'under_18';
--   * no age_confirmed_at, the 16+ confirmation the consent write gate needs
--     (20270424000004) -> 'age_unconfirmed'.
--
-- No birth date on a confirmed account is 'ok', as it is for people search:
-- the date is optional, and an absent one is not a declared minor.
--
-- private.mcp_session_live() now also requires 'ok'. Every connector policy
-- and every function the role may call already asks it, so a client that calls
-- PostgREST directly with its token reads and writes nothing for these
-- runners, whichever tool or table it tries. A runner who turns 18, or
-- corrects the date, is let in on the next request.
--
-- public.connector_age_state() is the same answer for the caller alone: the
-- consent page asks it before offering Allow, and the mcp function before a
-- tool runs, so the runner is told the reason instead of "access was revoked".
--
-- Locks: function DDL only.

create or replace function private.connector_age_state(p_user uuid)
returns text
language sql
stable
security definer
set search_path = ''
as $$
  select case
    when exists (
      select 1 from public.user_profiles u
       where u.id = p_user
         and u.date_of_birth > (current_date - interval '18 years')
    ) or exists (
      -- Compared as text: the bag is free-form, and casting a malformed date
      -- would fail the whole read.
      select 1 from public.user_settings s
       where s.user_id = p_user
         and s.prefs ->> 'date_of_birth' ~ '^\d{4}-\d{2}-\d{2}$'
         and s.prefs ->> 'date_of_birth' > to_char(current_date - interval '18 years', 'YYYY-MM-DD')
    ) then 'under_18'
    when exists (
      select 1 from public.user_profiles u
       where u.id = p_user and u.age_confirmed_at is not null
    ) then 'ok'
    else 'age_unconfirmed'
  end;
$$;

revoke execute on function private.connector_age_state(uuid) from public, anon, authenticated;

create or replace function public.connector_age_state()
returns text
language sql
stable
security definer
set search_path = ''
as $$
  select private.connector_age_state(auth.uid());
$$;

revoke execute on function public.connector_age_state() from public, anon;
grant execute on function public.connector_age_state() to authenticated, mcp_connector, service_role;

comment on function public.connector_age_state() is
  'Whether the caller may connect an AI app: ok, under_18 (a birth date on '
  'record says so) or age_unconfirmed (the 16+ confirmation never landed).';

-- The live body (20280219100000) with the age test added.
create or replace function private.mcp_session_live()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
      from auth.sessions s
     where s.user_id = auth.uid()
       and s.id::text = nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'session_id'
       and (s.not_after is null or s.not_after > now())
  ) and private.connector_age_state(auth.uid()) = 'ok';
$$;

revoke execute on function private.mcp_session_live() from public, anon, authenticated;
grant execute on function private.mcp_session_live() to mcp_connector;
