-- An export notice carries the format of the export it is about (migration
-- 20280803100000, decisions § 3618).

begin;

select plan(9);

create function pg_temp.acct(n text) returns uuid language sql as
  $$ select ('e3618000-0000-4000-8000-0000000000' || n)::uuid $$;
create function pg_temp.formats(n text, p_kind text) returns text language sql as
  $$ select coalesce(string_agg(coalesce(export_format, '(null)'), ',' order by created_at, id), '(none)')
       from notifications where user_id = pg_temp.acct(n) and kind = p_kind $$;

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
select pg_temp.acct(n), 'authenticated', 'authenticated', n || '@exportformat.local', '', now(), now()
from unnest(array['01', '02', '03', '04', '05']) n;

select has_column('public', 'notifications', 'export_format', 'notifications has export_format');
select col_is_null('public', 'notifications', 'export_format', 'and it is nullable, so older rows stand');

-- ── Ready ──
insert into data_export_jobs (id, user_id, format, status, object_path, finished_at)
values ('e3618000-0000-4000-8000-0000000000a1', pg_temp.acct('01'), 'gpx', 'ready', 'a.zip', now());
select is(notify_data_export_ready('e3618000-0000-4000-8000-0000000000a1'), true, 'a ready export announces');
select is(pg_temp.formats('01', 'data_export_ready'), 'gpx', 'the ready notice names its format');

-- ── Failed ──
insert into data_export_jobs (id, user_id, format, status, error_code, finished_at)
values ('e3618000-0000-4000-8000-0000000000a2', pg_temp.acct('02'), 'csv', 'failed', 'build_failed', now());
select is(notify_data_export_failed('e3618000-0000-4000-8000-0000000000a2'), true, 'a failed export announces');
select is(pg_temp.formats('02', 'data_export_failed'), 'csv', 'the failed notice names its format');

-- ── Stalled: closed and announced through the failed path ──
alter table data_export_jobs disable trigger data_export_jobs_updated_at;
insert into data_export_jobs (user_id, format, status, updated_at, created_at)
values (pg_temp.acct('03'), 'backup', 'running', now() - interval '2 hours', now() - interval '2 hours');
alter table data_export_jobs enable trigger data_export_jobs_updated_at;
select private.close_stalled_exports();
select is(pg_temp.formats('03', 'data_export_failed'), 'backup', 'a stalled export''s notice names its format');

-- ── Expired ──
insert into private.feature_flags (name, enabled) values ('data_export_expired_notice', true)
on conflict (name) do update set enabled = true;
insert into data_export_jobs (user_id, format, status, object_path, finished_at, created_at, notified_at)
values (pg_temp.acct('04'), 'gpx', 'ready', 'd.zip', now() - interval '8 days', now() - interval '8 days', now() - interval '8 days');
select expire_stale_export_jobs();
select is(pg_temp.formats('04', 'data_export_expired'), 'gpx', 'the expired notice names its format');

-- ── A row written before the column keeps null ──
insert into notifications (user_id, kind) values (pg_temp.acct('05'), 'data_export_ready');
select is(pg_temp.formats('05', 'data_export_ready'), '(null)', 'a row with no format is still a valid row');

select * from finish();
rollback;
