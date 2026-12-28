-- When the server took each race ping (decisions § 3544).
--
-- `at` is the runner's own clock, and a ping held back by a dead spot arrives
-- with an old one, so nothing on the row said which pings are new since a
-- reader last asked. received_at does, and a trigger sets it whatever the
-- client sends: clients hold a table-level INSERT, so a column default alone
-- could be overridden.
--
-- clock_timestamp() and not now(): the closer the stamp is to the commit, the
-- shorter the time in which a reader can pass it before it is visible.
--
-- No default on the column: now() would rewrite every stored ping under ACCESS
-- EXCLUSIVE. Older pings stay null. They are never "new", and the read of the
-- whole board does not look at this column.
--
-- Lock: ACCESS EXCLUSIVE on race_pings, catalogue-only. The index is the next
-- file, so that its scan does not run under this lock.

alter table public.race_pings
  add column if not exists received_at timestamptz;

comment on column public.race_pings.received_at is
  'When the server took the ping, set by a trigger over anything the client '
  'sent. Null on pings from before 20280726700000. `at` is the runner''s clock.';

create or replace function private.race_pings_stamp_received()
returns trigger
language plpgsql
set search_path = public
as $$
begin
  new.received_at := clock_timestamp();
  return new;
end;
$$;

revoke execute on function private.race_pings_stamp_received() from public, anon, authenticated;

create or replace trigger race_pings_stamp_received_before_insert
  before insert on public.race_pings
  for each row execute function private.race_pings_stamp_received();
