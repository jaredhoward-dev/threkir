-- Pins 20280716100000, 20280716100100 and 20280716100200 (decisions § 3487): a
-- safety contact who erases their account leaves the finished alerts sent to
-- them, and no alert still to be sent is lost.
--   1. A finished alert loses the id, the address, the phone, and an error text
--      that quotes the address.
--   2. One queued or running loses the id at once and keeps the address until
--      it finishes, through a retry and through a lost worker.
--   3. An alert queued while the deletion was committing is cleared when it
--      finishes.
--   4. Another contact's alerts, and an outside address's, are untouched.
--   5. Rows finished before the migration are cleared by the backfill.

begin;
select plan(18);

create function pg_temp.u(p text) returns uuid language sql immutable as
$$ select ('34870000-0000-4000-8000-' || lpad(p, 12, '0'))::uuid $$;

insert into auth.users (id, aud, role, email, email_confirmed_at, encrypted_password, created_at, updated_at)
select pg_temp.u(k), 'authenticated', 'authenticated', k || '@contactgone.local', now(), '', now(), now()
  from unnest(array['c1', 'c2']) k;
delete from jobs;

create function pg_temp.j(p_tag text) returns jsonb language sql as
$$ select payload - 'tag' from public.jobs where payload ->> 'tag' = p_tag $$;
create function pg_temp.id(p_tag text) returns bigint language sql as
$$ select id from public.jobs where payload ->> 'tag' = p_tag $$;

insert into jobs (kind, status, attempts, max_attempts, last_error, payload) values
  ('safety_email', 'failed',  5, 5, 'send: 550 5.1.1 <C1@contactgone.local> user unknown',
   jsonb_build_object('tag', 'finished', 'template', 'finish', 'contact_user_id', pg_temp.u('c1'), 'contact_email', 'c1@contactgone.local')),
  ('safety_email', 'failed',  5, 5, 'send: connection refused',
   jsonb_build_object('tag', 'plain_error', 'template', 'finish', 'contact_user_id', pg_temp.u('c1'), 'contact_email', 'c1@contactgone.local')),
  ('safety_email', 'queued',  0, 5, null,
   jsonb_build_object('tag', 'waiting', 'template', 'overdue', 'contact_user_id', pg_temp.u('c1'), 'contact_email', 'c1@contactgone.local')),
  ('safety_sms',   'running', 30, 30, null,
   jsonb_build_object('tag', 'text', 'template', 'overdue', 'contact_user_id', pg_temp.u('c1'), 'contact_phone', '+15550003487')),
  ('safety_email', 'running', 1, 5, null,
   jsonb_build_object('tag', 'lost', 'template', 'overdue', 'contact_user_id', pg_temp.u('c1'), 'contact_email', 'c1@contactgone.local')),
  ('safety_email', 'done',    1, 5, null,
   jsonb_build_object('tag', 'asked', 'template', 'confirm', 'contact_email', 'C1@contactgone.local')),
  ('safety_email', 'done',    1, 5, null,
   jsonb_build_object('tag', 'other', 'template', 'finish', 'contact_user_id', pg_temp.u('c2'), 'contact_email', 'c2@contactgone.local')),
  ('safety_email', 'running', 1, 5, null,
   jsonb_build_object('tag', 'other_live', 'template', 'finish', 'contact_user_id', pg_temp.u('c2'), 'contact_email', 'c1@contactgone.local')),
  ('safety_email', 'done',    1, 5, null,
   jsonb_build_object('tag', 'outsider', 'template', 'finish', 'contact_user_id', null, 'contact_email', 'out@elsewhere.local')),
  ('safety_email', 'done',    1, 5, null,
   jsonb_build_object('tag', 'before', 'template', 'finish', 'contact_user_id', pg_temp.u('99'), 'contact_email', 'before@contactgone.local'));
create temp table others_before as
select id, payload from jobs where payload ->> 'tag' in ('other', 'other_live', 'outsider');

select lives_ok(format('delete from auth.users where id = %L', pg_temp.u('c1')), 'a safety contact erases their account');

