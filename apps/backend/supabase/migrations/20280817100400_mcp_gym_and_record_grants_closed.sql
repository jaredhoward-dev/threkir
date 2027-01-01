-- The connector's role loses its column SELECT on gym_workouts and
-- personal_records (decisions § NUM-SRV6, finishing § 3644 and § 3645).
--
-- Neither grant has a reader: the `mcp` Edge Function selects from `runs` and
-- `session_plans` only; gym workouts come through mcp_gym_workouts() and
-- mcp_session_workouts(), records through mcp_personal_records(), all SECURITY
-- DEFINER; no SECURITY INVOKER function the role may execute reads either
-- table.
--
-- By column, never `revoke select on <table>`, and from the catalogue rather
-- than a typed list, as 20280810100100 does. A column read by a select policy
-- on another table the role can select from is kept and reported. gym_sets'
-- policy reads three of gym_workouts' columns, but the role holds no column of
-- gym_sets, so it never runs for it.
--
-- The role's policies on both tables stay, so their rows are still closed if a
-- column is ever granted again.
--
-- ── Locks (docs/backend/migration_locks.md) ──
-- REVOKE on columns blocks no read or write of a table. No rows written.

set local lock_timeout = '5s';

do $$
declare
  v_role oid := 'mcp_connector'::regrole::oid;
  v_rels oid[] := array['public.gym_workouts'::regclass, 'public.personal_records'::regclass]::oid[];
  r record;
begin
  if exists (
    select 1
      from pg_class c, aclexplode(c.relacl) x
     where c.oid = any (v_rels) and x.grantee = v_role and x.privilege_type = 'SELECT'
  ) then
    raise exception 'mcp_connector holds table-level SELECT on gym_workouts or personal_records; a column revoke would be a no-op';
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
                and not (p.polrelid = any (v_rels))
                and p.polcmd in ('r', '*')
                and has_any_column_privilege(v_role, p.polrelid, 'select')
                and (0::oid = any (p.polroles) or v_role = any (p.polroles))
           ) as read_by_policy
      from pg_attribute a
     where a.attrelid = any (v_rels)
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
