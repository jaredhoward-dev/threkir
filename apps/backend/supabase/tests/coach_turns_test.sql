-- Pins migration 20280804100000: one question to the Coach, however many times
-- it is sent, is one stored question, one stored answer and one daily message.

begin;

select plan(27);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values
  ('c0a70000-0000-0000-0000-0000000000a1', 'authenticated', 'authenticated',
   'turn-a@coach.local', '', now(), now()),
  ('c0a70000-0000-0000-0000-0000000000b2', 'authenticated', 'authenticated',
   'turn-b@coach.local', '', now(), now());

select tests.confirm_consent();

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"c0a70000-0000-0000-0000-0000000000a1","role":"authenticated"}';

-- (1) The first request takes the turn and spends one message.
select results_eq(
  $$ select outcome, used, spend_id is not null
       from start_coach_turn('c0a70000-0000-0000-0000-0000000000a1', 'c0a7eeee-0000-0000-0000-000000000001') $$,
  $$ values ('started'::text, 1, true) $$,
  'the first request takes the turn, with a count and a ticket');

-- (2) A retry while it is answering takes nothing and spends nothing.
select results_eq(
  $$ select outcome, used, spend_id
       from start_coach_turn('c0a70000-0000-0000-0000-0000000000a1', 'c0a7eeee-0000-0000-0000-000000000001') $$,
  $$ values ('answering'::text, null::integer, null::uuid) $$,
  'a retry during the first answer is told so, and gets no ticket');
select is(get_coach_usage('c0a70000-0000-0000-0000-0000000000a1'), 1,
  'the refused retry spent no message');

-- (3) The question is stored once, whoever asks to store it again.
select set_config('coach_test.question', store_coach_question(
  'c0a70000-0000-0000-0000-0000000000a1', 'c0a7eeee-0000-0000-0000-000000000001',
  null, 'How should I taper?')::text, true);
select is(
  store_coach_question(
    'c0a70000-0000-0000-0000-0000000000a1', 'c0a7eeee-0000-0000-0000-000000000001',
    null, 'How should I taper?')::text,
  current_setting('coach_test.question'),
  'storing the question again returns the same row');
select results_eq(
  $$ select role, content from coach_messages
      where user_id = 'c0a70000-0000-0000-0000-0000000000a1' $$,
  $$ values ('user'::text, 'How should I taper?'::text) $$,
  'one question is in the conversation');

-- (4) A runner cannot write an answer, or read the turns.
select throws_ok(
  $$ select store_coach_answer('c0a70000-0000-0000-0000-0000000000a1',
       'c0a7eeee-0000-0000-0000-000000000001', null, 'Forged.', true) $$,
  '42501', 'permission denied for function store_coach_answer',
  'a runner cannot store an answer');
select throws_ok(
  $$ select count(*) from private.coach_turns $$,
  '42501', null,
  'a runner cannot read the turns, so no ticket can be lifted off them');

-- (5) Nobody can act on another runner's turn.
select throws_ok(
  $$ select * from start_coach_turn('c0a70000-0000-0000-0000-0000000000b2', gen_random_uuid()) $$,
  '42501', 'start_coach_turn: not authorized',
  'a runner cannot start another runner''s turn');
select throws_ok(
  $$ select store_coach_question('c0a70000-0000-0000-0000-0000000000b2', gen_random_uuid(), null, 'x') $$,
  '42501', 'store_coach_question: not authorized',
  'a runner cannot store another runner''s question');
select throws_ok(
  $$ select release_coach_turn('c0a70000-0000-0000-0000-0000000000b2', gen_random_uuid()) $$,
  '42501', 'release_coach_turn: not authorized',
  'a runner cannot release another runner''s turn');

-- (6) The same id from another runner is a turn of their own.
set local "request.jwt.claims" = '{"sub":"c0a70000-0000-0000-0000-0000000000b2","role":"authenticated"}';
select is(
  (select outcome from start_coach_turn('c0a70000-0000-0000-0000-0000000000b2', 'c0a7eeee-0000-0000-0000-000000000001')),
  'started',
  'another runner''s id does not collide');

-- (7) The answer ends the turn, and a second answer is not stored.
set local role service_role;
set local "request.jwt.claims" = '{"role":"service_role"}';
select isnt(
  store_coach_answer('c0a70000-0000-0000-0000-0000000000a1',
    'c0a7eeee-0000-0000-0000-000000000001', null, 'Cut a third.', true),
  null,
  'the answer is stored');
select is(
  store_coach_answer('c0a70000-0000-0000-0000-0000000000a1',
    'c0a7eeee-0000-0000-0000-000000000001', null, 'Cut a half.', true),
  null,
  'a second answer to the same question is refused');

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"c0a70000-0000-0000-0000-0000000000a1","role":"authenticated"}';
select is(
  (select count(*)::int from coach_messages
    where user_id = 'c0a70000-0000-0000-0000-0000000000a1' and role = 'assistant'),
  1,
  'one answer is in the conversation');
