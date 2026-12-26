-- Names the connector's database side still got wrong (decisions § 3405).
--
--   1. public.mcp_gym_routines() answers `made_by_connected_app`. A backend
--      release applies migrations before it deploys functions, so the mcp
--      function already running reads this database for a while: it reads
--      `made_by_claude`, which stays beside the new column, with the same
--      value, for one release. A later migration drops it.
--   2. public.connector_request_app_name() names the app behind a repeat
--      request. Auth approves a request from an app approved before as soon as
--      the consent page reads it, and answers with the redirect alone, so a
--      runner with several connected apps was not told which one is asking. The
--      request's row keeps the client until the app exchanges its code, when
--      Auth deletes it.
--
-- Lock: functions only. The drop and the create are one transaction, so no
-- caller finds the function missing.

set local lock_timeout = '5s';

-- From 20280410100000_connector_consent_page.sql.
drop function public.mcp_gym_routines();

create function public.mcp_gym_routines()
returns table (
  id uuid,
  title text,
  title_withheld boolean,
  notes text,
  notes_withheld boolean,
  exercise_count integer,
  made_by_claude boolean,
  made_by_connected_app boolean,
  is_public_template boolean,
  updated_at timestamptz,
  exercises jsonb
)
language sql
stable
security definer
set search_path = ''
as $$
  select r.id,
         case when not private.mcp_mentions_heart_rate(r.title) then r.title end,
         private.mcp_mentions_heart_rate(r.title),
         case when not private.mcp_mentions_heart_rate(r.notes) then nullif(btrim(r.notes), '') end,
         private.mcp_mentions_heart_rate(r.notes),
         r.exercise_count::integer,
         made.by_connected_app,
         made.by_connected_app,
         r.is_public_template,
         r.last_modified_at,
         coalesce((
           select jsonb_agg(jsonb_build_object(
                    'name', e.exercise_name,
                    'modality', e.modality,
                    'superset_group', e.superset_group,
                    'notes', case when not private.mcp_mentions_heart_rate(e.notes) then e.notes end,
                    'sets', coalesce((
                      select jsonb_agg(jsonb_build_object(
                               'set_type', s.set_type,
                               'reps_min', s.target_reps_min,
                               'reps_max', s.target_reps_max,
                               'weight_kg', s.target_weight_kg,
                               'percent_1rm', s.target_percent_1rm,
                               'rpe', s.target_rpe,
                               'rest_s', s.rest_s,
                               'duration_s', s.target_duration_s,
                               'distance_m', s.target_distance_m) order by s.set_index, s.id)
                        from public.gym_routine_sets s
                       where s.routine_exercise_id = e.id), '[]'::jsonb))
                  order by e.position, e.superset_order nulls first, e.id)
             from public.gym_routine_exercises e
            where e.routine_id = r.id
         ), '[]'::jsonb)
    from public.gym_routines r
   cross join lateral (
     select exists (select 1 from private.mcp_gym_routine_requests q
                     where q.user_id = r.author_id and q.routine_id = r.id) as by_connected_app
   ) made
   where r.author_id = auth.uid()
     and private.mcp_session_live()
     and private.mcp_page_lists('gym')
     and r.club_id is null
   order by r.last_modified_at desc, r.id
   limit 101;
$$;

revoke execute on function public.mcp_gym_routines() from public, anon, authenticated;
grant execute on function public.mcp_gym_routines() to mcp_connector, service_role;

create function public.connector_request_app_name(p_authorization_id text)
returns text
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_client uuid;
begin
  if v_uid is null or private.request_client_id() is not null then
    raise exception 'connector_request_app_name: only the runner''s own session may ask' using errcode = '42501';
  end if;

  select a.client_id into v_client
    from auth.oauth_authorizations a
   where a.authorization_id = p_authorization_id
     and a.user_id = v_uid
     and a.status::text = 'approved'
     and a.expires_at > now();
  if not found then
    raise exception 'connector_request_app_name: no open request of yours has that id' using errcode = '42501';
  end if;
  return private.oauth_client_name(v_client::text);
end;
$$;

comment on function public.connector_request_app_name(text) is
  'The name the app behind one of the signed-in runner''s own open, already approved authorization requests registered. '
  'An unknown, expired, used or other runner''s request is refused alike, and so is a connected app''s token (decisions § 3405).';

revoke execute on function public.connector_request_app_name(text) from public, anon;
grant execute on function public.connector_request_app_name(text) to authenticated;
