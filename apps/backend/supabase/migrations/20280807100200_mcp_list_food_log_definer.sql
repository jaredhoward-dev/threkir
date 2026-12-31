-- `mcp_list_food_log` becomes SECURITY DEFINER like every other connector
-- read, and the connector's role loses EXECUTE on the heart-rate screen
-- (decisions § 3645, closing what § 3629 left).
--
-- It was the one connector read that ran as `mcp_connector`: SECURITY INVOKER
-- on purpose (20280613100000), so that the role's food_log policies decided
-- what it saw. Running as the role is also why the role kept EXECUTE on
-- `private.mcp_mentions_heart_rate(text)`, which the body calls on every row.
--
-- The body now states each condition those policies applied, so none is lost
-- with the move:
--   * the caller's own rows                  (was: "mcp connector reads own food log")
--   * a live session                         (same policy, private.mcp_session_live)
--   * health-data consent                    (same policy, has_health_data_consent;
--                                             here private.health_data_consented, as
--                                             mcp_water_intake reads it)
--   * the `mcp_food_log` flag                (same policy, private.mcp_food_log_enabled)
--   * a consent page that listed food        ("mcp connector reads what its consent
--                                             page listed", private.mcp_page_lists)
-- A call that fails any of them reads no rows, as before: the tool's reply is
-- built from the flags, not from an error here.
--
-- The role's column SELECT on food_log and its three policies there stay.
-- Nothing in the `mcp` function reads the table as the role any more, but the
-- pgTAP suites still read it directly to pin those policies; closing the
-- grant is its own change, by column (see follow-ups).
--
-- ── Locks (docs/backend/migration_locks.md) ──
-- Functions only: no table lock, no rows written.

set local lock_timeout = '5s';

create or replace function public.mcp_list_food_log(p_from timestamptz, p_to timestamptz, p_limit integer)
returns setof jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select jsonb_build_object(
           'id', f.id,
           'started_at', f.started_at,
           'item_name', case when not private.mcp_mentions_heart_rate(f.item_name) then f.item_name end,
           'meal_slot', f.meal_slot,
           'calories', f.calories,
           'protein_g', f.protein_g,
           'carbs_g', f.carbs_g,
           'fat_g', f.fat_g,
           'fiber_g', f.fiber_g,
           'sugar_g', f.sugar_g,
           'sodium_mg', f.sodium_mg,
           'saturated_fat_g', f.saturated_fat_g,
           'cholesterol_mg', f.cholesterol_mg,
           'is_estimate', f.is_estimate,
           'logged_by_connector', f.logged_by_connector)
    from public.food_log f
   where f.user_id = (select auth.uid())
     and (select private.mcp_session_live())
     and (select private.mcp_food_log_enabled())
     and (select private.mcp_page_lists('food'))
     and (select private.health_data_consented((select auth.uid())))
     and f.started_at >= p_from and f.started_at < p_to
   order by f.started_at desc, f.id desc
   limit least(greatest(coalesce(p_limit, 0), 0), 1000);
$$;

revoke execute on function public.mcp_list_food_log(timestamptz, timestamptz, integer) from public, anon, authenticated;
grant execute on function public.mcp_list_food_log(timestamptz, timestamptz, integer) to mcp_connector, service_role;

-- No policy for the role names the screen since 20280805100100 / 100200
-- dropped the two that did, and every other caller is SECURITY DEFINER.
revoke execute on function private.mcp_mentions_heart_rate(text) from mcp_connector;
