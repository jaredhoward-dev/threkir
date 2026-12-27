-- Pins migration 20280612100000 (issue #1692): the exercise demonstrations
-- switch is off with no row, follows the row, opens for a tester alone in the
-- testers state, and is not callable signed out.
begin;
select plan(7);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values
  ('e8d30000-0000-4000-8000-0000000000a1', 'authenticated', 'authenticated', 'a@exercisedemos.local', '', now(), now()),
  ('e8d30000-0000-4000-8000-0000000000b2', 'authenticated', 'authenticated', 'b@exercisedemos.local', '', now(), now());

insert into app_admins (user_id) values ('e8d30000-0000-4000-8000-0000000000b2');

delete from private.feature_flags where name = 'exercise_demos';

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"e8d30000-0000-4000-8000-0000000000a1","role":"authenticated"}';
select is(exercise_demos_enabled(), false, 'no row reads as off');

reset role;
insert into private.feature_flags (name, enabled) values ('exercise_demos', true);
set local role authenticated;
set local "request.jwt.claims" = '{"sub":"e8d30000-0000-4000-8000-0000000000a1","role":"authenticated"}';
select is(exercise_demos_enabled(), true, 'the row on reads as on');

reset role;
update private.feature_flags set enabled = false where name = 'exercise_demos';
set local role authenticated;
set local "request.jwt.claims" = '{"sub":"e8d30000-0000-4000-8000-0000000000a1","role":"authenticated"}';
select is(exercise_demos_enabled(), false, 'the row off reads as off');

reset role;
update private.feature_flags set testers = true where name = 'exercise_demos';
set local role authenticated;
set local "request.jwt.claims" = '{"sub":"e8d30000-0000-4000-8000-0000000000b2","role":"authenticated"}';
select is(exercise_demos_enabled(), true, 'on for testers: a tester sees it on');
set local "request.jwt.claims" = '{"sub":"e8d30000-0000-4000-8000-0000000000a1","role":"authenticated"}';
select is(exercise_demos_enabled(), false, 'on for testers: anyone else sees it off');

reset role;
select is(
  has_function_privilege('anon', 'public.exercise_demos_enabled()', 'execute'),
  false,
  'a signed-out caller cannot ask'
);
select is(
  has_function_privilege('authenticated', 'private.exercise_demos_enabled()', 'execute'),
  false,
  'the private reader is not callable by a client role'
);

select * from finish();
rollback;
