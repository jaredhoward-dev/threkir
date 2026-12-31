-- One question to the Coach gets one stored question, one stored answer and one
-- daily message, however many times its client sends it (decisions § 3622).
--
-- A client names each question with a uuid it makes up and repeats on a retry.
-- `start_coach_turn` hands that turn to one request at a time and spends the
-- daily message in the same transaction. A second request is told the first is
-- still answering, or has answered.
--
-- `started_at` is the lease. The Coach Lambda is stopped at 30 seconds, so a
-- turn still unanswered after 45 belongs to a run that died, and the next
-- request takes it over. The dead run's message stays spent, because nothing
-- records how much of its answer it had streamed. Only the run itself gives its
-- message back, when it wrote nothing.
--
-- Only the Coach server calls these, with the runner's id from their verified
-- token. A runner who could end or restart a turn could have an answered
-- question answered again or its message given back.
--
-- Clients that send no id keep calling `spend_coach_usage_slot` and inserting
-- the question themselves.
--
-- Locks: a new empty table and functions. The foreign key takes SHARE ROW
-- EXCLUSIVE on auth.users for the instant of the CREATE and scans nothing.

create table private.coach_turns (
  user_id     uuid not null references auth.users (id) on delete cascade,
  turn_id     uuid not null,
  question_id uuid,
  started_at  timestamptz,
  answered_at timestamptz,
  created_at  timestamptz not null default now(),
  primary key (user_id, turn_id)
);

comment on table private.coach_turns is
  'Questions sent to the Coach by the id their client gave them: who is '
  'answering, whether it was answered and the coach_messages row of the '
  'question. Newest 32 per runner, swept after 7 days. Written only by the '
  'coach-turn functions.';

alter table private.coach_turns enable row level security;
revoke all on table private.coach_turns
  from public, anon, authenticated, service_role;

create or replace function public.start_coach_turn(
  p_user_id uuid,
  p_turn_id uuid,
  p_spend boolean default true
)
returns table (outcome text, used integer, spend_id uuid)
language plpgsql
security definer
set search_path = public
as $$
declare
  v_turn private.coach_turns%rowtype;
  v_used integer;
  v_spend uuid;
begin
  insert into private.coach_turns (user_id, turn_id)
    values (p_user_id, p_turn_id)
    on conflict do nothing;

  select t.* into v_turn
    from private.coach_turns t
   where t.user_id = p_user_id and t.turn_id = p_turn_id
     for update;

  if v_turn.answered_at is not null then
    return query select 'answered'::text, null::integer, null::uuid;
    return;
  end if;
  if v_turn.started_at > now() - interval '45 seconds' then
    return query select 'answering'::text, null::integer, null::uuid;
    return;
  end if;

  if p_spend then
    select s.used, s.spend_id into v_used, v_spend
      from spend_coach_usage_slot(p_user_id) s;
  end if;

  update private.coach_turns t
     set started_at = now()
   where t.user_id = p_user_id and t.turn_id = p_turn_id;

  delete from private.coach_turns t
   where t.user_id = p_user_id
     and t.turn_id <> p_turn_id
     and t.turn_id not in (
       select r.turn_id
         from private.coach_turns r
        where r.user_id = p_user_id and r.turn_id <> p_turn_id
        order by r.created_at desc, r.turn_id
        limit 31
     );

  return query select 'started'::text, v_used, v_spend;
end;
$$;

create or replace function public.store_coach_question(
  p_user_id uuid,
  p_turn_id uuid,
  p_plan_id uuid,
  p_content text
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_question uuid;
begin
  select t.question_id into v_question
    from private.coach_turns t
   where t.user_id = p_user_id and t.turn_id = p_turn_id
     for update;

  if v_question is not null and exists (
    select 1 from coach_messages c
     where c.id = v_question
       and c.user_id = p_user_id
       and c.plan_id is not distinct from p_plan_id
       and c.archived_at is null
       and c.content = p_content
  ) then
    return v_question;
  end if;

  insert into coach_messages (user_id, plan_id, role, content)
    values (p_user_id, p_plan_id, 'user', p_content)
    returning id into v_question;

  update private.coach_turns t
     set question_id = v_question
   where t.user_id = p_user_id and t.turn_id = p_turn_id;

  return v_question;
end;
$$;

-- The answer and the end of its turn are one write, so an answer cannot be
-- stored under a turn a retry may still take. An answer that broke off is kept
-- and its turn is open again.
create or replace function public.store_coach_answer(
  p_user_id uuid,
  p_turn_id uuid,
  p_plan_id uuid,
  p_content text,
  p_complete boolean
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_answered timestamptz;
  v_answer uuid;
begin
  select t.answered_at into v_answered
    from private.coach_turns t
   where t.user_id = p_user_id and t.turn_id = p_turn_id
     for update;

  if v_answered is not null then
    return null;
  end if;

  insert into coach_messages (user_id, plan_id, role, content)
    values (p_user_id, p_plan_id, 'assistant', p_content)
    returning id into v_answer;

  update private.coach_turns t
     set answered_at = case when p_complete then now() end,
         started_at = null
   where t.user_id = p_user_id and t.turn_id = p_turn_id;

  return v_answer;
end;
$$;

create or replace function public.release_coach_turn(p_user_id uuid, p_turn_id uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  update private.coach_turns t
     set started_at = null
   where t.user_id = p_user_id and t.turn_id = p_turn_id;
end;
$$;

revoke execute on function public.start_coach_turn(uuid, uuid, boolean)
  from public, anon, authenticated;
grant  execute on function public.start_coach_turn(uuid, uuid, boolean) to service_role;
revoke execute on function public.store_coach_question(uuid, uuid, uuid, text)
  from public, anon, authenticated;
grant  execute on function public.store_coach_question(uuid, uuid, uuid, text) to service_role;
revoke execute on function public.store_coach_answer(uuid, uuid, uuid, text, boolean)
  from public, anon, authenticated;
grant  execute on function public.store_coach_answer(uuid, uuid, uuid, text, boolean) to service_role;
revoke execute on function public.release_coach_turn(uuid, uuid)
  from public, anon, authenticated;
grant  execute on function public.release_coach_turn(uuid, uuid) to service_role;

comment on function public.start_coach_turn(uuid, uuid, boolean) is
  'Takes a question to the Coach for one request: started (with the count and '
  'refund ticket of spend_coach_usage_slot), answering or answered. A run that '
  'died is taken over after 45 s and its message stays spent.';
comment on function public.store_coach_question(uuid, uuid, uuid, text) is
  'Stores the question of a Coach turn once and returns its coach_messages id, '
  'on a retry too. One since deleted or archived is stored again.';
comment on function public.store_coach_answer(uuid, uuid, uuid, text, boolean) is
  'Stores the answer of a Coach turn and ends the turn, or null when it already '
  'has one. An incomplete answer leaves the turn open to a retry.';
comment on function public.release_coach_turn(uuid, uuid) is
  'Opens a Coach turn that failed to the next request with its id.';

-- 20261215_001's body plus the turns; the count is still of usage buckets.
create or replace function public.cleanup_stale_user_coach_usage()
returns integer
language plpgsql
security definer
set search_path = public
as $$
declare
  v_count integer;
begin
  delete from user_coach_usage
   where usage_date < (now() - interval '7 days')::date;
  get diagnostics v_count = row_count;
  delete from private.coach_turns
   where created_at < now() - interval '7 days';
  return v_count;
end;
$$;
