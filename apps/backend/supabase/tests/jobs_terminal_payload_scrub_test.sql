-- 20280108121455: a job reaching a terminal status keeps its row but not
-- the deleted account's personal data. The account-deletion receipt loses
-- its plaintext address and the cascade's orphan sweeps lose their
-- `<user_id>/...` paths, on every path to a terminal status. While a job is
-- still queued or running the values stay, because the worker needs them.

begin;

select plan(14);

-- One row per case, each read back through its own id.
create temporary table t_jobs (name text primary key, id bigint);

with ins as (
  insert into public.jobs (kind, payload, status, attempts, max_attempts)
  values
    ('lifecycle_email',
     jsonb_build_object('template', 'account_deleted',
                        'email', 'gone@scrub.local.test', 'locale', 'de'),
     'running', 1, 5),
    ('route_photo_orphan_sweep',
     jsonb_build_object('paths', jsonb_build_array(
       'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaa0001/p1',
       'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaa0001/p2')),
     'running', 3, 3),
    ('dm_image_orphan_sweep',
     jsonb_build_object('paths', jsonb_build_array(
       'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaa0001/i1')),
     'queued', 0, 5),
    ('lifecycle_email',
     jsonb_build_object('user_id', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaa0002',
                        'template', 'welcome'),
     'running', 1, 5),
    ('safety_email',
     jsonb_build_object('template', 'finish', 'contact_email', 'c@scrub.local.test',
                        'run_id', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaa0003'),
     'running', 1, 5)
  returning id, kind, payload
)
insert into t_jobs (name, id)
select case
         when kind = 'lifecycle_email' and payload ? 'email' then 'receipt'
         when kind = 'lifecycle_email' then 'welcome'
         when kind = 'route_photo_orphan_sweep' then 'route_sweep'
         when kind = 'dm_image_orphan_sweep' then 'dm_sweep'
         else 'safety'
       end,
       id
  from ins;

select is((select count(*)::int from t_jobs), 5, 'all five fixture jobs were filed');

-- ─── while live, nothing is touched ───
-- A defer that re-queues (attempts 0 < 5) keeps the paths the worker needs.
update public.jobs set status = 'running', attempts = 1
 where id = (select id from t_jobs where name = 'dm_sweep');
select is(
  public.defer_job((select id from t_jobs where name = 'dm_sweep'), 0, 'transient'),
  'queued',
  'a deferred dm sweep with attempts left is re-queued');
select is(
  (select jsonb_array_length(payload -> 'paths') from public.jobs
    where id = (select id from t_jobs where name = 'dm_sweep')),
  1,
  'a re-queued sweep keeps its paths');
select is(
  (select payload ->> 'email' from public.jobs
    where id = (select id from t_jobs where name = 'receipt')),
  'gone@scrub.local.test',
  'a running receipt keeps its address');

-- ─── finish_job done: the receipt ───
select public.finish_job((select id from t_jobs where name = 'receipt'), 'done', null);
select is(
  (select status from public.jobs where id = (select id from t_jobs where name = 'receipt')),
  'done',
  'the receipt finished done');
select ok(
  not (select payload ? 'email' from public.jobs
        where id = (select id from t_jobs where name = 'receipt')),
  'a finished receipt no longer carries the address');
select is(
  (select payload from public.jobs where id = (select id from t_jobs where name = 'receipt')),
  jsonb_build_object('template', 'account_deleted', 'locale', 'de'),
  'the receipt keeps its template and locale');

-- ─── defer_job exhausted -> failed: the route sweep ───
select is(
  public.defer_job((select id from t_jobs where name = 'route_sweep'), 0, 'storage down'),
  'failed',
  'an exhausted route sweep defer lands failed');
select is(
  (select payload from public.jobs where id = (select id from t_jobs where name = 'route_sweep')),
  jsonb_build_object('paths', '[]'::jsonb, 'paths_scrubbed', 2),
  'a failed route sweep keeps a count, not the <user_id>/ paths');

-- ─── operator cancel: the dm sweep ───
update public.jobs set status = 'cancelled', finished_at = now()
 where id = (select id from t_jobs where name = 'dm_sweep');
select is(
  (select payload from public.jobs where id = (select id from t_jobs where name = 'dm_sweep')),
  jsonb_build_object('paths', '[]'::jsonb, 'paths_scrubbed', 1),
  'a cancelled dm sweep keeps a count, not the paths');

-- A second terminal write does not double the count or fail on the empty list.
update public.jobs set last_error = 'touched'
 where id = (select id from t_jobs where name = 'dm_sweep');
select is(
  (select (payload ->> 'paths_scrubbed')::int from public.jobs
    where id = (select id from t_jobs where name = 'dm_sweep')),
  1,
  'a later update of a scrubbed row leaves the count alone');

-- ─── out of scope: kinds with nothing of the erased account ───
select public.finish_job((select id from t_jobs where name = 'welcome'), 'done', null);
select is(
  (select payload from public.jobs where id = (select id from t_jobs where name = 'welcome')),
  jsonb_build_object('user_id', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaa0002', 'template', 'welcome'),
  'a finished lifecycle_email with no inline address is unchanged');
select public.finish_job((select id from t_jobs where name = 'safety'), 'done', null);
select is(
  (select payload ->> 'contact_email' from public.jobs
    where id = (select id from t_jobs where name = 'safety')),
  'c@scrub.local.test',
  'a safety_email names a contact who asked for nothing and is unchanged');

select is(
  (select count(*)::int from public.jobs
    where id in (select id from t_jobs)
      and status in ('done', 'failed', 'cancelled')),
  5,
  'every fixture job ended terminal, so each scrub assertion read a finished row');

select * from finish();
rollback;
