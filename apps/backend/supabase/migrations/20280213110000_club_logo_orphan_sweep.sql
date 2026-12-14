-- Server-side sweep of club logos whose club is gone (decisions § 2979).
--
-- A club logo lives at `avatars/clubs/{club_id}/logo.{ext}` and only that
-- club's owners and admins may write or remove it (20270918000007). Deleting a
-- club drops the `club_members` rows `is_club_admin` reads, so the client can
-- no longer remove the logo afterwards; removing it first would leave a broken
-- logo whenever the delete is then refused (a club with a paid event). The
-- object is a public club image, not personal data, but it outlives the club.
--
-- Shape, the route-photo and dm-image sweeps' (20271106000020,
-- 20271213121604): SQL decides WHAT is orphaned, the Go worker erases through
-- the Storage API, because a `storage.objects` row delete leaves the bytes on
-- the backend (decisions § 1049). One job kind, `club_logo_orphan_sweep`, one
-- payload, `{}`: a nightly backstop. There is no prompt sweep on club delete;
-- a public image kept for up to a day costs nothing worth a trigger on clubs.
--
-- Fail-closed gate: nothing is enqueued and the worklist is empty until
-- `private.feature_flags` has `club_logo_orphan_sweep` enabled. The row is
-- seeded off here; turning it on is apps/backend/ops/prod_config.json. A
-- predicate bug would delete live clubs' logos, so before it is armed the
-- ops task apps/backend/ops/tasks/20280213110100_preview_club_logo_orphan_sweep.sql
-- records what the first run would erase, through the ungated
-- private.club_logo_orphan_names, writing nothing (deployment.md; never the
-- prod SQL Editor, decisions § 2430).
--
-- Locks (docs/backend/migration_locks.md): the only strong lock is the
-- jobs_kind_chk widen, `drop` + `add ... not valid` with no same-file
-- validate, as 20271227100007 (decisions § 1148). The flag row is one insert
-- into a tiny table.

-- ─────────────────── 1. the gate ───────────────────

insert into private.feature_flags (name, enabled)
values ('club_logo_orphan_sweep', false)
on conflict (name) do nothing;

-- ─────────────────── 2. jobs_kind_chk ───────────────────

alter table public.jobs
  drop constraint jobs_kind_chk;
alter table public.jobs
  add constraint jobs_kind_chk
  check (
    kind in (
      'map_match', 'token_refresh', 'strava_event', 'photo_process',
      'notification_email', 'lifecycle_email', 'safety_email', 'web_push',
      'weekly_digest', 'native_push', 'lifecycle_drip', 'route_photo_process',
      'club_photo_process', 'safety_sms', 'data_export', 'export_blob_reap',
      'distance_recompute', 'security_email', 'route_photo_orphan_sweep',
      'segment_match', 'club_verification_email', 'dm_image_process',
      'dm_image_orphan_sweep', 'duration_repair', 'health_hr_erase',
      'course_line_survey', 'club_logo_orphan_sweep'
    )
  )
  not valid;

-- ─────────────────── 3. worklist ───────────────────

-- Only names the logo policies admit are candidates, read through the same
-- parse they use, private.club_logo_object_club (20270918000007):
-- `clubs/<uuid>/logo.(jpg|png|webp)`, its club id, or null for any other name.
-- It is a pure parse of the name and needs no club row. Anything else under
-- `clubs/` was not written by the logo path and is not this sweep's to judge,
-- and a malformed segment is null, never a cast error.
create function private.club_logo_orphan_names()
returns setof text
language sql
stable
set search_path = ''
as $$
  select o.name
    from storage.objects o
    cross join lateral (select private.club_logo_object_club(o.name) as club_id) l
   where o.bucket_id = 'avatars'
     and l.club_id is not null
     and not exists (
       select 1 from public.clubs c
        where c.id = l.club_id
     );
$$;

revoke execute on function private.club_logo_orphan_names() from public, anon, authenticated;

comment on function private.club_logo_orphan_names() is
  'Every avatars object the club logo policies admit whose club row is gone, '
  'ungated and unbounded. Read by club_logo_orphan_paths behind its flag and by '
  'the ops task that previews the sweep before it is armed. decisions 2979.';

-- The worker's worklist: the same names, behind the gate, sorted and bounded.
create function public.club_logo_orphan_paths(p_limit integer default 100)
returns setof text
language plpgsql
stable
security definer
set search_path = public, pg_temp
as $$
declare
  v_limit integer := least(greatest(coalesce(p_limit, 100), 1), 500);
begin
  if not coalesce(
    (select f.enabled from private.feature_flags f
      where f.name = 'club_logo_orphan_sweep'),
    false
  ) then
    return;
  end if;

  return query
  select t.name
    from private.club_logo_orphan_names() as t(name)
   order by t.name
   limit v_limit;
end;
$$;

revoke execute on function public.club_logo_orphan_paths(integer) from public, anon, authenticated;
grant execute on function public.club_logo_orphan_paths(integer) to service_role;

comment on function public.club_logo_orphan_paths(integer) is
  'Worklist for the club_logo_orphan_sweep job: avatars objects the club logo '
  'policies admit (private.club_logo_object_club) whose club row no longer '
  'exists. At most 500 per call. '
  'Empty unless private.feature_flags club_logo_orphan_sweep is enabled. '
  'Service role only; decisions 2979.';

-- ─────────────────── 4. nightly enqueue ───────────────────

-- A singleton: a second queued sweep re-reads the same worklist and erases
-- nothing extra.
create function public.enqueue_club_logo_orphan_sweep()
returns void
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  if not coalesce(
    (select f.enabled from private.feature_flags f
      where f.name = 'club_logo_orphan_sweep'),
    false
  ) then
    return;
  end if;

  insert into public.jobs (kind, payload, max_attempts)
  select 'club_logo_orphan_sweep', '{}'::jsonb, 3
  where not exists (
    select 1 from public.jobs j
     where j.kind = 'club_logo_orphan_sweep'
       and j.status in ('queued', 'running')
  );
end;
$$;

revoke execute on function public.enqueue_club_logo_orphan_sweep() from public, anon, authenticated;
grant execute on function public.enqueue_club_logo_orphan_sweep() to service_role;

comment on function public.enqueue_club_logo_orphan_sweep() is
  'Queues the nightly club_logo_orphan_sweep job when private.feature_flags '
  'club_logo_orphan_sweep is enabled. Singleton per queued/running job. '
  'Scheduled by pg_cron enqueue-club-logo-orphan-sweep; service_role may call '
  'it by hand. decisions 2979.';

-- ─────────────────── 5. schedule ───────────────────

-- Daily, in the quiet window the other retention jobs use. The job is
-- enqueued only while the gate is on, so the schedule is safe before then.
select cron.schedule(
  'enqueue-club-logo-orphan-sweep',
  '51 4 * * *',
  $$select public.enqueue_club_logo_orphan_sweep()$$
);
