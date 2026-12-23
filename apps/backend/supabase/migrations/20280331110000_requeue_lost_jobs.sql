-- A job whose worker died goes back in the queue (decisions § 3178).
--
-- claim_next_job marks a row `running`, and only finish_job or defer_job took
-- it out again. A worker that was killed in between, or could not reach the
-- database to report, left the row `running` for good: the work was lost, and
-- jobs_dedupe_map_match and jobs_dedupe_distance_recompute, which count a
-- running row, refused every later enqueue for that run.
--
-- private.requeue_lost_jobs(), every five minutes, takes back a row that has
-- been `running` longer than any live attempt can last. 20260731_001 and
-- § 118 (20261201_001) refused such a sweep because it could race a worker
-- about to call finish_job for the same row. Two things answer that here:
--
--   1. The wait is longer than an attempt. The worker's clock is 5 minutes a
--      job and 15 for a data_export (HandleTimeout and ExportJobTimeout in
--      apps/job_worker). Around it sit at most 30 s for the claim's answer to
--      arrive, 10 s for a handler's last write and 30 s for the report. So
--      6 min 10 s, and 16 min 10 s for an export, against waits of 10 and 20.
--      An export's two attempts, one lost, still fit the 45 minutes its reader
--      allows a row that says nothing (ExportJobStaleAfter): 20, up to 5 for
--      the next sweep, then 15, and the second attempt restamps the row.
--   2. A lost attempt keeps its row. The row is closed as `cancelled` and the
--      work continues in a NEW row with a new id and the same attempts count,
--      and finish_job and defer_job now act on a `running` row only. A worker
--      that turns out to be alive reports against the closed row and changes
--      nothing. The id is therefore the attempt's fence, for a worker of any
--      version, with no change to a signature.
--
-- What is not put back, and ends `failed`, where jobs-failed-alert reports it:
--   * a row with no attempts left, so a job that kills its worker stops;
--   * a kind private.job_repeatable() does not list as safe to run again;
--   * a row lost for more than a day. Rows stranded before this migration are
--     still in the table, and an old "runner overdue" message must not go out.
-- An export that ends this way is also marked failed for the person who asked.
--
-- `on conflict do nothing`: most dedupe indexes cover queued rows only, so the
-- same work may have been queued again since. That row does it.
--
-- finish_job is 20280216110000's body and defer_job 20261201_001's, each
-- written out whole (bare-body rule, apps/backend/CLAUDE.md) with only the
-- `running` condition added. `create or replace` keeps their grants, restated.
--
-- Locks (docs/backend/migration_locks.md): functions and one cron.job row. No
-- table lock, no scan here. The sweep reads jobs_running (partial, locked_at)
-- and takes row locks on at most 500 rows, skipping any that are held.

create function private.job_lost_after(p_kind text)
returns interval
language sql
immutable
set search_path = pg_catalog
as $$
  select case p_kind
    when 'data_export' then interval '20 minutes'
    else interval '10 minutes'
  end;
$$;

revoke execute on function private.job_lost_after(text) from public, anon, authenticated;

-- One answer per kind; the reasons are the table in
-- apps/job_worker/deployment.md § A job whose worker dies. A kind in neither
-- list is not repeated. lost_jobs_test.go fails when a kind has no answer or
-- the worker's own list disagrees.
create function private.job_repeatable(p_kind text)
returns boolean
language sql
immutable
set search_path = pg_catalog
as $$
  select case
    when p_kind in (
      'map_match', 'token_refresh', 'strava_event',
      'photo_process', 'route_photo_process', 'club_photo_process',
      'notification_email', 'lifecycle_email', 'safety_email', 'safety_sms',
      'security_email', 'club_verification_email', 'web_push', 'native_push',
      'data_export', 'export_blob_reap', 'route_photo_orphan_sweep',
      'dm_image_process', 'dm_image_orphan_sweep', 'club_logo_orphan_sweep',
      'distance_recompute', 'duration_repair', 'run_climb', 'run_motion',
      'health_hr_erase', 'segment_match', 'course_line_survey'
    ) then true
    when p_kind in ('weekly_digest', 'lifecycle_drip') then false
    else false
  end;
$$;

revoke execute on function private.job_repeatable(text) from public, anon, authenticated;

create function private.requeue_lost_jobs()
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  r jobs%rowtype;
  v_lost text;
  v_stop text;
  v_export uuid;
  v_requeued integer := 0;
  v_failed integer := 0;
