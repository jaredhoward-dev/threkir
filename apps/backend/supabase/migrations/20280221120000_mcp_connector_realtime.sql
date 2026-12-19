-- Supabase Realtime gives a Claude connector's token nothing (issue #1650,
-- decisions § 3046).
--
-- Realtime takes the same JWT as PostgREST and acts as its `role` claim, so a
-- connector token reaches it as mcp_connector (§ 3036). What that yields:
--
--   * Postgres Changes: Realtime's realtime.apply_rls() sends an INSERT or
--     UPDATE only when the role can SELECT the row's primary key and RLS shows
--     it the row, and builds the payload from the columns the role may SELECT.
--     A DELETE skips RLS and carries the primary key columns the role may
--     SELECT. None of the tables the role reads is in the supabase_realtime
--     publication, so a subscription to them is refused, and the role holds no
--     column of any table that is; mcp_connector_realtime_test.sql fails the
--     day either stops being true.
--   * Private broadcast and presence: realtime.authorize() reads and writes
--     realtime.messages as the role. The role has no USAGE on schema realtime
--     and no grant on the table, and no migration here writes a policy on it,
--     so every check fails. The restrictive policy below keeps it closed if a
--     later migration grants the schema to PUBLIC or writes a `to public`
--     policy: a restrictive policy is AND-ed with every permissive one.
--   * Public channels carry no authorization in Realtime: any valid JWT, the
--     publishable anon key included, joins them, so the token gains nothing
--     there that an anonymous visitor lacks.
--
-- realtime.messages belongs to the Realtime service, which creates it in its
-- own tenant migrations. Where it is not there yet the policy is skipped
-- rather than the file failing; the test asserts it wherever the table exists.
--
-- Lock: a policy is a catalogue-only ACCESS EXCLUSIVE on realtime.messages,
-- held to commit; nothing is scanned (docs/backend/migration_locks.md).

do $$
begin
  if to_regclass('realtime.messages') is not null
     and not exists (
       select 1 from pg_policy
        where polrelid = 'realtime.messages'::regclass
          and polname = 'mcp connector joins no channel'
     ) then
    execute 'create policy "mcp connector joins no channel" on realtime.messages '
            'as restrictive for all to mcp_connector using (false) with check (false)';
  end if;
end;
$$;
