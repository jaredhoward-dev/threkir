-- The connector's role loses its column SELECT on food_log (decisions § 3645).
--
-- 20280807100200 made `mcp_list_food_log` SECURITY DEFINER, and it was the
-- last thing that read the table as `mcp_connector`: the `mcp` Edge Function
-- selects from `runs` and `session_plans` only, no SECURITY INVOKER function
-- the role may execute reads food_log, the table is not published to
-- Realtime, and no policy on another table names it.
--
-- By column, never `revoke select on <table>`, and from the catalogue rather
-- than a typed list, as 20280807100100 does. A column a select policy on
-- another table still reads for this role is kept and reported.
--
-- The role's policies on food_log stay, so its rows are still closed if a
-- column is ever granted again.
--
-- ── Locks (docs/backend/migration_locks.md) ──
-- REVOKE on columns blocks no read or write of the table. No rows written.

set local lock_timeout = '5s';

do $$
declare
  v_role oid := 'mcp_connector'::regrole::oid;
  v_rel oid := 'public.food_log'::regclass::oid;
  r record;
begin
  if exists (
    select 1
      from pg_class c, aclexplode(c.relacl) x
     where c.oid = v_rel and x.grantee = v_role and x.privilege_type = 'SELECT'
  ) then
    raise exception 'mcp_connector holds table-level SELECT on food_log; a column revoke would be a no-op';
  end if;

  for r in
    select a.attname,
           exists (
             select 1
               from pg_depend d
               join pg_policy p on d.classid = 'pg_policy'::regclass and d.objid = p.oid
              where d.refclassid = 'pg_class'::regclass
                and d.refobjid = v_rel
                and d.refobjsubid = a.attnum
                and p.polrelid <> v_rel
                and p.polcmd in ('r', '*')
                and (0::oid = any (p.polroles) or v_role = any (p.polroles))
           ) as read_by_policy
      from pg_attribute a
     where a.attrelid = v_rel
       and a.attnum > 0
       and not a.attisdropped
       and exists (
         select 1 from aclexplode(a.attacl) x
          where x.grantee = v_role and x.privilege_type = 'SELECT')
     order by a.attnum
  loop
    if r.read_by_policy then
      raise notice 'mcp_connector keeps select (%) on food_log: a policy on another table reads it', r.attname;
    else
      execute format('revoke select (%I) on public.food_log from mcp_connector', r.attname);
    end if;
  end loop;
end;
$$;
