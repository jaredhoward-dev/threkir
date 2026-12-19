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
--     publication. Measured on a local stack (2026-12-18), a role holding no
--     column of a published table is NOT refused: Realtime delivers each
--     change with an empty record, so the token still learns that a
--     notification, a coach message or a live ping arrived, and when. The
--     block at the end closes that: for every published table the role gets
--     SELECT on the primary key columns only, so apply_rls() takes its RLS
--     path, and a restrictive `using (false)` policy, so that path shows it no
--     row and nothing is sent (re-measured: 0 events to the connector, the
--     owner's subscription unchanged). PostgREST reads of those tables return
--     no rows for the same reason.
--     The key grant has a price: a DELETE skips RLS and carries every primary
--     key column the role may SELECT, and subscription_check_filters lets the
--     role filter on any column it may SELECT. On a table whose primary key
--     names a user (club_members (club_id, user_id), event_attendees
--     (event_id, user_id)) that would hand the connector anyone's club leaves and un-RSVPs, by
--     user id. So the key is granted only when no key column identifies a
--     user: none is named user_id, *_user_id, author_id, owner_id, athlete_id
--     or coach_id, and none sits in a foreign key to auth.users or
--     public.profiles. Such a table gets the policy and no grant: Realtime
--     then sends the connector an INSERT, UPDATE or DELETE notice with an
--     empty record (the time a change happened, no id), which is less than a
--     user id. mcp_connector_realtime_test.sql fails when a user-identifying
--     key column is granted, and when a table with a safe key lacks the grant
--     or the policy (measured: the policy alone still sends an empty INSERT).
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

-- Postgres Changes: every published table answers the role with no row.
-- Its primary key is granted so apply_rls() takes the RLS path, where the
-- restrictive policy suppresses INSERT and UPDATE; without the grant the role
-- still receives each change with an empty record (measured). DELETE events
-- skip RLS and column privileges alike: Realtime sends the key, user ids
-- included where the key has one (club_members, event_attendees), to every
-- subscriber of a published table whatever its grants (measured 2026-12-18:
-- a role holding no column of club_members received {club_id, user_id}, as
-- did a first-party session for someone else's membership). Withholding the
-- grant therefore hides nothing on DELETE and only loses the INSERT/UPDATE
-- suppression; the DELETE exposure is a platform property raised separately.
do $$
declare
  t record;
  k record;
begin
  for t in
    select format('%I.%I', pt.schemaname, pt.tablename)::regclass as rel
      from pg_publication_tables pt
     where pt.pubname = 'supabase_realtime'
  loop
    for k in
      select a.attname
        from pg_index i
        join pg_attribute a on a.attrelid = i.indrelid and a.attnum = any(i.indkey)
       where i.indrelid = t.rel and i.indisprimary
    loop
      execute format('grant select (%I) on %s to mcp_connector', k.attname, t.rel);
    end loop;
    if not exists (
      select 1 from pg_policy
       where polrelid = t.rel and polname = 'mcp connector reads none'
    ) then
      execute format(
        'create policy "mcp connector reads none" on %s '
        'as restrictive for select to mcp_connector using (false)', t.rel);
    end if;
  end loop;
end;
$$;
