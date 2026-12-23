-- An export that expires or stalls says so (issue #1638, decisions § 3212).
--
-- Expired. expire_stale_export_jobs() turned a `ready` row into `expired`
-- seven days after it was built and told nobody. It now writes one
-- data_export_expired row as it does. The status change is the stamp: a row
-- leaves `ready` once, so it cannot be said twice. Nothing is said when a newer
-- export exists, whatever became of it: the download page shows the latest one
-- only, so the older archive was already replaced for the person who asked.
--
-- The expired notice waits on the private.feature_flags row
-- `data_export_expired_notice`, which no migration writes (absent = off):
-- phone builds older than 704d9d7e43 show a kind they do not know as "Someone
-- interacted with your activity". While it is off a row expires in silence and
-- is not revisited, so turning it on announces nothing from before. Stalled
-- exports reuse a kind every build knows and do not read it.
--
-- The window and the scheduled caller (enqueue_export_blob_reap) are
-- 20270603_001's and 20270709000001's, unchanged. `create or replace` keeps
-- the grants, restated.
--
-- Stalled. The status endpoint calls a row stalled after 45 minutes of silence
-- while running, or a day while queued, and tells the person to ask again. The
-- row itself was closed only by that next request (enqueue_data_export), so a
-- person who had closed the app heard nothing. private.close_stalled_exports()
-- closes it on the same windows and announces it with the existing
-- data_export_failed: "could not be made, nothing was deleted, ask for another"
-- is exactly what happened. The windows are held equal to the reader's by
-- data_export_job_contract_test.go. A row closed this way is `stalled`, which
-- the worker refuses to build if its job turns up later, so a ready notice
-- cannot follow a failed one.
--
-- A stalled row is always its owner's newest: data_export_jobs_one_in_flight
-- refuses a second while it is open. One that stalled over a day ago is closed
-- in silence, as private.requeue_lost_jobs does, so the first run of this does
-- not announce exports people gave up on long before.
--
-- In both, a notice that cannot be written is a warning and does not undo the
-- status it was about.
--
-- Locks (docs/backend/migration_locks.md): functions and one cron.job row.

create or replace function public.expire_stale_export_jobs()
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  r record;
  v_expired integer := 0;
  v_announce constant boolean := coalesce(
    (select f.enabled from private.feature_flags f where f.name = 'data_export_expired_notice'),
    false);
begin
  for r in
    select d.id, d.user_id, d.created_at, d.object_path
      from public.data_export_jobs d
     where d.status = 'ready'
       and d.finished_at < now() - interval '7 days'
       for update
  loop
    update public.data_export_jobs d
       set status = 'expired',
           object_path = null
     where d.id = r.id;
    v_expired := v_expired + 1;

    continue when r.object_path is null
      or not v_announce
      or exists (
      select 1 from public.data_export_jobs n
       where n.user_id = r.user_id
         and (n.created_at, n.id) > (r.created_at, r.id)
    );
    begin
      insert into public.notifications (user_id, kind)
      values (r.user_id, 'data_export_expired');
    exception when others then
      raise warning 'expire_stale_export_jobs: export % not announced: %', r.id, sqlerrm;
    end;
  end loop;
  return v_expired;
end;
$$;

revoke execute on function public.expire_stale_export_jobs() from public, anon, authenticated;
grant execute on function public.expire_stale_export_jobs() to service_role;

comment on function public.expire_stale_export_jobs() is
  'Marks a ready export expired 7 days after it was built and drops its path, '
  'and, while the data_export_expired_notice switch is on, tells its '
  'owner with one data_export_expired notification unless they have asked for a '
  'newer export. Called nightly by enqueue_export_blob_reap(). '
  'Returns the number of rows expired.';

create function private.close_stalled_exports()
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  r record;
  v_closed integer := 0;
begin
  for r in
    select d.id,
           d.updated_at + case d.status
             when 'running' then interval '45 minutes'
             else interval '24 hours'
           end as stalled_at
      from public.data_export_jobs d
     where (d.status = 'running' and d.updated_at < now() - interval '45 minutes')
        or (d.status = 'queued' and d.updated_at < now() - interval '24 hours')
       for update skip locked
  loop
    update public.data_export_jobs d
       set status = 'failed',
           error_code = 'stalled',
           finished_at = now()
     where d.id = r.id;
    v_closed := v_closed + 1;

    continue when r.stalled_at < now() - interval '1 day';
    begin
      perform public.notify_data_export_failed(r.id);
    exception when others then
      raise warning 'close_stalled_exports: export % not announced: %', r.id, sqlerrm;
    end;
  end loop;
  return v_closed;
end;
$$;

revoke execute on function private.close_stalled_exports() from public, anon, authenticated;

comment on function private.close_stalled_exports() is
  'Every ten minutes: an export nobody has touched for 45 minutes while '
  'running, or a day while queued, is closed as failed with error_code '
  'stalled, and its owner is told once through notify_data_export_failed().';

select cron.schedule(
  'close-stalled-exports',
  '*/10 * * * *',
  $$select private.close_stalled_exports()$$
);
