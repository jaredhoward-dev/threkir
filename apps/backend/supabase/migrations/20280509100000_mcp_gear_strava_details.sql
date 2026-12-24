-- Strava's own words stay out of a connected app, as its runs do (decisions
-- § 3035, § 3198). link_strava_gear makes a shoe with the name, brand, model and
-- retired state Strava sent, and marks one the runner typed with the same id
-- when the names match, so the two cannot be told apart and both are withheld.
-- `retired` stays: retiring and tagging depend on it.

create or replace function private.mcp_gear_item(p_gear_id uuid)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select jsonb_build_object(
           'gear_id', g.id,
           'kind', g.kind,
           'name', case when g.strava_gear_id is null and not private.mcp_mentions_heart_rate(g.name) then g.name end,
           'brand', case when g.strava_gear_id is null and not private.mcp_mentions_heart_rate(g.brand) then g.brand end,
           'model', case when g.strava_gear_id is null and not private.mcp_mentions_heart_rate(g.model) then g.model end,
           'purchased_at', g.purchased_at,
           'details_withheld', g.strava_gear_id is not null,
           'retired', g.retired_at is not null,
           'retired_at', case when g.strava_gear_id is null then g.retired_at end,
           'is_default', g.is_default and g.retired_at is null,
           'target_distance_m', g.target_distance_m,
           'total_distance_m',
             coalesce(sum(r.distance_m) filter (where not private.mcp_source_hidden(r.source)), 0)::bigint,
           'run_count', count(r.id) filter (where not private.mcp_source_hidden(r.source)),
           'some_runs_not_included', coalesce(bool_or(private.mcp_source_hidden(r.source)), false))
    from public.gear g
    left join public.run_gear rg on rg.gear_id = g.id
    left join public.runs r on r.id = rg.run_id
   where g.id = p_gear_id
   group by g.id;
$$;

revoke execute on function private.mcp_gear_item(uuid) from public, anon, authenticated;
