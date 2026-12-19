-- One audit row per Claude connector tool call (issue #1650, decisions
-- § 3051): the one gap the connector auth standard proposal found in
-- threkir (docs/architecture/connector_auth_standard_proposal.md).
--
--   * public.mcp_tool_calls: who (the token's user), which OAuth client (the
--     token's `client_id`), which tool, the NAMES of the arguments it was
--     given and never their values, how it ended, and when. A value can be a
--     food name, a note or a date the runner typed; the names come from the
--     tool schemas and say what kind of question was asked without what it
--     was about.
--   * The owner reads their own rows (a Connected apps screen can show what
--     Claude did); nobody writes directly. The only writer is
--     public.mcp_record_tool_call(), which the mcp function calls as the
--     token, and which takes the user and the client from the token, never
--     from an argument. The mcp_connector role holds no grant on the table, so
--     a connector cannot read back what any connector did.
--   * Outcomes: ok, refused (the tool answered an error: bad arguments, a
--     write the database refused, no consent), error (the tool threw),
--     rate_limited and limit_unavailable (mcp_spend_tool_call refused or could
--     not be asked; decisions § 3043). The two limiter refusals spend nothing
--     on the counter, so a looping client could otherwise write a row per
--     attempt without bound: at most one of each is kept per user per minute.
--     Every other outcome is bounded by the limiter's 1000 calls a day.
--   * Retention: 90 days, then purge-stale-mcp-tool-calls deletes the row,
--     daily, the cron pattern of the other retention jobs
--     (docs/compliance/retention.md). Account deletion cascades through the
--     auth.users FK, and the Art 20 export ships the rows
--     (mcp_tool_calls.json, both export rails).
--
-- Lock: a new table, its indexes and policies, and new functions; no existing
-- table is touched (docs/backend/migration_locks.md).

create table public.mcp_tool_calls (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users (id) on delete cascade,
  client_id text not null check (char_length(client_id) between 1 and 255),
  tool text not null check (tool ~ '^[a-z][a-z0-9_]{0,63}$'),
  arg_keys text[] not null default '{}' check (
    cardinality(arg_keys) <= 32
    and array_to_string(arg_keys, ',') ~ '^([a-z][a-z0-9_]{0,63}(,|$))*$'
  ),
  outcome text not null check (outcome in ('ok', 'refused', 'error', 'rate_limited', 'limit_unavailable')),
  created_at timestamptz not null default now()
);

comment on table public.mcp_tool_calls is
  'One row per Claude connector tool call: user, OAuth client, tool, argument '
  'names (never values), outcome. Written only by mcp_record_tool_call(); the '
  'owner reads their own. Purged after 90 days (purge_stale_mcp_tool_calls).';

create index mcp_tool_calls_user_created_idx on public.mcp_tool_calls (user_id, created_at desc);
create index mcp_tool_calls_created_idx on public.mcp_tool_calls (created_at);

alter table public.mcp_tool_calls enable row level security;

create policy "mcp_tool_calls: owner reads own"
  on public.mcp_tool_calls
  for select
  to authenticated
  using ((select auth.uid()) = user_id);

revoke all on public.mcp_tool_calls from public, anon, authenticated;
grant select on public.mcp_tool_calls to authenticated;
grant select, insert, update, delete on public.mcp_tool_calls to service_role;

-- ─────────────────────────── The writer ───────────────────────────

create or replace function public.mcp_record_tool_call(p_tool text, p_arg_keys text[], p_outcome text)
returns void
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_user uuid := auth.uid();
  v_client text := nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'client_id';
  v_keys text[];
begin
  if v_user is null or coalesce(v_client, '') = '' or not private.mcp_session_live() then
    raise exception 'mcp_record_tool_call: no live connector session'
      using errcode = '42501';
  end if;

  select coalesce(array_agg(k order by k), '{}')
    into v_keys
    from (
      select distinct k
        from unnest(coalesce(p_arg_keys, '{}'::text[])) k
       where k ~ '^[a-z][a-z0-9_]{0,63}$'
    ) d;
  v_keys := coalesce(v_keys[1:32], '{}'::text[]);

  if p_outcome in ('rate_limited', 'limit_unavailable') and exists (
    select 1
      from public.mcp_tool_calls c
     where c.user_id = v_user
       and c.outcome = p_outcome
       and c.created_at > now() - interval '1 minute'
  ) then
    return;
  end if;

  insert into public.mcp_tool_calls (user_id, client_id, tool, arg_keys, outcome)
  values (v_user, left(v_client, 255), p_tool, v_keys, p_outcome);
end;
$$;

revoke execute on function public.mcp_record_tool_call(text, text[], text) from public, anon, authenticated;
grant execute on function public.mcp_record_tool_call(text, text[], text) to mcp_connector, service_role;

-- ─────────────────────────── Retention ───────────────────────────

create or replace function public.purge_stale_mcp_tool_calls()
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_count integer;
begin
  delete from public.mcp_tool_calls
   where created_at < now() - interval '90 days';
  get diagnostics v_count = row_count;
  return v_count;
end;
$$;

revoke execute on function public.purge_stale_mcp_tool_calls() from public, anon, authenticated;
grant execute on function public.purge_stale_mcp_tool_calls() to service_role;

select cron.schedule(
  'purge-stale-mcp-tool-calls',
  '19 4 * * *',
  $$select public.purge_stale_mcp_tool_calls()$$
);