select release_coach_turn('c0a70000-0000-0000-0000-0000000000a1', 'c0a7eeee-0000-0000-0000-000000000001');
select is(
  (select outcome from start_coach_turn('c0a70000-0000-0000-0000-0000000000a1', 'c0a7eeee-0000-0000-0000-000000000001')),
  'answered',
  'a retry after the answer is told so, even after a release');
select is(get_coach_usage('c0a70000-0000-0000-0000-0000000000a1'), 1,
  'one question cost one message');

-- (8) A turn that failed is open to its retry at once.
select outcome from start_coach_turn('c0a70000-0000-0000-0000-0000000000a1', 'c0a7eeee-0000-0000-0000-000000000002', false);
select release_coach_turn('c0a70000-0000-0000-0000-0000000000a1', 'c0a7eeee-0000-0000-0000-000000000002');
select is(
  (select outcome from start_coach_turn('c0a70000-0000-0000-0000-0000000000a1', 'c0a7eeee-0000-0000-0000-000000000002')),
  'started',
  'a released turn can be started again');
select is(get_coach_usage('c0a70000-0000-0000-0000-0000000000a1'), 2,
  'a start with p_spend off costs nothing, and the retry costs one');

-- (9) A run that died is taken over after its lease, for one message in all.
reset role;
update private.coach_turns set started_at = now() - interval '44 seconds'
 where turn_id = 'c0a7eeee-0000-0000-0000-000000000002';
set local role authenticated;
select is(
  (select outcome from start_coach_turn('c0a70000-0000-0000-0000-0000000000a1', 'c0a7eeee-0000-0000-0000-000000000002')),
  'answering',
  'a run inside its lease keeps the turn');
reset role;
update private.coach_turns set started_at = now() - interval '46 seconds'
 where turn_id = 'c0a7eeee-0000-0000-0000-000000000002';
set local role authenticated;
select is(
  (select outcome from start_coach_turn('c0a70000-0000-0000-0000-0000000000a1', 'c0a7eeee-0000-0000-0000-000000000002')),
  'started',
  'a run past its lease loses the turn');
select is(get_coach_usage('c0a70000-0000-0000-0000-0000000000a1'), 2,
  'the dead run''s message was given back before the new one was spent');

-- (10) An answer that broke off is kept, and its question can be asked again.
set local role service_role;
set local "request.jwt.claims" = '{"role":"service_role"}';
select isnt(
  store_coach_answer('c0a70000-0000-0000-0000-0000000000a1',
    'c0a7eeee-0000-0000-0000-000000000002', null, 'Cut a', false),
  null,
  'a partial answer is stored');
set local role authenticated;
set local "request.jwt.claims" = '{"sub":"c0a70000-0000-0000-0000-0000000000a1","role":"authenticated"}';
select results_eq(
  $$ select outcome, used
       from start_coach_turn('c0a70000-0000-0000-0000-0000000000a1', 'c0a7eeee-0000-0000-0000-000000000002') $$,
  $$ values ('started'::text, 3) $$,
  'a partial answer leaves the turn open, and its message stays spent');

-- (11) The turns are bounded per runner and retire on the usage sweep.
do $flood$
declare i int;
begin
  for i in 1..40 loop
    perform start_coach_turn('c0a70000-0000-0000-0000-0000000000a1', gen_random_uuid(), false);
  end loop;
end
$flood$;
reset role;
select is(
  (select count(*)::int from private.coach_turns
    where user_id = 'c0a70000-0000-0000-0000-0000000000a1'),
  32,
  'a runner holds the newest 32 turns');
update private.coach_turns set created_at = now() - interval '8 days'
 where user_id = 'c0a70000-0000-0000-0000-0000000000a1';
select cleanup_stale_user_coach_usage();
select is(
  (select count(*)::int from private.coach_turns
    where user_id in ('c0a70000-0000-0000-0000-0000000000a1', 'c0a70000-0000-0000-0000-0000000000b2')),
  1,
  'the usage sweep drops turns older than 7 days and keeps the rest');

-- (12) Grants.
select ok(
  not has_function_privilege('anon', 'public.start_coach_turn(uuid, uuid, boolean)', 'execute')
  and not has_function_privilege('anon', 'public.store_coach_question(uuid, uuid, uuid, text)', 'execute')
  and not has_function_privilege('anon', 'public.release_coach_turn(uuid, uuid)', 'execute')
  and not has_function_privilege('anon', 'public.store_coach_answer(uuid, uuid, uuid, text, boolean)', 'execute'),
  'anon can execute none of them');
select ok(
  has_function_privilege('service_role', 'public.store_coach_answer(uuid, uuid, uuid, text, boolean)', 'execute'),
  'the server can store an answer');

select * from finish();
rollback;
