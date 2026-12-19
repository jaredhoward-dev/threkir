-- Pins migration 20280219110000_session_plan_wait_between_steps (issue #1653).
--
--   1. A plan created now defaults to waiting between steps.
--   2. The column is not null.
--   3. clone_session_template copies the template's choice, off included.

begin;
select plan(4);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values
  ('99999999-0000-0000-0000-0000000d5301', 'authenticated', 'authenticated', 'author@swb.local', '', now(), now());

insert into session_plans (id, author_id, title)
values ('11111111-0000-0000-0000-0000000d5301',
        '99999999-0000-0000-0000-0000000d5301', 'Floor flow');

select is(
  (select wait_between_steps from session_plans where id = '11111111-0000-0000-0000-0000000d5301'),
  true, 'a new plan waits for Start between steps');

select throws_ok(
  $$ update session_plans set wait_between_steps = null
      where id = '11111111-0000-0000-0000-0000000d5301' $$,
  '23502', null, 'wait_between_steps is not null');

update session_plans set wait_between_steps = false
 where id = '11111111-0000-0000-0000-0000000d5301';

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"99999999-0000-0000-0000-0000000d5301","role":"authenticated"}';

select lives_ok(
  $$ select clone_session_template('11111111-0000-0000-0000-0000000d5301') $$,
  'the author clones the plan');

select is(
  (select wait_between_steps from session_plans
    where author_id = '99999999-0000-0000-0000-0000000d5301'
      and id <> '11111111-0000-0000-0000-0000000d5301'),
  false, 'the clone keeps the template''s auto-advance choice');

select * from finish();
rollback;
