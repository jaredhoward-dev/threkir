-- A connected app lists the runner's own saved routes, renames one and links
-- one of the runner's runs to one (issue #1684 P5.5, decisions § 3218), behind
-- the `mcp_saved_routes` switch, which no migration turns on.
--
-- The `mcp_connector` role holds no grant on `routes`, so each direction is one
-- SECURITY DEFINER function that reads `auth.uid()` and names the columns it
-- returns. None returns or raises with the line, the start, the box round it,
-- the description, the tags or a link to the map.
--
--   * public.mcp_list_saved_routes(): the routes the runner owns. A route of
--     someone else's that they bookmarked is not listed; the reply says there
--     are some. `runs_linked` counts the runner's own finished runs on the
--     route that a connected app may read, and `some_runs_not_included` says,
--     without a number, that others were left out (decisions § 3105). It is not
--     routes.run_count, which counts other people's public runs too.
--   * public.mcp_rename_saved_route(payload): the name and nothing else, by the
--     app's own rule (trimmed, 1 to 120 characters). Only a route nobody but
--     the runner can see: the app screens no name, so text an app wrote does
--     not reach other people without the runner typing it in Threkir.
--   * public.mcp_link_run_to_route(payload): sets runs.route_id on a run that
--     has none, as the app's "Link" does, or takes off the link it names. The
--     app never moves a run between routes, so neither does this. Taking a link
--     off deletes the run's segment times on that route
--     (runs_route_link_changed), so a run that has any keeps its link.
--
-- A name that carries coordinates, a map link, a plus code or a grid reference
-- comes back null, as does one that mentions heart rate, and an app cannot
-- write one. A place name or a street address stays: it is the name, which the
-- consent page lists.
--
-- Both writes ask private.mcp_require_level('edit') after the switch and the
-- consent page, which refuses every app until the runner can give that level
-- (20280422190000).
--
-- SQLSTATEs as 20280221110000: MCPV1 invalid, MCPF1 off, not allowed or the
-- session gone, MCPL1 the daily cap.
--
-- Lock: functions and grants only (docs/backend/migration_locks.md).

-- ─────────────────────────── Checks ───────────────────────────

create or replace function private.mcp_saved_routes_gate()
returns uuid
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if auth.uid() is null or not private.mcp_session_live() then
    raise exception 'Access to Threkir was revoked or has expired; reconnect the connector.'
      using errcode = 'MCPF1';
  end if;
  if not private.mcp_saved_routes_enabled() then
    raise exception 'Saved routes are not switched on for connected apps.' using errcode = 'MCPF1';
  end if;
  perform private.mcp_require_page('saved_routes');
  return auth.uid();
end;
$$;

revoke execute on function private.mcp_saved_routes_gate() from public, anon, authenticated;

-- What a rename or a link asks after the gate: the 'edit' level, the payload's
-- shape, the runner's yes and 30 changes a UTC day. A refusal raises, which
-- gives the count back.
create or replace function private.mcp_saved_routes_check_change(p_uid uuid, payload jsonb, p_fields text[])
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  c_changes_a_day constant integer := 30;
  v_allowed boolean;
  v_retry integer;
begin
  perform private.mcp_require_level('edit');
  if payload is null or jsonb_typeof(payload) <> 'object' then
    raise exception 'The change must be an object.' using errcode = 'MCPV1';
  end if;
  if exists (select 1 from jsonb_object_keys(payload) k where k <> 'runner_agreed' and k <> all (p_fields)) then
    raise exception 'This change takes only %.', array_to_string(p_fields || 'runner_agreed'::text, ', ')
      using errcode = 'MCPV1';
  end if;
  if (payload -> 'runner_agreed') is distinct from 'true'::jsonb then
    raise exception 'Show the runner the change and ask first; send runner_agreed: true only after they say yes.'
      using errcode = 'MCPV1';
  end if;
  select c.allowed, c.retry_after_seconds into v_allowed, v_retry
    from public.check_rate_limit(p_uid, 'mcp_saved_route_write_day', c_changes_a_day, 86400) c;
  if not coalesce(v_allowed, false) then
    raise exception 'Saved routes can be changed from a connected app % times a day; try again in % minutes.',
      c_changes_a_day, greatest(1, ceil(coalesce(v_retry, 60) / 60.0))
      using errcode = 'MCPL1';
  end if;
