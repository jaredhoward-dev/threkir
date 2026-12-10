-- The supply check for the Near you section (issue #1596): how much of each
-- kind happening_near (20280130100000) has to draw on, as one admin-only read
-- behind /admin/home-metrics, on the pattern of 20271201000001 (issue #1362):
-- nobody hand-runs SQL against prod.
--
-- Same boundary as the two Home metrics reads: SECURITY DEFINER because the
-- counts cross every club and user, a HARD DENY (42501) for a caller for whom
-- private.is_admin(auth.uid()) is false, EXECUTE for authenticated only.
-- Aggregates only: five counts, no id. Each count is the row set the
-- corresponding happening_near arm draws from, whole-world and with no radius,
-- so the page tells the owner how much the blend will lean on courses and
-- routes at launch:
--
--   * public_upcoming_events: events in public, not shadow-hidden clubs that
--     have a location_point, is_public, recurring or starting from now;
--   * located_public_clubs: public, not shadow-hidden clubs with a location;
--   * upcoming_verified_races: verified race_listings dated today onward;
--   * open_park_courses: courses of active parks not closed (open or seasonal);
--   * discoverable_routes: public, not shadow-hidden, not followers-only routes
--     with a start that the popular lens shows (official, featured or run).
--
-- Only CREATE FUNCTION, REVOKE and GRANT: no lock on any table
-- (migration_locks.md).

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
          and (e.recurrence_freq is not null or e.starts_at >= now()))::bigint,
      (select count(*)
         from public.clubs c
        where c.is_public = true
          and c.shadow_hidden = false
          and c.location_point is not null)::bigint,
      (select count(*)
         from public.race_listings l
        where l.is_verified = true
          and l.race_date >= current_date)::bigint,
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
  'Operator-only (app_admins): how many public upcoming club events, located '
  'public clubs, upcoming verified races, open park courses and discoverable '
  'routes exist in all, the supply happening_near draws on (issue #1596). '
  'Aggregates only. Raises 42501 for anyone else.';

revoke execute on function public.admin_near_you_supply() from public, anon;
grant execute on function public.admin_near_you_supply() to authenticated;
