-- Pins 20280722100000, 20280722100100, 20280722100200 (decisions § 3508) and
-- 20280725100100 (decisions § 3516): a runner who erases their account leaves the finished safety alerts they
-- raised, and no alert still to be sent is lost.
--   1. A safety job names its runner, from its run or its contact request, and
--      not under a key delete-account's drain deletes by.
--   2. A finished alert loses the name, the run and its times, the contact it
--      went to, and an error text that quotes either.
--   3. One queued or running keeps them until it finishes.
--   4. An alert raised while the deletion was committing is cleared when it
--      finishes.
--   5. Another runner's alerts, and one nobody can be tied to, are untouched.
--   6. The backfill names the runner on older jobs.

begin;
select plan(20);

create function pg_temp.u(p text) returns uuid language sql immutable as
$$ select ('35080000-0000-4000-8000-' || lpad(p, 12, '0'))::uuid $$;
create function pg_temp.j(p_tag text) returns jsonb language sql as
$$ select payload - 'tag' from public.jobs where payload ->> 'tag' = p_tag $$;
create function pg_temp.id(p_tag text) returns bigint language sql as
$$ select id from public.jobs where payload ->> 'tag' = p_tag $$;

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
select pg_temp.u(k), 'authenticated', 'authenticated', k || '@runnergone.local', '', now(), now()
  from unnest(array['a1', 'a2', 'c1']) k;
insert into user_profiles (id, display_name, age_confirmed_at, terms_accepted_at, preferred_unit, subscription_tier)
values (pg_temp.u('a1'), 'Rosa Runner', now(), now(), 'km', 'free'),
       (pg_temp.u('a2'), 'Otto Other', now(), now(), 'km', 'free');
select tests.confirm_consent();

delete from jobs;
insert into safety_contacts (owner_id, contact_email)
values (pg_temp.u('a1'), 'c1@runnergone.local'), (pg_temp.u('a2'), 'c1@runnergone.local');

-- ── 1. Whose it is ──
select is(
  (select count(*)::int from jobs
    where kind = 'safety_email' and payload ->> 'template' = 'confirm'
      and payload ->> 'owner_user_id' = pg_temp.u('a1')::text),
  1, 'a contact request names the runner who made it');

update safety_contacts set confirmed_at = now(), contact_user_id = pg_temp.u('c1')
 where owner_id in (pg_temp.u('a1'), pg_temp.u('a2'));
insert into runs (id, user_id, started_at, duration_s, distance_m, source, is_public)
values (pg_temp.u('b1'), pg_temp.u('a1'), now(), 1800, 5000, 'app', false),
       (pg_temp.u('b2'), pg_temp.u('a2'), now(), 1800, 5000, 'app', false);
select is(
  (select payload ->> 'owner_user_id' from jobs
    where kind = 'safety_email' and payload ->> 'run_id' = pg_temp.u('b1')::text),
  pg_temp.u('a1')::text, 'a finish alert names the runner');
select is(
  (select count(*)::int from jobs
    where kind in ('safety_email', 'safety_sms') and payload ?| array['user_id', 'owner_id']),
  0, 'under no key the account drain deletes jobs by');

delete from jobs;
create function pg_temp.alert(p_tag text, p_run text) returns jsonb language sql as
$$ select jsonb_build_object(
     'tag', p_tag, 'template', 'overdue', 'contact_user_id', pg_temp.u('c1'),
     'contact_email', 'c1@runnergone.local',
     'owner_name', case p_run when 'b2' then 'Otto Other' else 'Rosa Runner' end,
     'run_id', pg_temp.u(p_run), 'started_at', '2028-07-01T06:00:00+00:00',
     'last_seen_at', '2028-07-01T07:00:00+00:00', 'view_token', pg_temp.u('77')) $$;
insert into jobs (kind, status, attempts, max_attempts, last_error, payload) values
  ('safety_email', 'failed',  5, 5, 'send: 554 rejected "Is Rosa Runner OK?"', pg_temp.alert('finished', 'b1')),
  ('safety_email', 'failed',  5, 5, 'send: connection refused',                pg_temp.alert('plain_error', 'b1')),
  ('safety_email', 'failed',  5, 5, 'send: 550 5.1.1 <C1@runnergone.local> user unknown', pg_temp.alert('refused', 'b1')),
  ('safety_email', 'queued',  0, 5, null, pg_temp.alert('waiting', 'b1')),
  ('safety_sms',   'running', 1, 5, null, pg_temp.alert('text', 'b1') || '{"contact_phone": "+15550003516"}'::jsonb),
  ('safety_email', 'done',    1, 5, null, pg_temp.alert('other', 'b2')),
  ('safety_email', 'running', 1, 5, null, pg_temp.alert('other_live', 'b2')),
  ('safety_email', 'done',    1, 5, null, pg_temp.alert('unknown', '99'));