-- ── 1. Finished ──
select is(pg_temp.j('finished'), '{"template": "finish", "contact_erased": true}'::jsonb, 'a finished alert keeps neither the id nor the address');
select is((select last_error from jobs where id = pg_temp.id('finished')), 'error text removed: it named a contact whose account was deleted', 'nor an error that quotes the address, whatever its case');
select is((select last_error from jobs where id = pg_temp.id('plain_error')), 'send: connection refused', 'an error that does not is kept');
select is(pg_temp.j('asked'), '{"template": "confirm", "contact_erased": true}'::jsonb, 'a sent request that named them by address alone is cleared too');

-- ── 2. Still to be sent ──
select is(
  pg_temp.j('waiting'),
  '{"template": "overdue", "contact_email": "c1@contactgone.local", "contact_erased": true}'::jsonb,
  'an alert still queued keeps the address it goes to, without the id');
select is((select status from jobs where id = pg_temp.id('waiting')), 'queued', 'and stays queued');
update jobs set status = 'running', attempts = 1 where id = pg_temp.id('waiting');
select is(defer_job(pg_temp.id('waiting'), 0, 'send: try again'), 'queued', 'a retry puts it back');
select is(pg_temp.j('waiting') ->> 'contact_email', 'c1@contactgone.local', 'with its address');
update jobs set status = 'running', attempts = 2 where id = pg_temp.id('waiting');
select finish_job(pg_temp.id('waiting'), 'done', null);
select is(pg_temp.j('waiting'), '{"template": "overdue", "contact_erased": true}'::jsonb, 'once sent it loses the address');

select is(defer_job(pg_temp.id('text'), 0, 'send: +15550003487 is unreachable'), 'failed', 'a text message runs out of attempts');
select is(
  (select payload - 'tag' || jsonb_build_object('error', last_error) from jobs where id = pg_temp.id('text')),
  '{"template": "overdue", "contact_erased": true, "error": "error text removed: it named a contact whose account was deleted"}'::jsonb,
  'and keeps no phone number, in the job or in its error');

update jobs set locked_at = now() - interval '11 minutes', locked_by = 'gone' where id = pg_temp.id('lost');
select private.requeue_lost_jobs();
select results_eq(
  $$ select status, payload ->> 'contact_email' from jobs where payload ->> 'tag' = 'lost' order by id $$,
  $$ values ('cancelled', null::text), ('queued', 'c1@contactgone.local') $$,
  'an alert whose worker died is sent again, and the dead copy is cleared');

-- ── 3. Queued during the deletion ──
insert into jobs (kind, status, attempts, max_attempts, payload) values
  ('safety_email', 'running', 1, 5,
   jsonb_build_object('tag', 'race', 'template', 'overdue', 'contact_user_id', pg_temp.u('c1'), 'contact_email', 'c1@contactgone.local'));
select finish_job(pg_temp.id('race'), 'done', null);
select is(pg_temp.j('race'), '{"template": "overdue", "contact_erased": true}'::jsonb, 'an alert queued as the account went is cleared when it finishes');

-- ── 4. Everybody else ──
select finish_job(pg_temp.id('other_live'), 'done', null);
select is(
  (select count(*)::int from jobs j join others_before b using (id) where j.payload = b.payload), 3,
  'another contact''s alerts and an outside address are as they were');
select is((select status from jobs where id = pg_temp.id('other_live')), 'done', 'one of them finished since');

-- ── 5. Finished before the migration ──
select is(pg_temp.j('before') ->> 'contact_email', 'before@contactgone.local', 'an older row holds a contact who had already gone');
update public.jobs j
   set status = j.status
 where j.kind in ('safety_email', 'safety_sms')
   and j.status in ('done', 'failed', 'cancelled')
   and j.payload ->> 'contact_user_id' is not null
   and not exists (
     select 1 from auth.users u where u.id::text = j.payload ->> 'contact_user_id'
   );
select is(pg_temp.j('before'), '{"template": "finish", "contact_erased": true}'::jsonb, 'and the backfill clears it');

select * from finish();
rollback;
