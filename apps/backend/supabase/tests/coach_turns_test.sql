-- Pins migration 20280804100000: one question to the Coach, however many times
-- it is sent, is one stored question, one stored answer and one daily message,
-- and only the Coach server can say what became of it.

begin;

select plan(31);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values
  ('c0a70000-0000-0000-0000-0000000000a1', 'authenticated', 'authenticated',
   'turn-a@coach.local', '', now(), now()),
  ('c0a70000-0000-0000-0000-0000000000b2', 'authenticated', 'authenticated',
   'turn-b@coach.local', '', now(), now());

select tests.confirm_consent();

insert into training_plans (id, user_id, name, goal_event, goal_distance_m, start_date, end_date, days_per_week)
values ('c0a7dddd-0000-0000-0000-000000000001', 'c0a70000-0000-0000-0000-0000000000a1',
        'Coach turns plan', 'distance_10k', 10000, date '2026-01-05', date '2026-03-02', 4);

set local role service_role;
set local "request.jwt.claims" = '{"role":"service_role"}';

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

-- (4) The same id from another runner is a turn of their own.
select is(
  (select outcome from start_coach_turn('c0a70000-0000-0000-0000-0000000000b2', 'c0a7eeee-0000-0000-0000-000000000001')),
  'started',
  'another runner''s id does not collide');

-- (5) The answer ends the turn, and a second answer is not stored.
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

-- (6) A turn that failed is open to its retry at once.
select outcome from start_coach_turn('c0a70000-0000-0000-0000-0000000000a1', 'c0a7eeee-0000-0000-0000-000000000002', false);
select release_coach_turn('c0a70000-0000-0000-0000-0000000000a1', 'c0a7eeee-0000-0000-0000-000000000002');
select is(
  (select outcome from start_coach_turn('c0a70000-0000-0000-0000-0000000000a1', 'c0a7eeee-0000-0000-0000-000000000002')),
  'started',
  'a released turn can be started again');
select is(get_coach_usage('c0a70000-0000-0000-0000-0000000000a1'), 2,
  'a start with p_spend off costs nothing, and the retry costs one');

-- (7) A run that died is taken over after its lease, and its message stays
-- spent: nothing says how much of its answer it had streamed.
reset role;
update private.coach_turns set started_at = now() - interval '44 seconds'
 where turn_id = 'c0a7eeee-0000-0000-0000-000000000002';
set local role service_role;
select is(
  (select outcome from start_coach_turn('c0a70000-0000-0000-0000-0000000000a1', 'c0a7eeee-0000-0000-0000-000000000002')),
  'answering',
  'a run inside its lease keeps the turn');
reset role;
update private.coach_turns set started_at = now() - interval '46 seconds'
 where turn_id = 'c0a7eeee-0000-0000-0000-000000000002';
set local role service_role;
select results_eq(
  $$ select outcome, used
       from start_coach_turn('c0a70000-0000-0000-0000-0000000000a1', 'c0a7eeee-0000-0000-0000-000000000002') $$,
  $$ values ('started'::text, 3) $$,
  'a run past its lease loses the turn, and its message stays spent');

-- (8) An answer that broke off is kept, and its question can be asked again.
select isnt(
  store_coach_answer('c0a70000-0000-0000-0000-0000000000a1',
    'c0a7eeee-0000-0000-0000-000000000002', null, 'Cut a', false),
  null,
  'a partial answer is stored');
select results_eq(
  $$ select outcome, used
       from start_coach_turn('c0a70000-0000-0000-0000-0000000000a1', 'c0a7eeee-0000-0000-0000-000000000002') $$,
  $$ values ('started'::text, 4) $$,
  'a partial answer leaves the turn open, and its message stays spent');

-- (9) A question that has left the conversation is stored again, never handed
-- back: the answer would land beside no question.
select outcome from start_coach_turn('c0a70000-0000-0000-0000-0000000000a1', 'c0a7eeee-0000-0000-0000-000000000003', false);
select set_config('coach_test.question', store_coach_question(
  'c0a70000-0000-0000-0000-0000000000a1', 'c0a7eeee-0000-0000-0000-000000000003',
  null, 'Is it too hot?')::text, true);
