-- The Near you supply counts only what happening_near can show (issue #1596,
-- decisions § 2908).
--
-- 20280130100100 counted wider than the read it measures. Events: a legacy
-- recurring series with a null timezone counted, though
-- private.event_occurrences never expands one, so happening_near never names
-- it. Races: `race_date >= current_date` had no upper bound where
-- happening_near stops at today + 183. An event now counts when it is a
-- one-off starting from now or a recurring series with a timezone; a race
-- counts dated today through today + 183. Body otherwise as 20280130100100.
--
-- Only CREATE OR REPLACE FUNCTION, REVOKE and GRANT: no lock on any table
-- (migration_locks.md). The signature is unchanged.

create or replace function public.admin_near_you_supply()
returns table (
  public_upcoming_events  bigint,
  located_public_clubs    bigint,
  upcoming_verified_races bigint,
  open_park_courses       bigint,
  discoverable_routes     bigint
)
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if not private.is_admin(auth.uid()) then
    raise exception 'admin_near_you_supply: not authorized'
      using errcode = '42501';
  end if;

  return query
    select
      (select count(*)
         from public.events e
         join public.clubs c on c.id = e.club_id
        where c.is_public = true
          and c.shadow_hidden = false
          and c.location_point is not null
          and e.is_public = true
          and ((e.recurrence_freq is null and e.starts_at >= now())
               or (e.recurrence_freq is not null and e.timezone is not null)))::bigint,
      (select count(*)
         from public.clubs c
        where c.is_public = true
          and c.shadow_hidden = false
          and c.location_point is not null)::bigint,
      (select count(*)
         from public.race_listings l
        where l.is_verified = true
          and l.race_date >= current_date
          and l.race_date <= current_date + 183)::bigint,
      (select count(*)
         from public.park_courses k
         join public.parks p on p.id = k.park_id
        where p.is_active = true
          and k.status <> 'closed')::bigint,
      (select count(*)
         from public.routes r
        where r.is_public = true
          and r.shadow_hidden = false
          and r.followers_only = false
          and r.start_point is not null
          and (r.is_featured = true
               or coalesce(r.run_count, 0) > 0
               or (r.club_id is not null and private.is_official_publisher(r.club_id, r.user_id))))::bigint;
end;
$$;

comment on function public.admin_near_you_supply() is
  'Operator-only (app_admins): how many public upcoming club events (one-offs '
  'from now and timezoned recurring series), located public clubs, verified '
  'races dated today through today + 183, open park courses and discoverable '
  'routes exist in all, the supply happening_near draws on (issue #1596). '
  'Aggregates only. Raises 42501 for anyone else.';

revoke execute on function public.admin_near_you_supply() from public, anon;
grant execute on function public.admin_near_you_supply() to authenticated;
