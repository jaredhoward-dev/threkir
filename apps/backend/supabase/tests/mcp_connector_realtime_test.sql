-- Pins migration 20280221120000 (decisions § 3046): Supabase Realtime gives a
-- Claude connector's token (role mcp_connector) no row and no user id.
--
-- Realtime's realtime.apply_rls() sends a Postgres Changes INSERT or UPDATE
-- with an empty record to a role holding no column of a published table
-- (measured), and runs RLS only for a role holding SELECT on the row's
-- primary key. So every published table gives the role its key columns and a
-- restrictive `using (false)` policy, and RLS sends it nothing. A DELETE
-- skips RLS and column privileges: Realtime sends the key, user ids included
-- where the key has one, to every subscriber whatever its grants (measured
-- 2026-12-18 for both a connector and a first-party session), so the grant
-- exposes nothing on DELETE that was not already sent; that platform
-- behaviour is tracked separately.
-- Private channels are checked by realtime.authorize() reading and writing
-- realtime.messages as the role.
--
--   1. None of the tables the connector's data comes from is in
--      supabase_realtime, the plan tables it reads only through functions
--      included.
--   2. mcp_connector holds SELECT on no non-key column of a published table.
--   3. It holds SELECT on every key column of every published table
--      (notifications and the user-keyed club_members named as well).
--   4. Every published table carries the restrictive deny.
--   5. No USAGE on schema realtime, no privilege on realtime.messages, and the
--      restrictive deny there wherever the Realtime service created it.

begin;
select plan(9);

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
  'no table the connector''s data comes from is in the supabase_realtime publication'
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

create temp table published_key on commit drop as
select format('%I.%I', pt.schemaname, pt.tablename)::regclass as rel,
       pt.schemaname || '.' || pt.tablename || '.' || a.attname as col,
       a.attnum
  from pg_publication_tables pt
  join pg_index i
    on i.indrelid = format('%I.%I', pt.schemaname, pt.tablename)::regclass and i.indisprimary
  join pg_attribute a on a.attrelid = i.indrelid and a.attnum = any(i.indkey)
 where pt.pubname = 'supabase_realtime';

select is(
  array(
    select k.col
      from published_key k
     where not has_column_privilege('mcp_connector', k.rel, k.attnum, 'SELECT')
     order by 1
  ),
  '{}'::text[],
  'mcp_connector holds every key column of every published table, so Realtime takes its RLS path and the restrictive policy suppresses INSERT and UPDATE (without the grant an empty record still arrived)'
);

select ok(
  exists (select 1 from published_key k where k.col = 'public.notifications.id')
  and exists (select 1 from published_key k where k.col = 'public.club_members.user_id'),
  'notifications and a user-keyed table (club_members) are published, so the reads above are not vacuous'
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