update coach_messages set archived_at = now()
 where id = current_setting('coach_test.question')::uuid;
select isnt(
  store_coach_question(
    'c0a70000-0000-0000-0000-0000000000a1', 'c0a7eeee-0000-0000-0000-000000000003',
    null, 'Is it too hot?')::text,
  current_setting('coach_test.question'),
  'an archived question is stored again as a new row');
select is(
  (select count(*)::int from coach_messages
    where user_id = 'c0a70000-0000-0000-0000-0000000000a1'
      and content = 'Is it too hot?' and archived_at is null),
  1,
  'the new row is in the open conversation');
select isnt(
  store_coach_question(
    'c0a70000-0000-0000-0000-0000000000a1', 'c0a7eeee-0000-0000-0000-000000000003',
    'c0a7dddd-0000-0000-0000-000000000001', 'Is it too hot?')::text,
  (select id::text from coach_messages
    where user_id = 'c0a70000-0000-0000-0000-0000000000a1'
      and content = 'Is it too hot?' and archived_at is null and plan_id is null),
  'the same question in another plan''s conversation is a row of its own');

-- (10) A runner can call none of them, so no order of calls lowers their usage.
set local role authenticated;
set local "request.jwt.claims" = '{"sub":"c0a70000-0000-0000-0000-0000000000a1","role":"authenticated"}';
select throws_ok(
  $$ select * from start_coach_turn('c0a70000-0000-0000-0000-0000000000a1',
       'c0a7eeee-0000-0000-0000-000000000002') $$,
  '42501', 'permission denied for function start_coach_turn',
  'a runner cannot start a turn');
select throws_ok(
  $$ select store_coach_question('c0a70000-0000-0000-0000-0000000000a1',
       'c0a7eeee-0000-0000-0000-000000000002', null, 'x') $$,
  '42501', 'permission denied for function store_coach_question',
  'a runner cannot store a question under a turn');
select throws_ok(
  $$ select store_coach_answer('c0a70000-0000-0000-0000-0000000000a1',
       'c0a7eeee-0000-0000-0000-000000000002', null, 'Forged.', true) $$,
  '42501', 'permission denied for function store_coach_answer',
  'a runner cannot store an answer');
select throws_ok(
  $$ select release_coach_turn('c0a70000-0000-0000-0000-0000000000a1',
       'c0a7eeee-0000-0000-0000-000000000002') $$,
  '42501', 'permission denied for function release_coach_turn',
  'a runner cannot release a turn');
select throws_ok(
  $$ select count(*) from private.coach_turns $$,
  '42501', null,
  'a runner cannot read the turns');
select is(
  refund_coach_usage_slot('c0a70000-0000-0000-0000-0000000000a1', 'c0a7eeee-0000-0000-0000-000000000002'),
  false,
  'a turn''s id is not a refund ticket');
select is(get_coach_usage('c0a70000-0000-0000-0000-0000000000a1'), 4,
  'after all of it the runner''s usage is what it was');

-- (11) The turns are bounded per runner and retire on the usage sweep.
set local role service_role;
set local "request.jwt.claims" = '{"role":"service_role"}';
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

-- (12) Grants, read from the catalogue for both client roles.
select is(
  (select count(*)::int
     from unnest(array['anon', 'authenticated']) as r(role),
          unnest(array[
            'public.start_coach_turn(uuid, uuid, boolean)',
            'public.store_coach_question(uuid, uuid, uuid, text)',
            'public.store_coach_answer(uuid, uuid, uuid, text, boolean)',
            'public.release_coach_turn(uuid, uuid)']) as f(signature)
    where has_function_privilege(r.role, f.signature, 'execute')),
  0,
  'neither client role can execute any of them');
select is(
  (select count(*)::int
     from unnest(array[
            'public.start_coach_turn(uuid, uuid, boolean)',
            'public.store_coach_question(uuid, uuid, uuid, text)',
            'public.store_coach_answer(uuid, uuid, uuid, text, boolean)',
            'public.release_coach_turn(uuid, uuid)']) as f(signature)
    where has_function_privilege('service_role', f.signature, 'execute')),
  4,
  'the server can execute all four');

select * from finish();
rollback;
