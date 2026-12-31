-- An export notice says which export it is about (issue #1638, decisions
-- § 3618).
--
-- data_export_ready, data_export_failed and data_export_expired rows carried
-- nothing but the kind, so the email, the push and the inbox line read the
-- same for every format a person can ask for. notifications already carries a
-- per-kind value as its own nullable column (refunded, park_course_month,
-- activity_kind), so the export's format gets one: export_format, copied from
-- data_export_jobs.format by the three functions that write these rows.
--
-- The CHECK names the three formats data_export_jobs_format_check allows, so
-- the column is bounded like every other free-text column a client can read
-- (free_text_caps_test.sql). Every reader still shows the unnamed line for a
-- null. Rows written before this keep null and their unnamed line.
--
-- The function bodies are 20270607_001's, 20280224100000's and
-- 20280423100200's with the one column added. `create or replace` keeps the
-- grants, restated.
--
-- Locks (docs/backend/migration_locks.md): a nullable column with no default
-- is a catalogue change, a brief ACCESS EXCLUSIVE with no rewrite and no scan.
-- The CHECK is added NOT VALID, so it scans nothing here; 20280803100100
-- validates it in its own file.

alter table public.notifications add column export_format text;

alter table public.notifications
  add constraint notifications_export_format_check
  check (export_format is null or export_format in ('csv', 'gpx', 'backup'))
  not valid;

comment on column public.notifications.export_format is
  'The format (data_export_jobs.format: csv, gpx or backup) of the export a '
  'data_export_ready, data_export_failed or data_export_expired row is about. '
  'Null on every other kind and on rows written before 20280803100000.';

create or replace function public.notify_data_export_ready(p_export_job_id uuid)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  v_row data_export_jobs;
begin
  select * into v_row
  from data_export_jobs
  where id = p_export_job_id
  for update;

  if not found
     or v_row.status <> 'ready'
     or v_row.object_path is null
     or v_row.notified_at is not null then
    return false;
  end if;

  insert into notifications (user_id, kind, export_format)
  values (v_row.user_id, 'data_export_ready', v_row.format);

  update data_export_jobs
  set notified_at = now()
  where id = p_export_job_id;

  return true;
end;
$$;

revoke execute on function public.notify_data_export_ready(uuid) from public, anon, authenticated;
grant execute on function public.notify_data_export_ready(uuid) to service_role;

create or replace function public.notify_data_export_failed(p_export_job_id uuid)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  v_row data_export_jobs;
begin
  select * into v_row
  from data_export_jobs
  where id = p_export_job_id
  for update;

  if not found
     or v_row.status <> 'failed'
     or v_row.notified_at is not null then
    return false;
  end if;

  insert into notifications (user_id, kind, export_format)
  values (v_row.user_id, 'data_export_failed', v_row.format);

  update data_export_jobs
  set notified_at = now()
  where id = p_export_job_id;

  return true;
end;
$$;

revoke execute on function public.notify_data_export_failed(uuid) from public, anon, authenticated;
grant execute on function public.notify_data_export_failed(uuid) to service_role;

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
    select d.id, d.user_id, d.created_at, d.object_path, d.format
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
      insert into public.notifications (user_id, kind, export_format)
      values (r.user_id, 'data_export_expired', r.format);
    exception when others then
      raise warning 'expire_stale_export_jobs: export % not announced: %', r.id, sqlerrm;
    end;
  end loop;
  return v_expired;
end;
$$;

revoke execute on function public.expire_stale_export_jobs() from public, anon, authenticated;
grant execute on function public.expire_stale_export_jobs() to service_role;