end;
$$;

revoke execute on function private.mcp_saved_routes_check_change(uuid, jsonb, text[]) from public, anon, authenticated;

create or replace function private.mcp_saved_routes_id(payload jsonb, p_field text)
returns uuid
language plpgsql
immutable
set search_path = ''
as $$
begin
  if jsonb_typeof(payload -> p_field) is distinct from 'string'
     or (payload ->> p_field) !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
    raise exception '% is required: the id as list_saved_routes or the run tools returned it.', p_field
      using errcode = 'MCPV1';
  end if;
  return (payload ->> p_field)::uuid;
end;
$$;

revoke execute on function private.mcp_saved_routes_id(jsonb, text) from public, anon, authenticated;

-- Whether a name carries a position a machine could read back. Errs towards
-- true: a name wrongly held back is still in the app.
create or replace function private.mcp_text_has_position(p_text text)
returns boolean
language sql
immutable
set search_path = ''
as $$
  with raw as (
    -- º and ˚ before nfkc, which would turn them into a letter and a space.
    select translate(coalesce(p_text, ''),
                     'º˚′’″”−–٠١٢٣٤٥٦٧٨٩٫۰۱۲۳۴۵۶۷۸۹',
                     '°°''''""--0123456789.0123456789') as s
  ), t as (
    -- A date such as 23.12.2026 is no decimal fraction.
    select regexp_replace(lower(normalize(s, nfkc)),
                          '(^|\D)\d{1,2}[.,]\d{1,2}[.,](19|20)\d{2}(?!\d)', '\1 ', 'g') as s
      from raw
  )
  select s ~ '\d[.,]\d{4,}'
      or s ~ '(^|[^\d.,])\d{1,3}[.,]\d{2,}\s*°?\s*[nsew]?\s*[,;/| ]\s*[nsew]?\s*[-+]?\d{1,3}[.,]\d{2,}'
      or s ~ '\d\s*(°|deg(rees?)?)\s*(\d|[nsew](?![[:alpha:]]))'
      or s ~ '(^|[^[:alnum:]])\d{1,2}\s+\d{1,2}([.,]\d+|\s+\d{1,2}([.,]\d+)?)?\s*[ns][\s,;/]+\d{1,3}\s+\d{1,2}([.,]\d+|\s+\d{1,2}([.,]\d+)?)?\s*[ew](?![[:alpha:]])'
      or s ~ '(^|[^[:alpha:]])[ns]\s*\d{1,2}[.,]\d+.*[ew]\s*\d{1,3}[.,]\d+'
      or s ~ '(^|[^[:alpha:]])(lat|latitude|lng|longitude)\s*[:=]?\s*[-+]?\d'
      -- Plus codes, grid references, three-word addresses, links.
      or s ~ '[23456789cfghjmpqrvwx]{4,8}\+[23456789cfghjmpqrvwx]{2,}'
      or s ~ '(^|[^[:alnum:]])[a-z]{2}\s?(\d{3}\s?\d{3}|\d{4}\s?\d{4}|\d{5}\s?\d{5})(?![[:alnum:]])'
      or s ~ '\d{6}\s*m?\s*[e,;/ ]+\s*\d{7}'
      or s ~ '///|://|www\.|geo:|[[:alnum:]]\.(com|org|net|gl|app|co|io|me|link|page)(/|$|\s)'
      or s ~ '(^|[^[:alpha:]])[[:alpha:]]{3,}\.[[:alpha:]]{3,}\.[[:alpha:]]{3,}(?![[:alpha:]])'
    from t;
$$;

revoke execute on function private.mcp_text_has_position(text) from public, anon, authenticated;

create or replace function private.mcp_saved_route_name_shown(p_name text)
returns boolean
language sql
immutable
set search_path = ''
as $$
  select not (private.mcp_text_has_position(p_name) or private.mcp_mentions_heart_rate(p_name));
$$;

revoke execute on function private.mcp_saved_route_name_shown(text) from public, anon, authenticated;

-- One route as every reply shows it.
create or replace function private.mcp_saved_route_item(p_route_id uuid)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select jsonb_build_object(
           'route_id', t.id,
           'name', case when private.mcp_saved_route_name_shown(t.name) then t.name end,
           'name_withheld', not private.mcp_saved_route_name_shown(t.name),
           'distance_m', round(t.distance_m)::bigint,
           'official_distance_m', round(t.official_distance_m)::bigint,
           'climb_m', round(t.elevation_m)::bigint,
           'surface', t.surface,
           'runs_linked', count(r.id) filter (where not private.mcp_source_hidden(r.source)),
           'some_runs_not_included', coalesce(bool_or(private.mcp_source_hidden(r.source)), false))
    from public.routes t
    left join public.runs r
      on r.route_id = t.id
     and r.user_id = t.user_id
     and (r.metadata -> 'in_progress') is distinct from 'true'::jsonb
   where t.id = p_route_id
   group by t.id;
$$;

revoke execute on function private.mcp_saved_route_item(uuid) from public, anon, authenticated;

-- ─────────────────────────── List ───────────────────────────

create or replace function public.mcp_list_saved_routes()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  c_shown constant integer := 200;
  v_uid uuid := private.mcp_saved_routes_gate();
begin
  return jsonb_build_object(
    'routes', coalesce((
      select jsonb_agg(private.mcp_saved_route_item(t.id) order by t.created_at desc nulls last, t.id)
        from (select r.id, r.created_at
                from public.routes r
               where r.user_id = v_uid
               order by r.created_at desc nulls last, r.id
               limit c_shown) t), '[]'::jsonb),
    'truncated', (select count(*) > c_shown from public.routes r where r.user_id = v_uid),
    'bookmarks_not_listed', exists (
      select 1
        from public.saved_routes s
        join public.routes r on r.id = s.route_id
       where s.user_id = v_uid and r.user_id <> v_uid));
end;
$$;

revoke execute on function public.mcp_list_saved_routes() from public, anon, authenticated;
grant execute on function public.mcp_list_saved_routes() to mcp_connector, service_role;

-- ─────────────────────────── Rename ───────────────────────────

create or replace function public.mcp_rename_saved_route(payload jsonb)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.mcp_saved_routes_gate();
  v_route uuid;
  v_name text;
  v_held public.routes%rowtype;
begin
  perform private.mcp_saved_routes_check_change(v_uid, payload, array['route_id', 'name']);
  v_route := private.mcp_saved_routes_id(payload, 'route_id');
  if jsonb_typeof(payload -> 'name') is distinct from 'string' then
    raise exception 'name is required: 1 to 120 characters.' using errcode = 'MCPV1';
  end if;
  v_name := regexp_replace(payload ->> 'name', '^\s+|\s+$', '', 'g');
  if char_length(v_name) not between 1 and 120 or v_name ~ '[[:cntrl:]]' then
    raise exception 'name is required: 1 to 120 characters, on one line.' using errcode = 'MCPV1';
  end if;
  if private.mcp_text_has_position(v_name) then
    raise exception 'A route name set from a connected app cannot hold coordinates, a map code or a link.'
      using errcode = 'MCPV1';
  end if;
  if private.mcp_mentions_heart_rate(v_name) then
    raise exception 'A route name set from a connected app cannot mention heart rate.' using errcode = 'MCPV1';
  end if;

  select * into v_held from public.routes r where r.id = v_route and r.user_id = v_uid for update;
  if not found then
    raise exception 'No saved route of the runner''s own has that id; call list_saved_routes.' using errcode = 'MCPV1';
  end if;
  if v_held.is_public is true or v_held.followers_only or v_held.club_id is not null
     or exists (select 1 from public.route_shares s where s.route_id = v_route) then
    raise exception 'Other people can see this route, so its name can only be changed in Threkir.'
      using errcode = 'MCPV1';
  end if;
  -- The app was never shown the old name, so it could not put it back.
  if not private.mcp_saved_route_name_shown(v_held.name) then
    raise exception 'This route''s name is not shared with connected apps, so it can only be changed in Threkir.'
      using errcode = 'MCPV1';
  end if;

  if v_name is distinct from v_held.name then
    update public.routes r set name = v_name, updated_at = now() where r.id = v_route and r.user_id = v_uid;
  end if;

  return jsonb_build_object(
    'changed', v_name is distinct from v_held.name,
    'route', private.mcp_saved_route_item(v_route),
    'undo', case when v_name is distinct from v_held.name
                 then jsonb_build_object('route_id', v_route, 'name', v_held.name) end);
end;
$$;

revoke execute on function public.mcp_rename_saved_route(jsonb) from public, anon, authenticated;
grant execute on function public.mcp_rename_saved_route(jsonb) to mcp_connector, service_role;

-- ─────────────────────────── Link a run ───────────────────────────

create or replace function public.mcp_link_run_to_route(payload jsonb)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.mcp_saved_routes_gate();
  v_run uuid;
  v_route uuid;
  v_link boolean := true;
  v_held uuid;
begin
  perform private.mcp_saved_routes_check_change(v_uid, payload, array['run_id', 'route_id', 'linked']);
  v_run := private.mcp_saved_routes_id(payload, 'run_id');
  v_route := private.mcp_saved_routes_id(payload, 'route_id');
  if payload ? 'linked' then
    if jsonb_typeof(payload -> 'linked') <> 'boolean' then
      raise exception 'linked is true to link the run to the route, false to take that link off.' using errcode = 'MCPV1';
    end if;
    v_link := (payload ->> 'linked')::boolean;
  end if;

  perform 1 from public.routes r where r.id = v_route and r.user_id = v_uid for key share;
  if not found then
    raise exception 'No saved route of the runner''s own has that id; call list_saved_routes.' using errcode = 'MCPV1';
  end if;
  select r.route_id into v_held
    from public.runs r
   where r.id = v_run and r.user_id = v_uid
     and not private.mcp_source_hidden(r.source)
     and (r.metadata -> 'in_progress') is distinct from 'true'::jsonb
     for update;
  if not found then
    raise exception 'No finished run of the runner''s that a connected app can read has that id.' using errcode = 'MCPV1';
  end if;
  if v_held is not null and v_held <> v_route then
    raise exception 'That run is already linked to another route, and a connected app cannot move it.'
      using errcode = 'MCPV1';
  end if;

  if v_link and v_held is null then
    update public.runs r set route_id = v_route where r.id = v_run and r.user_id = v_uid;
  elsif not v_link and v_held is not null then
    if exists (select 1 from public.segment_efforts e where e.run_id = v_run) then
      raise exception 'That run holds segment times on this route, and taking the link off would delete them, so it stays.'
        using errcode = 'MCPV1';
    end if;
    update public.runs r set route_id = null where r.id = v_run and r.user_id = v_uid;
  end if;

  return jsonb_build_object(
    'changed', v_link is distinct from (v_held is not null),
    'run_id', v_run,
    'linked', v_link,
    'route', private.mcp_saved_route_item(v_route),
    'undo', case when v_link is distinct from (v_held is not null)
                 then jsonb_build_object('run_id', v_run, 'route_id', v_route, 'linked', not v_link) end);
end;
$$;

revoke execute on function public.mcp_link_run_to_route(jsonb) from public, anon, authenticated;
grant execute on function public.mcp_link_run_to_route(jsonb) to mcp_connector, service_role;
