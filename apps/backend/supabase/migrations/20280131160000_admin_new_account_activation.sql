-- "Measure it" for the Near you section (issue #1596): of each week's new
-- accounts, how many did one of the four things the section offers within 7
-- days of signing up. One admin-only read behind /admin/home-metrics, on the
-- pattern of 20271201000001 (issue #1362): table-derived, no client
-- analytics, no new event logging, nobody hand-runs SQL against prod.
--
-- ── Who can read it ──────────────────────────────────────────────────────────
-- The same boundary as the other Home metrics reads: SECURITY DEFINER because
-- the counts cross every user and read auth.users, a HARD DENY (42501) for a
-- caller for whom private.is_admin(auth.uid()) is false before anything is
-- read, EXECUTE for authenticated only.
--
-- ── What it returns ──────────────────────────────────────────────────────────
-- One row per signup week, counts only: never a user id, an email or a name.
-- Every one of the 26 weeks is returned, a week with no signups included.
--
-- ── Cohorts ──────────────────────────────────────────────────────────────────
-- A cohort is the accounts whose auth.users.created_at falls in one ISO week
-- (Monday start) in UTC, the week the other Home metrics reads use. The window
-- is the current ISO week and the 25 before it. An account that has since been
-- deleted is no longer in auth.users, so an earlier week's figures can move.
--
-- ── The 7 days ───────────────────────────────────────────────────────────────
-- Per account, not per week: an action counts when its timestamp t satisfies
-- created_at <= t < created_at + 7 days. `complete` is true once that window
-- has closed for every account the week could hold, which is 7 days after the
-- week ends (week_start + 14 days, 00:00 UTC). Until then the counts are what
-- has happened so far and the page must not read them as a rate.
--
-- ── The four actions ─────────────────────────────────────────────────────────
--   * rsvped: an event_attendees row with status going, maybe or waitlisted
--     (a decline is not an RSVP), by joined_at. The row holds the current
--     answer, so an RSVP later changed to declined or removed is not counted.
--   * joined_club: a club_members row with status active, by joined_at.
--     Founding a club counts (the owner row). A request still pending or
--     rejected does not.
--   * saved_route: a saved_routes row, by saved_at. There is no separate
--     saved-course table: a park course or a race course is saved by saving
--     its route.
--   * recorded_run: a run with source app or watch that is not a manual entry
--     (metadata.manual_entry), by started_at. Imports (Strava, Garmin,
--     HealthKit, Health Connect, parkrun, race results) are not recordings.
--   * any_action: at least one of the four; an account that did several is
--     counted once.
--
-- ── Lock impact and cost (docs/backend/migration_locks.md) ───────────────────
-- Only CREATE FUNCTION, REVOKE and GRANT: no lock on any table. The read scans
-- auth.users for 26 weeks of signups and probes each action table once per
-- account through an index that leads with user_id (event_attendees_user,
-- club_members_user, saved_routes_user_id, runs_user_started_at, the last one
-- also bounding the 7 days), so `runs` is never range-scanned.

create or replace function public.admin_new_account_activation_weeks()
returns table (
  week_start    date,
  complete      boolean,
  new_accounts  bigint,
  rsvped        bigint,
  joined_club   bigint,
  saved_route   bigint,
  recorded_run  bigint,
  any_action    bigint
)
language plpgsql
stable
security definer
set search_path = ''
set timezone = 'UTC'
as $$
declare
  v_now   timestamptz := now();
  v_today date := (v_now at time zone 'UTC')::date;
  v_first date;
begin
  if not private.is_admin(auth.uid()) then
    raise exception 'admin_new_account_activation_weeks: not authorized'
      using errcode = '42501';
  end if;

  v_first := v_today - (extract(isodow from v_today)::int - 1) - 175;

  return query
    with weeks as (
      select (v_first + 7 * g)::date as wk
      from pg_catalog.generate_series(0, 25) as g
    ),
    cohort as (
      select
        (u.created_at at time zone 'UTC')::date
          - (extract(isodow from (u.created_at at time zone 'UTC'))::int - 1) as wk,
        exists (
          select 1 from public.event_attendees a
          where a.user_id = u.id
            and a.status in ('going', 'maybe', 'waitlisted')
            and a.joined_at >= u.created_at
            and a.joined_at < u.created_at + interval '7 days'
        ) as did_rsvp,
        exists (
          select 1 from public.club_members cm
          where cm.user_id = u.id
            and cm.status = 'active'
            and cm.joined_at >= u.created_at
            and cm.joined_at < u.created_at + interval '7 days'
        ) as did_join,
        exists (
          select 1 from public.saved_routes s
          where s.user_id = u.id
            and s.saved_at >= u.created_at
            and s.saved_at < u.created_at + interval '7 days'
        ) as did_save,
        exists (
          select 1 from public.runs r
          where r.user_id = u.id
            and r.started_at >= u.created_at
            and r.started_at < u.created_at + interval '7 days'
            and r.source in ('app', 'watch')
            and coalesce(r.metadata ->> 'manual_entry', 'false') <> 'true'
        ) as did_record
      from auth.users u
      where u.created_at >= (v_first::timestamp at time zone 'UTC')
    )
    select
      w.wk,
      v_now >= ((w.wk + 14)::timestamp at time zone 'UTC'),
      count(c.wk)::bigint,
      (count(*) filter (where c.did_rsvp))::bigint,
      (count(*) filter (where c.did_join))::bigint,
      (count(*) filter (where c.did_save))::bigint,
      (count(*) filter (where c.did_record))::bigint,
      (count(*) filter (where c.did_rsvp or c.did_join or c.did_save or c.did_record))::bigint
    from weeks w
    left join cohort c on c.wk = w.wk
    group by w.wk
    order by w.wk;
end;
$$;

comment on function public.admin_new_account_activation_weeks() is
  'Operator-only (app_admins): for each of the last 26 ISO weeks (UTC, Monday '
  'start), the accounts created that week and how many of them, within 7 days '
  'of signing up, RSVP''d to an event, joined a club, saved a route, recorded '
  'a run, or did any of the four. complete is false until 7 days after the '
  'week ends. Aggregates only. Raises 42501 for anyone else. Issue #1596.';

revoke execute on function public.admin_new_account_activation_weeks() from public, anon;
grant execute on function public.admin_new_account_activation_weeks() to authenticated;
