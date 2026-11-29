-- Pins migration 20280108101455 (decisions § 2622): one live account per
-- external athlete, enforced by integrations_live_external_id_uniq, and the
-- operator-only private.resolve_duplicate_athlete_links that retires rows
-- duplicated before the index existed.
--
-- Fixtures are inserted as the table owner: the subject is the index and the
-- function, not RLS (rls_integrations_test.sql covers that).

begin;
select plan(16);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values
  ('00000000-0000-0000-0000-00000026a201', 'authenticated', 'authenticated', 'a-2622@example.com', '', now(), now()),
  ('00000000-0000-0000-0000-00000026a202', 'authenticated', 'authenticated', 'b-2622@example.com', '', now(), now()),
  ('00000000-0000-0000-0000-00000026a203', 'authenticated', 'authenticated', 'c-2622@example.com', '', now(), now());

-- 1. The fresh-database path built the index.
select has_index(
  'public', 'integrations', 'integrations_live_external_id_uniq',
  'integrations_live_external_id_uniq exists'
);

insert into integrations (id, user_id, provider, external_id, created_at, updated_at)
values ('00000000-0000-0000-0000-00000026b001', '00000000-0000-0000-0000-00000026a201',
        'strava', '26229001', now() - interval '2 days', now() - interval '2 days');

-- 2. A second live link to the same athlete is refused.
select throws_ok(
  $$ insert into integrations (user_id, provider, external_id)
     values ('00000000-0000-0000-0000-00000026a202', 'strava', '26229001') $$,
  '23505', null,
  'a second live account cannot link an athlete another account holds live'
);

-- 3. A disconnected row may share the athlete: it is history, not a link.
select lives_ok(
  $$ insert into integrations (id, user_id, provider, external_id, disconnected_at, disconnected_reason, created_at, updated_at)
     values ('00000000-0000-0000-0000-00000026b002', '00000000-0000-0000-0000-00000026a202',
             'strava', '26229001', now(), 'user_initiated', now() - interval '1 day', now() - interval '1 hour') $$,
  'a disconnected row may name the athlete a live row holds'
);

-- 4. The same external id under another provider is a different athlete.
select lives_ok(
  $$ insert into integrations (user_id, provider, external_id)
     values ('00000000-0000-0000-0000-00000026a203', 'garmin', '26229001') $$,
  'the same id under another provider is not a duplicate'
);

-- 5. Rows without an external id are outside the index.
select lives_ok(
  $$ insert into integrations (user_id, provider)
     values ('00000000-0000-0000-0000-00000026a202', 'garmin') $$,
  'a row with no external id is not constrained'
);

-- 6-7. The resolver reaches no API role and nothing in the database calls it.
select ok(
  not has_function_privilege('anon', 'private.resolve_duplicate_athlete_links(boolean)', 'execute')
  and not has_function_privilege('authenticated', 'private.resolve_duplicate_athlete_links(boolean)', 'execute')
  and not has_function_privilege('service_role', 'private.resolve_duplicate_athlete_links(boolean)', 'execute'),
  'no API role can run the duplicate resolver; only an operator connected as the owner can'
);
select ok(
  not exists (select 1 from pg_proc p
               where p.prosrc ~ 'resolve_duplicate_athlete_links\s*\('
                 and p.proname <> 'resolve_duplicate_athlete_links')
  and not exists (select 1 from cron.job where command ~ 'resolve_duplicate_athlete_links'),
  'nothing in the database calls the resolver: no function body, trigger or cron job'
);

-- The production case: duplicates that predate the index. Drop it inside
-- this transaction and make B's row live beside A's, B the newer link.
drop index public.integrations_live_external_id_uniq;
update integrations
   set disconnected_at = null, disconnected_reason = null, updated_at = now()
 where id = '00000000-0000-0000-0000-00000026b002';

select is(
  (select count(*)::int from integrations
    where provider = 'strava' and external_id = '26229001' and disconnected_at is null),
  2,
  'fixture: two live rows share the athlete'
);

-- 9. The dry run names the newer row keep and the older one disconnect.
select results_eq(
  $$ select integration_id, action from private.resolve_duplicate_athlete_links()
      where external_id = '26229001' $$,
  $$ values ('00000000-0000-0000-0000-00000026b002'::uuid, 'keep'::text),
            ('00000000-0000-0000-0000-00000026b001'::uuid, 'disconnect'::text) $$,
  'the dry run keeps the most recently updated link and marks the rest'
);

-- 10-11. ... and changes nothing.
select is(
  (select count(*)::int from integrations
    where provider = 'strava' and external_id = '26229001' and disconnected_at is null),
  2,
  'the dry run disconnects nothing'
);
select hasnt_index(
  'public', 'integrations', 'integrations_live_external_id_uniq',
  'the dry run builds no index'
);

-- 12. Applying reports the same plan.
select results_eq(
  $$ select integration_id, action from private.resolve_duplicate_athlete_links(true)
      where external_id = '26229001' $$,
  $$ values ('00000000-0000-0000-0000-00000026b002'::uuid, 'keep'::text),
            ('00000000-0000-0000-0000-00000026b001'::uuid, 'disconnect'::text) $$,
  'applying reports the rows it acts on'
);

-- 13-14. The older row is disconnected, not deleted; the newer one stays live.
select results_eq(
  $$ select disconnected_at is not null, disconnected_reason from integrations
      where id = '00000000-0000-0000-0000-00000026b001' $$,
  $$ values (true, 'duplicate_athlete'::text) $$,
  'the older duplicate is kept as a disconnected row with its reason'
);
select ok(
  (select disconnected_at is null from integrations where id = '00000000-0000-0000-0000-00000026b002'),
  'the kept link stays live'
);

-- 15-16. The index is built, and enforces again.
select has_index(
  'public', 'integrations', 'integrations_live_external_id_uniq',
  'applying builds the index'
);
select throws_ok(
  $$ update integrations set disconnected_at = null
      where id = '00000000-0000-0000-0000-00000026b001' $$,
  '23505', null,
  'the retired duplicate cannot be made live again beside the kept link'
);

select * from finish();
rollback;
