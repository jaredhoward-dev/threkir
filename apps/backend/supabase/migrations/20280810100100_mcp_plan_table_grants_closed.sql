-- The connector's role loses its column SELECT on the three plan tables
-- (decisions § 3644, finishing § 3629).
--
-- 20280805100100 / 100200 took `training_plans.name` and
-- `plan_workouts.pace_zone` / `race_name` from `mcp_connector` and left its
-- other columns on `training_plans`, `plan_weeks` and `plan_workouts`. Those
-- grants have no reader:
--   * the `mcp` Edge Function selects from `runs` and `session_plans` only;
--     plans come through `mcp_training_plans()` / `mcp_plan_workouts()` and
--     the plan write functions, all SECURITY DEFINER;
--   * no SECURITY INVOKER function the role may execute reads one of the
--     three (the few open to it through PUBLIC read clubs, event answers,
--     run kudos and comments, route tags and race listings);
--   * 20280221120000 keeps the role out of Realtime altogether;
--   * no select policy on any other table the role reads names a column of
--     these three. The policy walk in 20280219100000 granted
--     `training_plans.club_id` and `is_public_template` only because
--     `plan_weeks`' own policies read them, and `plan_weeks` is no longer
--     read.
--
-- By column, never `revoke select on <table>`: a table-level revoke is the
-- form that broke these reads once (§ 3629). The columns come from the
-- catalogue, not from a typed list, because the policy walk granted some that
-- no migration names. A column that a select policy on a table outside these
-- three still references, for a role this one runs as, is kept and reported:
-- revoking it would fail that table's read with 42501.
--
-- The role's policies on the three tables stay. They are what keeps the rows
-- closed if a column is ever granted again, and dropping them would take
-- ACCESS EXCLUSIVE on three busy tables whose policies read each other.
--
-- ── Locks (docs/backend/migration_locks.md) ──
-- REVOKE on columns updates pg_attribute rows and takes no lock that blocks a
-- read or a write of the table. No policy, no function, no rows.

set local lock_timeout = '5s';

do $$
declare
  v_role oid := 'mcp_connector'::regrole::oid;
  v_plan oid[] := array[
    'public.training_plans'::regclass, 'public.plan_weeks'::regclass, 'public.plan_workouts'::regclass
  ]::oid[];
  r record;
begin
  if exists (
    select 1
      from pg_class c, aclexplode(c.relacl) x
     where c.oid = any (v_plan) and x.grantee = v_role and x.privilege_type = 'SELECT'
  ) then
    raise exception 'mcp_connector holds table-level SELECT on a plan table; a column revoke would be a no-op';
  end if;

  for r in
    select a.attrelid::regclass as rel,
           a.attname,
           exists (
             select 1
               from pg_depend d
               join pg_policy p on d.classid = 'pg_policy'::regclass and d.objid = p.oid
              where d.refclassid = 'pg_class'::regclass
                and d.refobjid = a.attrelid
                and d.refobjsubid = a.attnum
                and not (p.polrelid = any (v_plan))
                and p.polcmd in ('r', '*')
                and (0::oid = any (p.polroles) or v_role = any (p.polroles))
           ) as read_by_policy
      from pg_attribute a
     where a.attrelid = any (v_plan)
       and a.attnum > 0
       and not a.attisdropped
       and exists (
         select 1 from aclexplode(a.attacl) x
          where x.grantee = v_role and x.privilege_type = 'SELECT')
     order by 1, 2
  loop
    if r.read_by_policy then
      raise notice 'mcp_connector keeps select (%) on %: a policy on another table reads it', r.attname, r.rel;
    else
      execute format('revoke select (%I) on %s from mcp_connector', r.attname, r.rel);
    end if;
  end loop;
end;
$$;
