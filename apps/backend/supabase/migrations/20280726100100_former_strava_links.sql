-- An account that linked a second Strava athlete still follows deletions made by
-- the first (decisions § 3532, over § 3425).
--
-- integrations holds one Strava row per account, so linking another athlete
-- wrote over the first one's id. The runs the first link imported stayed, and a
-- deletion event for one of them named an athlete nobody here knew.
--
--   1. private.former_strava_links keeps the athletes an account was linked to
--      before, and whether that link had activity:read_all, which decides if a
--      deletion may be believed when nobody is left to ask (§ 3425). Filled by a
--      trigger on integrations (20280726100200) as the id is written over;
--      connecting the athlete again takes the row away.
--   2. strava_links_of_athlete is every account the athlete is or was linked to,
--      for the worker, which read integrations itself before.
--   3. report_strava_deletion records the event for former links too.
--   4. A row goes a day after nothing the account holds could still be deleted
--      on Strava (forget_gone_strava_activities, 20280726100300).
--
-- An event still acts only on accounts linked to the athlete it names, now or
-- before, and only on the runs their own links imported.
--
-- Locks (docs/backend/migration_locks.md): a new, empty table; functions.

create table private.former_strava_links (
  user_id uuid not null references auth.users (id) on delete cascade,
  athlete_id bigint not null,
  read_all boolean not null,
  ended_at timestamptz not null default now(),
  primary key (user_id, athlete_id)
);
create index former_strava_links_athlete on private.former_strava_links (athlete_id);
alter table private.former_strava_links enable row level security;
revoke all on private.former_strava_links from public, anon, authenticated, service_role;

comment on table private.former_strava_links is
  'Strava athletes an account was linked to before the one in integrations, so a deletion there still reaches the runs that link imported (decisions § 3532).';

create or replace function private.strava_scope_reads_all(p_scope text)
returns boolean
language sql
immutable
set search_path = ''
as $$
  select 'activity:read_all' = any (regexp_split_to_array(coalesce(p_scope, ''), '[, ]+'));
$$;

revoke execute on function private.strava_scope_reads_all(text) from public, anon, authenticated, service_role;

create or replace function private.remember_former_strava_link()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.external_id ~ '^[0-9]{1,18}$' then
    delete from private.former_strava_links l
     where l.user_id = new.user_id and l.athlete_id = new.external_id::bigint;
  end if;
  if old.external_id ~ '^[0-9]{1,18}$' then
    insert into private.former_strava_links as l (user_id, athlete_id, read_all)
    values (new.user_id, old.external_id::bigint, private.strava_scope_reads_all(old.scope))
    on conflict (user_id, athlete_id) do update set read_all = excluded.read_all, ended_at = excluded.ended_at;
  end if;
  return null;
exception when others then
  -- Connecting must not fail for this.
  raise warning 'remember_former_strava_link: % (%)', sqlerrm, sqlstate;
  return null;
end;
$$;

revoke execute on function private.remember_former_strava_link() from public, anon, authenticated, service_role;

create or replace function public.strava_links_of_athlete(p_athlete_id bigint)
returns table (user_id uuid, live boolean, read_all boolean)
language sql
stable
security definer
set search_path = ''
as $$
  select i.user_id, i.disconnected_at is null, private.strava_scope_reads_all(i.scope)
    from public.integrations i
   where i.provider = 'strava' and i.external_id = p_athlete_id::text
  union all
  select l.user_id, false, l.read_all
    from private.former_strava_links l
   where l.athlete_id = p_athlete_id
     and not exists (
       select 1 from public.integrations i
        where i.user_id = l.user_id and i.provider = 'strava' and i.external_id = p_athlete_id::text);
$$;

revoke execute on function public.strava_links_of_athlete(bigint) from public, anon, authenticated;
grant execute on function public.strava_links_of_athlete(bigint) to service_role;

comment on function public.strava_links_of_athlete(bigint) is
  'Every account a Strava athlete is or was linked to, whether the link is live, and whether it had activity:read_all. Service role only (decisions § 3532).';

-- From 20280629140100_run_gone_on_strava_stays_gone.sql, for former links too.
create or replace function public.report_strava_deletion(p_athlete_id bigint, p_activity_id bigint, p_event_time bigint)
returns void
language sql
volatile
security definer
set search_path = ''
as $$
  insert into private.reported_strava_deletions (user_id, activity_id, athlete_id, event_time)
  select distinct l.user_id, p_activity_id, p_athlete_id, p_event_time
    from public.strava_links_of_athlete(p_athlete_id) l
  on conflict (user_id, activity_id) do nothing;
$$;

revoke execute on function public.report_strava_deletion(bigint, bigint, bigint) from public, anon, authenticated;
grant execute on function public.report_strava_deletion(bigint, bigint, bigint) to service_role;

create or replace function public.export_former_strava_links(p_user_id uuid)
returns table (athlete_id bigint, read_all boolean, ended_at timestamptz)
language sql
stable
security definer
set search_path = ''
as $$
  select l.athlete_id, l.read_all, l.ended_at
    from private.former_strava_links l
   where l.user_id = p_user_id;
$$;

revoke execute on function public.export_former_strava_links(uuid) from public, anon, authenticated;
grant execute on function public.export_former_strava_links(uuid) to service_role;