create temp table others_before as
select id, payload from jobs where payload ->> 'tag' in ('other', 'other_live', 'unknown');

select lives_ok(format('delete from auth.users where id = %L', pg_temp.u('a1')), 'a runner erases their account');

-- ── 2. Finished ──
select is(
  pg_temp.j('finished'),
  '{"template": "overdue", "owner_erased": true}'::jsonb,
  'a finished alert keeps nothing about the runner, nor the contact it went to');
select is(
  (select last_error from jobs where id = pg_temp.id('finished')),
  'error text removed: it named a runner whose account was deleted',
  'nor an error that quotes the name');
select is(
  (select last_error from jobs where id = pg_temp.id('refused')),
  'error text removed: it named the contact of a runner whose account was deleted',
  'nor one that quotes the contact''s address, whatever its case');
select is((select last_error from jobs where id = pg_temp.id('plain_error')), 'send: connection refused', 'an error that does not is kept');

-- ── 3. Still to be sent ──
select is(
  pg_temp.j('waiting'),
  (pg_temp.alert('waiting', 'b1') - 'tag') || '{"owner_erased": true}'::jsonb,
  'an alert still queued keeps all it says, without the account id');
select is((select status from jobs where id = pg_temp.id('waiting')), 'queued', 'and stays queued');
update jobs set status = 'running', attempts = 1 where id = pg_temp.id('waiting');
select is(defer_job(pg_temp.id('waiting'), 0, 'send: try again'), 'queued', 'a retry puts it back');
select is(pg_temp.j('waiting') ->> 'owner_name', 'Rosa Runner', 'with the name');
select is(pg_temp.j('waiting') ->> 'contact_email', 'c1@runnergone.local', 'and the address it goes to');
update jobs set status = 'running', attempts = 2 where id = pg_temp.id('waiting');
select finish_job(pg_temp.id('waiting'), 'done', null);
select ok(
  not pg_temp.j('waiting') ?| array['owner_name', 'owner_user_id', 'run_id', 'started_at', 'last_seen_at', 'view_token',
                                    'contact_user_id', 'contact_email'],
  'once sent it loses them');
select finish_job(pg_temp.id('text'), 'done', null);
select ok(not pg_temp.j('text') ?| array['owner_name', 'run_id', 'contact_phone'], 'so does a text message');

-- ── 4. Raised during the deletion ──
insert into jobs (kind, status, attempts, max_attempts, payload) values
  ('safety_email', 'running', 1, 5,
   pg_temp.alert('race', 'b1') || jsonb_build_object('owner_user_id', pg_temp.u('a1')));
select finish_job(pg_temp.id('race'), 'done', null);
select ok(not pg_temp.j('race') ?| array['owner_name', 'owner_user_id', 'run_id'], 'an alert raised as the account went is cleared when it finishes');

-- ── 5. Everybody else ──
select finish_job(pg_temp.id('other_live'), 'done', null);
select is(
  (select count(*)::int from jobs j join others_before b using (id) where j.payload = b.payload), 3,
  'another runner''s alerts, and one whose run is gone, are as they were');
select is(pg_temp.j('other') ->> 'owner_user_id', pg_temp.u('a2')::text, 'and the other runner''s still names them');

-- ── 6. Raised before the migration ──
update jobs set payload = payload - 'owner_user_id' where id = pg_temp.id('other');
update public.jobs j
   set payload = j.payload || jsonb_build_object('owner_user_id', r.user_id)
  from public.runs r
 where j.kind in ('safety_email', 'safety_sms')
   and not j.payload ?| array['owner_user_id', 'owner_erased']
   and r.id = case
     when j.payload ->> 'run_id' ~* '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$'
     then (j.payload ->> 'run_id')::uuid
   end;
select is(pg_temp.j('other') ->> 'owner_user_id', pg_temp.u('a2')::text, 'the backfill names the runner from the run');
select is(pg_temp.j('unknown') ->> 'owner_user_id', null, 'and leaves a job whose run is gone');

select * from finish();
rollback;
