-- The Claude connector's feature flags in one read per request (decisions
-- § 3046).
--
-- The mcp function read each tool group's flag through its own RPC
-- (public.mcp_food_log_enabled, public.mcp_plan_write_enabled), one round
-- trip per flag per request, and every new gate added another. This answers
-- every connector flag in one query, as a jsonb object of booleans keyed by
-- the flag's name without its `mcp_` prefix: `{"food_log": false,
-- "plan_write": true}`. A missing row is false, as everywhere else that reads
-- private.feature_flags. A new gate is one row in the `values` list below and
-- one key in functions/mcp/tool_flags.ts.
--
-- It does not check private.mcp_session_live(): a flag is deploy
-- configuration, not the runner's data, and every gated path checks the
-- session where it reads or writes (the food_log policy, the plan write gate,
-- mcp_spend_tool_call). A revoked token learns only which tool groups exist,
-- which tools/list already says.
--
-- The SQL-side readers stay: private.mcp_food_log_enabled() (the food_log
-- policies) and private.mcp_plan_write_enabled() (the plan write gate). Only
-- the two public wrappers the function called go.
--
-- Lock: function DDL only; no table is touched.

create or replace function public.mcp_tool_flags()
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select jsonb_object_agg(n.key, coalesce(f.enabled, false))
    from (values
      ('food_log', 'mcp_food_log'),
      ('food_write', 'mcp_food_write'),
      ('plan_write', 'mcp_plan_write'),
      ('training_write', 'mcp_training_write')
    ) as n(key, flag)
    left join private.feature_flags f on f.name = n.flag;
$$;

revoke execute on function public.mcp_tool_flags() from public, anon, authenticated;
grant execute on function public.mcp_tool_flags() to mcp_connector, service_role;

drop function if exists public.mcp_food_log_enabled();
drop function if exists public.mcp_plan_write_enabled();
