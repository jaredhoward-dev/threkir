-- The connector's session read holds back a title that names a heart rate
-- (issue #1684, decisions § 3605).
--
-- public.mcp_session_workouts() returned gym_workouts.title as stored, while
-- public.mcp_gym_workouts() reads the same column of the same table through
-- private.mcp_mentions_heart_rate and answers null plus title_withheld. A
-- session workout's title is free text the runner can change after logging
-- ("Recovery flow, HR under 120"), and heart rate is never sent to a
-- connected app, with or without health-data consent. The session read now
-- applies the gym read's rule: the title is null when it names a heart rate,
-- and the new title_withheld column says so.
--
-- The plan's own title, the movement names and the check-in question are not
-- screened here: they come from other reads and are unchanged.
--
-- Lock: no table is touched. The return type gains a column, so the function
-- is dropped and re-created in one transaction and its grants are stated
-- again; a call in flight finishes on the old definition
-- (docs/backend/migration_locks.md).

drop function public.mcp_session_workouts(timestamptz, timestamptz, text, uuid, integer);

-- From 20280410100000_connector_consent_page.sql, plus the title hold-back.
create function public.mcp_session_workouts(
  p_from timestamptz default null,
  p_to timestamptz default null,
  p_plan_id text default null,
  p_workout_id uuid default null,
  p_limit integer default 30
)
returns table (
  id uuid,
  started_at timestamptz,
  title text,
  title_withheld boolean,
  duration_s integer,
  plan_id text,
  adherence jsonb,
  step_results jsonb,
  checkin jsonb
)
language sql
stable
security definer
set search_path = ''
as $$
  select g.id, g.started_at,
         case when not private.mcp_mentions_heart_rate(g.title) then g.title end,
         private.mcp_mentions_heart_rate(g.title),
         g.duration_s,
         g.metadata ->> 'session_plan_id',
         g.metadata -> 'session_adherence',
         g.metadata -> 'session_step_results',
         case when public.has_health_data_consent()
              then g.metadata -> 'session_checkin'
         end
    from public.gym_workouts g
   where g.user_id = auth.uid()
     and private.mcp_session_live()
     and private.mcp_page_lists('sessions')
     and g.metadata ->> 'session_plan_id' is not null
     and (p_workout_id is null or g.id = p_workout_id)
     and (p_from is null or g.started_at >= p_from)
     and (p_to is null or g.started_at < p_to)
     and (p_plan_id is null or g.metadata ->> 'session_plan_id' = p_plan_id)
   order by g.started_at desc
   limit least(greatest(coalesce(p_limit, 30), 1), 101);
$$;

revoke execute on function public.mcp_session_workouts(timestamptz, timestamptz, text, uuid, integer)
  from public, anon, authenticated;
grant execute on function public.mcp_session_workouts(timestamptz, timestamptz, text, uuid, integer)
  to mcp_connector, service_role;
