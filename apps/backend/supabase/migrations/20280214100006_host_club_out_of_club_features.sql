-- No club feature takes a host club (issue #1623, decisions § 2982,
-- docs/features/clubless_group_runs.md).
--
-- A host club (clubs.kind = 'host') is the hidden container of one posted
-- group run. Its owner is an active 'owner' member of it, so every path that
-- gates a club-scoped write on "the caller runs this club" admits them, and a
-- client picker fed from the caller's clubs could pass its id. Each column
-- below takes a club id from a client, directly or through an RPC, and now
-- refuses a host club with 42501 'host_club_not_allowed', whoever writes it:
--
--   table.column                          written by
--   challenges.club_id                    club challenges (direct insert / update)
--   challenge_participants.team_club_id   joining a challenge for a club team
--   club_photos.club_id                   the club gallery
--   club_posts.club_id                    the club feed (a host run has no thread)
--   gym_routines.club_id                  club routine templates, publish_gym_routine_as_template
--   session_plans.club_id                 club session templates
--   training_plans.club_id                club plan templates
--   routes.club_id                        club routes
--   race_listings.organiser_club_id       claim_race_listing and organiser edits
--   club_verification_requests.club_id    submit_club_verification
--   reports.organiser_club_id             submit_organiser_dispute
--   course_alerts.club_id                 post_course_alert (the listing's organiser)
--
-- One trigger function, private.refuse_host_club_ref(<column>), over the
-- shared private.is_host_club (20280214100002). A trigger rather than a
-- check in each RPC so a direct write and every RPC, present and future, meet
-- the same rule. Columns the server alone fills from an existing row
-- (notifications.club_id, race_listing_audit.club_id,
-- organiser_dispute_actions.organiser_club_id, club_verification_audit)
-- follow from the guarded ones and are left alone; notifications must keep
-- naming a host club for the run's RSVP notices. Club-scoped READS (the
-- segment leaderboards' p_club_id) stay as they are: they return rows only
-- to a member, and a host club's only member is its owner, so a host club
-- scope returns the owner's own efforts and nothing else.
--
-- ── Locks (docs/backend/migration_locks.md) ──
-- CREATE TRIGGER takes SHARE ROW EXCLUSIVE on each table for a catalog change
-- and scans no rows. None of the twelve is in the guarded set; the file holds
-- them together for the instant it takes to write twelve catalog rows.

create or replace function private.refuse_host_club_ref()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_club uuid := (to_jsonb(new) ->> tg_argv[0])::uuid;
begin
  if v_club is not null and private.is_host_club(v_club) then
    raise exception 'host_club_not_allowed'
      using errcode = '42501',
            hint = 'A posted group run is not a club and cannot be used as one.';
  end if;
  return new;
end;
$$;

revoke execute on function private.refuse_host_club_ref() from public, anon, authenticated;

create trigger challenges_refuse_host_club
  before insert or update of club_id on public.challenges
  for each row execute function private.refuse_host_club_ref('club_id');

create trigger challenge_participants_refuse_host_club
  before insert or update of team_club_id on public.challenge_participants
  for each row execute function private.refuse_host_club_ref('team_club_id');

create trigger club_photos_refuse_host_club
  before insert or update of club_id on public.club_photos
  for each row execute function private.refuse_host_club_ref('club_id');

create trigger club_posts_refuse_host_club
  before insert or update of club_id on public.club_posts
  for each row execute function private.refuse_host_club_ref('club_id');

create trigger gym_routines_refuse_host_club
  before insert or update of club_id on public.gym_routines
  for each row execute function private.refuse_host_club_ref('club_id');

create trigger session_plans_refuse_host_club
  before insert or update of club_id on public.session_plans
  for each row execute function private.refuse_host_club_ref('club_id');

create trigger training_plans_refuse_host_club
  before insert or update of club_id on public.training_plans
  for each row execute function private.refuse_host_club_ref('club_id');

create trigger routes_refuse_host_club
  before insert or update of club_id on public.routes
  for each row execute function private.refuse_host_club_ref('club_id');

create trigger race_listings_refuse_host_club
  before insert or update of organiser_club_id on public.race_listings
  for each row execute function private.refuse_host_club_ref('organiser_club_id');

create trigger club_verification_requests_refuse_host_club
  before insert or update of club_id on public.club_verification_requests
  for each row execute function private.refuse_host_club_ref('club_id');

create trigger reports_refuse_host_club
  before insert or update of organiser_club_id on public.reports
  for each row execute function private.refuse_host_club_ref('organiser_club_id');

create trigger course_alerts_refuse_host_club
  before insert or update of club_id on public.course_alerts
  for each row execute function private.refuse_host_club_ref('club_id');
