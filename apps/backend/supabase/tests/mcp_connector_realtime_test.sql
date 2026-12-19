-- Pins migration 20280221120000 (decisions § 3046): Supabase Realtime gives a
-- Claude connector's token (role mcp_connector) nothing.
--
-- Realtime's realtime.apply_rls() sends a Postgres Changes INSERT or UPDATE
-- only to a role holding SELECT on the row's primary key, with the columns it
-- holds SELECT on, and a DELETE's primary key with no RLS check at all. So
-- the role must hold no column of any published table, and nothing it reads
-- may be published. Private channels are checked by realtime.authorize()
-- reading and writing realtime.messages as the role.
--
--   1. None of the tables the connector reads is in supabase_realtime.
--   2. mcp_connector holds SELECT on no column of a published table.
--   3. mcp_connector has no USAGE on schema realtime and no privilege on
--      realtime.messages.
--   4. realtime.messages carries the restrictive deny for mcp_connector
--      wherever the Realtime service has created it.

begin;
select plan(7);

select is(
  array(
    select pt.schemaname || '.' || pt.tablename
      from pg_publication_tables pt
     where pt.pubname = 'supabase_realtime'
       and (pt.schemaname || '.' || pt.tablename) = any(array[
         'public.runs', 'public.training_plans', 'public.plan_weeks', 'public.plan_workouts',
         'public.personal_records', 'public.gym_workouts', 'public.session_plans',
         'public.session_plan_blocks', 'public.session_plan_items', 'public.food_log'
       ])
     order by 1
  ),
  '{}'::text[],
  'no table the connector reads is in the supabase_realtime publication'
);

select is(
  array(
    select pt.schemaname || '.' || pt.tablename || '.' || a.attname
      from pg_publication_tables pt
      join pg_attribute a
        on a.attrelid = format('%I.%I', pt.schemaname, pt.tablename)::regclass
       and a.attnum > 0
       and not a.attisdropped
     where pt.pubname = 'supabase_realtime'
       and has_column_privilege('mcp_connector', a.attrelid, a.attnum, 'SELECT')
       and not exists (
         select 1 from pg_index i
          where i.indrelid = a.attrelid and i.indisprimary and a.attnum = any(i.indkey))
     order by 1
  ),
  '{}'::text[],
  'mcp_connector holds SELECT on no column of a published table beyond its primary key'
);

select is(
  array(
    select pt.schemaname || '.' || pt.tablename
      from pg_publication_tables pt
     where pt.pubname = 'supabase_realtime'
       and not exists (
         select 1 from pg_policy p
          where p.polrelid = format('%I.%I', pt.schemaname, pt.tablename)::regclass
            and not p.polpermissive
            and p.polcmd in ('r', '*')
            and 'mcp_connector'::regrole = any(p.polroles)
            and pg_get_expr(p.polqual, p.polrelid) = 'false')
     order by 1
  ),
  '{}'::text[],
  'every published table shows mcp_connector no row, so Postgres Changes send it nothing (an unreadable table still sent an empty record)'
);

select ok(
  exists (select 1 from pg_publication where pubname = 'supabase_realtime'),
  'the supabase_realtime publication exists, so the two reads above are not vacuous'
);

select ok(
  to_regnamespace('realtime') is null
    or not has_schema_privilege('mcp_connector', 'realtime', 'USAGE'),
  'mcp_connector has no USAGE on schema realtime'
);

select ok(
  to_regclass('realtime.messages') is null
    or not (
      has_table_privilege('mcp_connector', 'realtime.messages', 'SELECT')
      or has_table_privilege('mcp_connector', 'realtime.messages', 'INSERT')
      or has_table_privilege('mcp_connector', 'realtime.messages', 'UPDATE')
      or has_table_privilege('mcp_connector', 'realtime.messages', 'DELETE')
    ),
  'mcp_connector holds no privilege on realtime.messages, so no private channel authorizes it'
);

select ok(
  to_regclass('realtime.messages') is null
    or exists (
      select 1 from pg_policy p
       where p.polrelid = 'realtime.messages'::regclass
         and p.polname = 'mcp connector joins no channel'
         and not p.polpermissive
         and p.polcmd = '*'
         and p.polroles = array['mcp_connector'::regrole::oid]
         and pg_get_expr(p.polqual, p.polrelid) = 'false'
         and pg_get_expr(p.polwithcheck, p.polrelid) = 'false'
    ),
  'realtime.messages denies mcp_connector with a restrictive policy'
);

select * from finish();
rollback;
