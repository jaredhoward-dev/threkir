-- A record of deleted runs, so a phone can drop its own copy (issue #1684
-- P3.1, decisions § 3160).
--
-- The phone keeps every synced run on the device and only ever added missing
-- ones, so a run deleted on web stayed in its history and totals for good. It
-- cannot act on a run merely being absent from the server: a run not uploaded
-- yet, a failed read and another account's session all look the same.
--
--   * public.run_deletions: owner, run id and when. Nothing of the run itself.
--     Owner-only select; no client writes it.
--   * An AFTER DELETE statement trigger on runs writes it, so every path is
--     covered: web, phone, Edge Function, operator SQL, the Strava repair that
--     moves misfiled activities out of runs. One insert per statement, however
--     many runs it deletes.
--   * An AFTER INSERT statement trigger clears the record when the runner's
--     run comes back under the same id: a backup restore, a held activity put
--     back, or a phone saving its copy again. ON CONFLICT DO UPDATE and a
--     skipped insert are not inserts, and add nothing to the transition table.
--   * Account deletion leaves nothing. A record written before it cascades
--     with auth.users; the cascade's own run deletes write none, because the
--     account row is already gone when the trigger looks for it.
--   * deleted_at is clock_timestamp(), not now(): a reader keeps the newest one
--     it has seen as its cursor, and now() is the transaction's start.
--   * Kept 365 days. A phone away longer keeps its copy; it never deletes on
--     absence alone.
--
-- Lock (docs/backend/migration_locks.md): the table is new, so its foreign key
-- scans nothing and holds auth.users for an instant. The two CREATE TRIGGERs
-- take SHARE ROW EXCLUSIVE on runs, no scan: readers go on, writers wait for
-- this file's commit. No row of runs is read or written.

create table public.run_deletions (
  user_id uuid not null references auth.users (id) on delete cascade,
  run_id uuid not null,
  deleted_at timestamptz not null default clock_timestamp(),
  primary key (user_id, run_id)
);

create index run_deletions_user_deleted_at on public.run_deletions (user_id, deleted_at, run_id);
create index run_deletions_deleted_at on public.run_deletions (deleted_at);

comment on table public.run_deletions is
  'Ids of runs deleted from the account, so a phone drops its own copy. Written only by triggers on runs; cleared when the run is inserted again. Purged 365 days after deleted_at (purge_stale_run_deletions).';

alter table public.run_deletions enable row level security;

create policy "run_deletions owner read"
  on public.run_deletions
  for select
  to authenticated
  using (user_id = (select auth.uid()));

revoke all on public.run_deletions from public, anon, authenticated;
grant select on public.run_deletions to authenticated;
grant all on public.run_deletions to service_role;

create or replace function private.record_run_deletions()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into public.run_deletions (user_id, run_id, deleted_at)
  select o.user_id, o.id, clock_timestamp()
    from old_runs o
   where exists (select 1 from auth.users u where u.id = o.user_id)
  on conflict (user_id, run_id) do update set deleted_at = excluded.deleted_at;
  return null;
end;
$$;

revoke execute on function private.record_run_deletions() from public, anon, authenticated;

create or replace function private.clear_run_deletions()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  delete from public.run_deletions d
   using new_runs n
   where d.user_id = n.user_id and d.run_id = n.id;
  return null;
end;
$$;

revoke execute on function private.clear_run_deletions() from public, anon, authenticated;

create trigger runs_record_deletions
  after delete on public.runs
  referencing old table as old_runs
  for each statement
  execute function private.record_run_deletions();

create trigger runs_clear_deletions
  after insert on public.runs
  referencing new table as new_runs
  for each statement
  execute function private.clear_run_deletions();

create or replace function private.purge_stale_run_deletions()
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_count integer;
begin
  delete from public.run_deletions d where d.deleted_at < now() - interval '365 days';
  get diagnostics v_count = row_count;
  return v_count;
end;
$$;

revoke execute on function private.purge_stale_run_deletions() from public, anon, authenticated, service_role;

select cron.schedule(
  'purge-stale-run-deletions',
  '47 4 * * *',
  $$select private.purge_stale_run_deletions()$$
);
