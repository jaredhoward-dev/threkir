-- The data export's job count includes jobs that name only a notification or a
-- message picture (decisions § 3433).
--
-- From 20280629130000, with two ways more to find a job. notification_email,
-- web_push and native_push carry a notification_id, and dm_image_process an
-- image_id, so all four were in nobody's count. A notification is about the
-- account whose inbox it is in (user_id), not the one whose action caused it
-- (actor_id), and a picture is its sender's (owner_id), not the reader's. As
-- with a run or a route, the row is asked when the export is: a job whose
-- notification or picture is gone is about nobody, and nothing new is written
-- on jobs.
--
-- Locks (docs/backend/migration_locks.md): a function only. The signature,
-- return shape and grants are the same, so either exporter runs on either body.

create or replace function public.export_job_counts(p_user_id uuid)
returns table (kind text, count bigint)
language sql
stable
security invoker
set search_path = ''
as $$
  select j.kind, pg_catalog.count(*)
    from public.jobs j
   where j.owner = p_user_id
      or j.payload ->> 'user_id' = p_user_id::text
      or j.payload ->> 'owner_id' = p_user_id::text
      or coalesce(j.payload ->> 'run_id', j.payload ->> 'coverage_run_id')
         in (select r.id::text from public.runs r where r.user_id = p_user_id)
      or j.payload ->> 'coverage_route_id'
         in (select rt.id::text from public.routes rt where rt.user_id = p_user_id)
      or j.payload ->> 'notification_id'
         in (select n.id::text from public.notifications n where n.user_id = p_user_id)
      or j.payload ->> 'image_id'
         in (select i.id::text from public.direct_message_images i where i.owner_id = p_user_id)
   group by j.kind;
$$;

revoke execute on function public.export_job_counts(uuid) from public, anon, authenticated;
grant execute on function public.export_job_counts(uuid) to service_role;

comment on function public.export_job_counts(uuid) is
  'The data export''s jobs summary: how many jobs of each kind are about the subject, in any status, found by the user, owner, run, route, notification or message picture the job names. Service role only (decisions § 3423, § 3433).';