begin
  for r in
    select j.*
      from jobs j
     where j.status = 'running'
       and j.locked_at < now() - interval '10 minutes'
       and j.locked_at < now() - private.job_lost_after(j.kind)
     order by j.locked_at
     limit 500
     for update skip locked
  loop
    v_lost := format('worker lost: %s reported nothing on attempt %s of %s',
                     coalesce(r.locked_by, 'a worker'), r.attempts, r.max_attempts);
    v_stop := case
      when r.attempts >= r.max_attempts then 'no attempts left'
      when not private.job_repeatable(r.kind) then 'this kind is not safe to run twice'
      when r.locked_at < now() - interval '1 day' then 'lost for more than a day'
    end;

    if v_stop is not null then
      update jobs j
         set status = 'failed',
             finished_at = now(),
             last_error = v_lost || '; ' || v_stop
       where j.id = r.id;
      v_failed := v_failed + 1;

      -- Only the worker says an export failed, and it is gone. One lost for
      -- days is closed without a notice: its reader has long called it stalled.
      if r.kind = 'data_export' then
        update data_export_jobs d
           set status = 'failed',
               error_code = 'worker_lost',
               finished_at = now()
         where d.id::text = r.payload ->> 'export_job_id'
           and d.status in ('queued', 'running')
        returning d.id into v_export;
        if found and r.locked_at >= now() - interval '1 day' then
          begin
            perform notify_data_export_failed(v_export);
          exception when others then
            raise warning 'requeue_lost_jobs: export % not announced: %', v_export, sqlerrm;
          end;
        end if;
      end if;
      continue;
    end if;

    -- Closed first: the indexes that count a running row would refuse the
    -- insert. `r` still holds the payload a terminal scrub may empty.
    update jobs j
       set status = 'cancelled',
           finished_at = now(),
           last_error = v_lost || '; put back in the queue as a new job'
     where j.id = r.id;

    insert into jobs (kind, payload, attempts, max_attempts, created_at, last_error)
    values (r.kind, r.payload, r.attempts, r.max_attempts, r.created_at,
            v_lost || format(' (job %s)', r.id))
    on conflict do nothing;
    v_requeued := v_requeued + 1;
  end loop;

  return jsonb_build_object('requeued', v_requeued, 'failed', v_failed);
end;
$$;

revoke execute on function private.requeue_lost_jobs() from public, anon, authenticated;

comment on function private.requeue_lost_jobs() is
  'Every five minutes: a job running longer than private.job_lost_after(kind) '
  'has lost its worker. Its row is cancelled and the work continues in a new '
  'row with the same attempts count, or the row fails when no attempt is left, '
  'the kind is not private.job_repeatable, or it was lost over a day ago.';

create or replace function finish_job(
  job_id bigint,
  result_status text,
  err text default null
)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if result_status not in ('done', 'failed', 'cancelled') then
    raise exception 'finish_job: bad result_status %', result_status
      using errcode = '22023';
  end if;

  if result_status = 'done' then
    update jobs j
       set status = 'queued',
           scheduled_at = now(),
           locked_at = null,
           locked_by = null,
           last_error = 'requeued: the run''s track changed while the job ran'
     where j.id = job_id
       and j.kind = 'map_match'
       and j.status = 'running'
       and j.attempts < j.max_attempts
       and exists (
         select 1 from run_matched_tracks m
          where m.run_id = (j.payload ->> 'run_id')::uuid
            and m.status = 'pending'
       );
    if found then
      return;
    end if;
  end if;

  if result_status = 'failed'
     and err = 'bad payload: need exactly one of run_id or segment_id' then
    update jobs j
       set status = 'queued',
           scheduled_at = now() + interval '15 minutes',
           attempts = 0,
           locked_at = null,
           locked_by = null,
           last_error = 'requeued: the job worker predates route coverage jobs'
     where j.id = job_id
       and j.kind = 'segment_match'
       and j.status = 'running'
       and j.payload ?| array['coverage_run_id', 'coverage_route_id'];
    if found then
      return;
    end if;
  end if;

  update jobs
  set status = result_status,
      finished_at = now(),
      last_error = err
  where id = job_id
    and status = 'running';
end;
$$;

revoke execute on function finish_job(bigint, text, text) from public, anon, authenticated;
grant execute on function finish_job(bigint, text, text) to service_role;

create or replace function defer_job(
  job_id bigint,
  delay_seconds integer,
  err text default null
)
returns text
language plpgsql
security definer
set search_path = public
as $$
declare
  v_attempts smallint;
  v_max      smallint;
begin
  if delay_seconds < 0 then
    raise exception 'defer_job: delay_seconds must be >= 0'
      using errcode = '22023';
  end if;

  select attempts, max_attempts
    into v_attempts, v_max
  from jobs
  where id = job_id
    and status = 'running'
  for update;

  if v_attempts is null then
    return null;  -- gone, cancelled, or taken back from this worker
  end if;

  if v_attempts >= v_max then
    -- Retry budget spent. Re-queuing would strand the row in 'queued'
    -- forever (claim_next_job requires attempts < max_attempts), so
    -- land it terminally in 'failed' where jobs_failed_summary sees it.
    update jobs
    set status = 'failed',
        finished_at = now(),
        locked_at = null,
        locked_by = null,
        last_error = err
    where id = job_id;
    return 'failed';
  end if;

  update jobs
  set status = 'queued',
      scheduled_at = now() + (delay_seconds || ' seconds')::interval,
      locked_at = null,
      locked_by = null,
      last_error = err
  where id = job_id;
  return 'queued';
end;
$$;

revoke execute on function defer_job(bigint, integer, text) from public, anon, authenticated;
grant execute on function defer_job(bigint, integer, text) to service_role;

select cron.schedule(
  'requeue-lost-jobs',
  '*/5 * * * *',
  $$select private.requeue_lost_jobs()$$
);
