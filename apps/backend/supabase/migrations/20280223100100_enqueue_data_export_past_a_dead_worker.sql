-- An export whose worker died could never be asked for again (issue #1638,
-- decisions § 3017).
--
-- A worker that stops between claiming a job and recording the result leaves
-- the row saying `running`. The reader reports that as "stalled" after 45
-- minutes and tells the person to ask for another, but this function found the
-- same `running` row, handed it back as the export already in flight, and
-- started nothing. Every later request met the same row.
--
-- The dead row is closed first. The two windows are the reader's own:
-- ExportJobStaleAfter and ExportQueuedStaleAfter in
-- apps/job_worker/internal/dataexport/jobs.go, held equal by
-- data_export_job_contract_test.go. A queued row gets a day, because waiting
-- behind other work is not a sign that nobody is coming.
--
-- The rest of the body is 20270603_001's, unchanged. `create or replace` keeps
-- its grants.

create or replace function enqueue_data_export(
  p_user_id uuid,
  p_format text
)
returns table (
  id uuid,
  status text,
  format text,
  created_at timestamptz,
  reused boolean
)
language plpgsql
security definer
set search_path = public
as $$
declare
  v_row data_export_jobs;
begin
  if p_format not in ('csv', 'gpx', 'backup') then
    raise exception 'enqueue_data_export: bad format %', p_format
      using errcode = '22023';
  end if;

  update data_export_jobs d
  set status = 'failed',
      error_code = 'stalled',
      finished_at = now()
  where d.user_id = p_user_id
    and (
      (d.status = 'running' and d.updated_at < now() - interval '45 minutes')
      or (d.status = 'queued' and d.updated_at < now() - interval '24 hours')
    );

  select d.* into v_row
  from data_export_jobs d
  where d.user_id = p_user_id
    and d.status in ('queued', 'running')
  order by d.created_at desc
  limit 1;

  if found then
    return query select v_row.id, v_row.status, v_row.format, v_row.created_at, true;
    return;
  end if;

  begin
    insert into data_export_jobs (user_id, format)
    values (p_user_id, p_format)
    returning * into v_row;
  exception when unique_violation then
    -- Lost the race against a concurrent enqueue. The winner's row is
    -- the answer; returning it is the same reuse the check above does.
    select d.* into v_row
    from data_export_jobs d
    where d.user_id = p_user_id
      and d.status in ('queued', 'running')
    order by d.created_at desc
    limit 1;
    return query select v_row.id, v_row.status, v_row.format, v_row.created_at, true;
    return;
  end;

  insert into jobs (kind, payload, max_attempts)
  values (
    'data_export',
    jsonb_build_object(
      'export_job_id', v_row.id,
      'user_id', p_user_id,
      'format', p_format
    ),
    2
  );

  return query select v_row.id, v_row.status, v_row.format, v_row.created_at, false;
end;
$$;
