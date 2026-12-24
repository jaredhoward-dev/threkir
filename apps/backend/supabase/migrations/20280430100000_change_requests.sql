-- A connected app asks to change something the runner entered; only the runner
-- can say yes, in Threkir (issue #1684 "Safety design" 2, 3 and 5, P3.3, P4.4;
-- decisions § 3221). Gym workouts are the first kind.
--
-- Behind the `mcp_own_data_write` switch, consent page 3 and the level 'edit',
-- all from earlier migrations.
--
--   * public.change_requests: one row per request, with the exact values before
--     and after and a fingerprint of the item. No client role holds a grant on
--     it. It is in public only so the data export can read it as service_role.
--   * public.mcp_request_gym_workout_edit / _delete: store a request and change
--     nothing else. public.mcp_waiting_changes: the app's own waiting ones.
--   * public.list_change_requests, answer_change_request, undo_change_request:
--     the runner's own session only. A token that names a client is refused,
--     and mcp_connector may not execute them.
--   * private.lock_change_item, change_item_fingerprint, apply_change_edit and
--     undo_change_edit hold what differs between kinds of item; a later kind
--     replaces those four and leaves the runner's three functions alone.
--   * An answer applies a request once, within 24 hours, and only while the
--     item still has its fingerprint and nothing else was logged at the time it
--     moves a workout to. A delete goes through
--     private.put_in_trash; without `recently_deleted` it is refused. An edit
--     can be undone until 28 days after it was asked for, unless the workout
--     changed since.
--   * A waiting request is only as good as the app's level: removing the app,
--     or lowering it below 'edit', closes what it asked for, and an answer
--     looks at the level again.
--   * One order of locks for all of them: the runner's user_profiles row, the
--     item, the request. The first makes two answers, an answer and a consent
--     withdrawal, and two requests take turns.
--   * What is stored goes with what it is about: an edit's values when the
--     workout is deleted, a delete's summary when the workout leaves the trash,
--     all of it when health-data consent is withdrawn or the account deleted,
--     and any answered or expired request at the next daily purge. Refusing,
--     undoing or finding a request out of date clears its values at once.
--
-- public.mcp_log_gym_workout is replaced so that logging and editing check a
-- workout with the same code; what it takes, stores and answers is unchanged.
-- Also replaced: private.clashing_gym_workout (can leave one workout out),
-- private.erase_health_records and private.deleted_items_overdue_summary (both
-- 20280422110000), each from its latest definition.
--
-- Errors carry the gym writes' SQLSTATEs: MCPV1 refused as asked, MCPN1 no such
-- workout, MCPF1 switched off or not allowed, MCPL1 a limit.
--
-- Lock: one new table, functions, and a trigger on gym_workouts and on
-- deleted_items, which wait for writes in flight (docs/backend/migration_locks.md).

set local lock_timeout = '5s';

create table public.change_requests (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users (id) on delete cascade,
  client_id text not null,
  request_id text not null,
  payload_hash text not null,
  item_kind text not null
    constraint change_requests_item_kind_check check (item_kind in ('gym_workout')),
  item_id uuid not null,
  item_name text constraint change_requests_item_name_length check (length(item_name) <= 120),
  item_date timestamptz,
  action text not null
    constraint change_requests_action_check check (action in ('edit', 'delete')),
  before jsonb not null,
  after jsonb,
  fingerprint text not null constraint change_requests_fingerprint_length check (length(fingerprint) <= 128),
  status text not null default 'waiting'
    constraint change_requests_status_check
    check (status in ('waiting', 'applied', 'refused', 'stale', 'undone')),
  -- What the edit replaced, for the undo, and the item's fingerprint after it.
  original jsonb,
  applied_fingerprint text
    constraint change_requests_applied_fingerprint_length check (length(applied_fingerprint) <= 128),
  created_at timestamptz not null default now(),
  answered_at timestamptz,
  unique (user_id, client_id, request_id)
);

create index change_requests_user_created_at on public.change_requests (user_id, created_at desc);
create index change_requests_item_id on public.change_requests (item_id);
create index change_requests_created_at on public.change_requests (created_at);

comment on table public.change_requests is
  'Changes connected apps asked to make to what the runner entered, each waiting for the runner''s own answer in Threkir. No client grants; reached through list_change_requests, answer_change_request and undo_change_request (decisions § 3221).';

alter table public.change_requests enable row level security;
revoke all on public.change_requests from public, anon, authenticated;
grant all on public.change_requests to service_role;

create or replace function private.change_request_answer_window()
returns interval
language sql
immutable
set search_path = ''
as $$ select interval '24 hours' $$;

revoke execute on function private.change_request_answer_window() from public, anon, authenticated, service_role;

-- When a request stops being answerable, or an applied one undoable.
create or replace function private.change_request_expires_at(p_request public.change_requests)
returns timestamptz
language sql
stable
security definer
set search_path = ''
as $$
  select p_request.created_at
         + case when p_request.status = 'waiting' then private.change_request_answer_window()
                else private.deleted_item_lifetime() end;
$$;

revoke execute on function private.change_request_expires_at(public.change_requests) from public, anon, authenticated, service_role;

-- The first lock of every function here. Stronger than the share lock the trash
-- takes on the same row, so those take turns with these too.
create or replace function private.lock_change_requests(p_user_id uuid)
returns void
language sql
volatile
security definer
set search_path = ''
as $$
  select 1 from public.user_profiles p where p.id = p_user_id for no key update;
$$;

revoke execute on function private.lock_change_requests(uuid) from public, anon, authenticated, service_role;

create or replace function private.close_change_request(p_id uuid, p_status text)
returns void
language sql
volatile
security definer
set search_path = ''
as $$
  update public.change_requests c
     set status = p_status, answered_at = now(), item_name = null, item_date = null,
         before = '{}'::jsonb, after = null, original = null
   where c.id = p_id;
$$;

revoke execute on function private.close_change_request(uuid, text) from public, anon, authenticated, service_role;

-- ─────────────────────────── The checks on a workout, shared by log and edit ───────────────────────────

create or replace function private.mcp_gym_started_at(p_value jsonb)
returns timestamptz
language plpgsql
stable
set search_path = ''
as $$
begin
  if jsonb_typeof(p_value) is distinct from 'string'
     or (p_value #>> '{}') !~ '^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}(:\d{2}(\.\d+)?)?(Z|[+-]\d{2}:\d{2})$' then
    raise exception 'workout: started_at must be a date and time with its offset, e.g. 2026-12-18T07:30:00-05:00'
      using errcode = 'MCPV1';
  end if;
  return (p_value #>> '{}')::timestamptz;
exception when data_exception then
  raise exception 'workout: started_at is not a date and time' using errcode = 'MCPV1';
end;
$$;

revoke execute on function private.mcp_gym_started_at(jsonb) from public, anon, authenticated;

create or replace function private.mcp_gym_check_time(p_start timestamptz, p_duration_s integer)
returns void
language plpgsql
stable
set search_path = ''
as $$
declare
  c_earliest_start constant timestamptz := '2000-01-01T00:00:00Z';
begin
  if p_start + make_interval(secs => coalesce(p_duration_s, 0)) > now() then
    raise exception 'workout: it would end in the future; check started_at (when it started, not when it ended) and duration_s'
      using errcode = 'MCPV1';
  end if;
  if p_start < c_earliest_start then
    raise exception 'workout: started_at is before the year 2000; check the year' using errcode = 'MCPV1';
  end if;
end;
$$;

revoke execute on function private.mcp_gym_check_time(timestamptz, integer) from public, anon, authenticated;

-- [{ name, sets: [{ set_type?, reps?, load?, rpe?, duration_s? }] }] with loads in
-- p_unit, as one flat list in order: { exercise, set_type, reps, weight_kg, rpe,
-- duration_s }, loads in kg.
create or replace function private.mcp_gym_payload_sets(p_exercises jsonb, p_unit jsonb)
returns jsonb
language plpgsql
immutable
set search_path = ''
as $$
declare
  c_max_exercises constant integer := 30;
  c_max_sets constant integer := 20;
  c_lb_kg constant numeric := 0.45359237;
  v_unit text := p_unit #>> '{}';
  v_sets jsonb := '[]'::jsonb;
  v_ex jsonb;
  v_set jsonb;
  v_ei integer := 0;
  v_si integer;
  v_where text;
  v_set_where text;
  v_name text;
  v_set_type text;
  v_reps integer;
  v_load numeric;
  v_rpe numeric;
  v_set_duration integer;
begin
  if jsonb_typeof(p_unit) is distinct from 'string' or v_unit not in ('kg', 'lb') then
    raise exception 'workout: unit must be "kg" or "lb", the unit every load in it is given in' using errcode = 'MCPV1';
  end if;
  if jsonb_typeof(p_exercises) is distinct from 'array'
     or jsonb_array_length(p_exercises) not between 1 and c_max_exercises then
    raise exception 'workout: exercises must be a list of 1 to % exercises', c_max_exercises using errcode = 'MCPV1';
  end if;

  for v_ex in select e from jsonb_array_elements(p_exercises) e loop
    v_ei := v_ei + 1;
    v_where := 'exercise ' || v_ei;
    if jsonb_typeof(v_ex) <> 'object' then
      raise exception '%: must be an object', v_where using errcode = 'MCPV1';
    end if;
    perform private.mcp_gym_known_fields(v_ex, v_where, array['name', 'sets']);
    v_name := private.mcp_plan_text(v_ex -> 'name', v_where, 'name', 120);
    if coalesce(public.normalise_exercise_name(v_name), '') = '' then
      raise exception '%: name is required', v_where using errcode = 'MCPV1';
    end if;
    if private.mcp_gym_text_has_load(v_name) then
      raise exception '%: "%" carries a load in its text; name the exercise alone and put the load on each set, so it counts in totals and records',
        v_where, left(v_name, 60) using errcode = 'MCPV1';
    end if;
    if jsonb_typeof(v_ex -> 'sets') is distinct from 'array'
       or jsonb_array_length(v_ex -> 'sets') not between 1 and c_max_sets then
      raise exception '%: sets must be a list of 1 to % sets', v_where, c_max_sets using errcode = 'MCPV1';
    end if;

    v_si := 0;
    for v_set in select s from jsonb_array_elements(v_ex -> 'sets') s loop
      v_si := v_si + 1;
      v_set_where := v_where || ', set ' || v_si;
      if jsonb_typeof(v_set) <> 'object' then
        raise exception '%: must be an object', v_set_where using errcode = 'MCPV1';
      end if;
      perform private.mcp_gym_known_fields(v_set, v_set_where, array['set_type', 'reps', 'load', 'rpe', 'duration_s']);
      v_set_type := coalesce(v_set ->> 'set_type', 'working');
      if (v_set ? 'set_type' and jsonb_typeof(v_set -> 'set_type') not in ('string', 'null'))
         or v_set_type not in ('warmup', 'working', 'dropset', 'amrap', 'failure', 'backoff') then
        raise exception '%: set_type must be warmup, working, dropset, amrap, failure or backoff', v_set_where
          using errcode = 'MCPV1';
      end if;
      v_reps := private.mcp_gym_number(v_set -> 'reps', v_set_where, 'reps', 1, 1000, true);
      v_load := private.mcp_gym_number(v_set -> 'load', v_set_where, 'load',
        0, case v_unit when 'lb' then 2200 else 1000 end, false);
      v_rpe := private.mcp_gym_number(v_set -> 'rpe', v_set_where, 'rpe', 1, 10, false);
      v_set_duration := private.mcp_gym_number(v_set -> 'duration_s', v_set_where, 'duration_s', 1, 14400, true);
      if v_reps is null and v_set_duration is null then
        raise exception '%: give the reps done, or duration_s for a timed set', v_set_where using errcode = 'MCPV1';
      end if;
      v_sets := v_sets || jsonb_build_object(
        'exercise', v_name, 'set_type', v_set_type, 'reps', v_reps,
        'weight_kg', round(case v_unit when 'lb' then v_load * c_lb_kg else v_load end, 2),
        'rpe', round(v_rpe, 1), 'duration_s', v_set_duration);
    end loop;
  end loop;
  return v_sets;
end;
$$;

revoke execute on function private.mcp_gym_payload_sets(jsonb, jsonb) from public, anon, authenticated;

-- A workout's sets in the shape above.
create or replace function private.gym_workout_sets(p_workout_id uuid)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(jsonb_agg(jsonb_build_object(
           'exercise', s.exercise_name, 'set_type', s.set_type, 'reps', s.reps,
           'weight_kg', s.weight_kg, 'rpe', s.rpe, 'duration_s', s.duration_s) order by s.set_index, s.id), '[]'::jsonb)
    from public.gym_sets s
   where s.workout_id = p_workout_id;
$$;

revoke execute on function private.gym_workout_sets(uuid) from public, anon, authenticated;

-- Writes sets in the shape above, numbered from 0. p_replaced holds the rows they
-- replace, whose catalogue links are kept, as the app's editor keeps them. A new
-- name is linked as that editor links a typed one; the runner's own entry comes
-- before a shared one of the same name.
create or replace function private.insert_gym_sets(p_workout_id uuid, p_user_id uuid, p_sets jsonb, p_replaced jsonb default '[]')
returns void
language sql
volatile
security definer
set search_path = ''
as $$
  insert into public.gym_sets (
    workout_id, set_index, exercise_name, exercise_id, set_type, reps, weight_kg, rpe, duration_s)
  select p_workout_id, t.n - 1, t.s ->> 'exercise',
         coalesce(
           (select (r ->> 'exercise_id')::uuid
              from jsonb_array_elements(p_replaced) r
             where r ->> 'exercise_key' = public.normalise_exercise_name(t.s ->> 'exercise')
               and r ->> 'exercise_id' is not null
             limit 1),
           (select x.id
              from public.exercises x
             where x.name_key = public.normalise_exercise_name(t.s ->> 'exercise')
               and (x.author_id is null or x.author_id = p_user_id)
             order by x.author_id nulls last
             limit 1)),
         t.s ->> 'set_type', (t.s ->> 'reps')::integer, (t.s ->> 'weight_kg')::numeric,
         (t.s ->> 'rpe')::numeric, (t.s ->> 'duration_s')::integer
    from jsonb_array_elements(p_sets) with ordinality as t(s, n)
   order by t.n;
$$;

revoke execute on function private.insert_gym_sets(uuid, uuid, jsonb, jsonb) from public, anon, authenticated;

-- From 20280422105000_mcp_gym_log.sql, plus p_except: a workout being edited does
-- not clash with itself. A length of 0 stands for a workout with none.
drop function private.clashing_gym_workout(uuid, timestamptz, integer);

create or replace function private.clashing_gym_workout(p_user uuid, p_start timestamptz, p_duration_s integer, p_except uuid default null)
returns table (id uuid, in_progress boolean)
language sql
stable
security definer
set search_path = ''
as $$
  select g.id, g.metadata ? 'gym_session_draft'
    from public.gym_workouts g
   cross join lateral (
     select abs(extract(epoch from g.started_at - p_start))::numeric as start_gap_s,
            extract(epoch from
              least(g.started_at + make_interval(secs => g.duration_s), p_start + make_interval(secs => p_duration_s))
              - greatest(g.started_at, p_start))::numeric as overlap_s
   ) o
   where g.user_id = p_user
     and g.id is distinct from p_except
     and g.started_at > p_start - interval '1 day'
     and g.started_at < p_start + make_interval(secs => p_duration_s) + interval '15 minutes'
     and case when coalesce(g.duration_s, 0) > 0
              then o.overlap_s * 2 >= least(g.duration_s, p_duration_s)
                   or (o.start_gap_s <= 900
                       and abs(g.duration_s - p_duration_s)::bigint * 5 <= greatest(g.duration_s, p_duration_s))
              else g.started_at >= p_start - interval '15 minutes'
         end
   order by o.start_gap_s, g.id
   limit 1;
$$;

revoke execute on function private.clashing_gym_workout(uuid, timestamptz, integer, uuid) from public, anon, authenticated;

-- From 20280422105000_mcp_gym_log.sql, with its checks moved to the functions above.
-- payload: { request_id, started_at, duration_s, unit: 'kg' | 'lb', routine_id?,
--            exercises: [{ name, sets: [{ set_type?, reps?, load?, rpe?, duration_s? }] }] }
create or replace function public.mcp_log_gym_workout(payload jsonb)
returns table (id uuid, started_at timestamptz, set_count integer, volume_kg numeric, repeated boolean)
language plpgsql
security definer
set search_path = ''
as $$
declare
  c_logs_a_day constant integer := 30;
  c_max_workout_s constant integer := 86400;
  v_uid uuid := private.mcp_gym_log_write_gate();
  v_request text;
  v_body jsonb;
  v_hash text;
  v_first_hash text;
  v_id uuid;
  v_started timestamptz;
  v_duration integer;
  v_routine uuid;
  v_title text;
  v_sets jsonb;
  v_clash record;
  v_allowed boolean;
  v_retry integer;
begin
  if payload is null or jsonb_typeof(payload) <> 'object' then
    raise exception 'workout: the workout must be an object' using errcode = 'MCPV1';
  end if;
  if not payload ? 'request_id' or jsonb_typeof(payload -> 'request_id') = 'null' then
    raise exception 'request_id is required: send a new UUID with every workout, and the same one only to retry a call whose reply was lost'
      using errcode = 'MCPV1';
  end if;
  if jsonb_typeof(payload -> 'request_id') <> 'string'
     or (payload ->> 'request_id') !~ '^[A-Za-z0-9_-]{8,64}$' then
    raise exception 'request_id must be 8 to 64 letters, digits, - or _, such as a UUID' using errcode = 'MCPV1';
  end if;
  v_request := payload ->> 'request_id';
  v_body := payload - 'request_id';
  v_hash := encode(sha256(convert_to(jsonb_strip_nulls(v_body)::text, 'UTF8')), 'hex');

  -- One log at a time per runner, so neither two calls with one request_id nor
  -- two with different ones can both pass the checks below.
  perform pg_advisory_xact_lock(hashtextextended('mcp_log_gym_workout:' || v_uid, 0));
  select q.payload_hash, q.workout_id into v_first_hash, v_id
    from private.mcp_gym_workout_requests q
   where q.user_id = v_uid and q.request_id = v_request;
  if found then
    if v_first_hash <> v_hash then
      raise exception 'this request_id already logged a different workout; send a new request_id for a new workout'
        using errcode = 'MCPV1';
    end if;
    if v_id is null then
      raise exception 'the workout this request_id logged has since been removed; send a new request_id to log it again'
        using errcode = 'MCPV1';
    end if;
    return query select g.id, g.started_at, g.set_count, g.volume_kg, true
      from public.gym_workouts g where g.id = v_id;
    return;
  end if;

  perform private.mcp_gym_known_fields(v_body, 'workout',
    array['started_at', 'duration_s', 'unit', 'routine_id', 'exercises']);

  v_started := private.mcp_gym_started_at(v_body -> 'started_at');
  v_duration := private.mcp_gym_number(v_body -> 'duration_s', 'workout', 'duration_s', 1, c_max_workout_s, true);
  if v_duration is null then
    raise exception 'workout: duration_s is required, the length of the whole workout in seconds' using errcode = 'MCPV1';
  end if;
  perform private.mcp_gym_check_time(v_started, v_duration);

  if v_body ? 'routine_id' and jsonb_typeof(v_body -> 'routine_id') <> 'null' then
    if jsonb_typeof(v_body -> 'routine_id') <> 'string'
       or (v_body ->> 'routine_id') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
      raise exception 'workout: routine_id is not a routine id; take it from list_gym_routines' using errcode = 'MCPV1';
    end if;
    select r.id, r.title into v_routine, v_title
      from public.gym_routines r
     where r.id = (v_body ->> 'routine_id')::uuid and r.author_id = v_uid and r.club_id is null;
    if not found then
      raise exception 'workout: the runner has no gym routine with that routine_id; take it from list_gym_routines, or leave it out'
        using errcode = 'MCPV1';
    end if;
  end if;

  v_sets := private.mcp_gym_payload_sets(v_body -> 'exercises', v_body -> 'unit');

  select * into v_clash from private.clashing_gym_workout(v_uid, v_started, v_duration);
  if found then
    if v_clash.in_progress then
      raise exception 'a gym session the runner has not finished is already in Threkir at that time; they can finish or discard it there'
        using errcode = 'MCPV1';
    end if;
    raise exception 'a workout is already logged at that time (workout_id %), so this looks like the same one. If it really is a second workout, the runner can add it in Threkir.',
      v_clash.id using errcode = 'MCPV1';
  end if;

  select c.allowed, c.retry_after_seconds into v_allowed, v_retry
    from public.check_rate_limit(v_uid, 'mcp_gym_workout_create_day', c_logs_a_day, 86400) c;
  if not v_allowed then
    v_retry := greatest(coalesce(v_retry, 0), 60);
    raise exception 'Connected apps can log at most % gym workouts a day; try again in %.',
      c_logs_a_day,
      case when v_retry >= 3600 then ceil(v_retry / 3600.0)::integer || ' hour(s)'
           else ceil(v_retry / 60.0)::integer || ' minute(s)' end
      using errcode = 'MCPL1';
  end if;

  insert into public.gym_workouts (user_id, title, started_at, duration_s, is_public, metadata, last_modified_at)
  values (v_uid, v_title, v_started, v_duration, false,
          case when v_routine is null then '{}'::jsonb else jsonb_build_object('routine_id', v_routine) end, now())
  returning gym_workouts.id into v_id;

  perform private.insert_gym_sets(v_id, v_uid, v_sets);

  delete from private.mcp_gym_workout_requests q
   where q.user_id = v_uid and q.workout_id is null and q.created_at < now() - interval '30 days';
  insert into private.mcp_gym_workout_requests (user_id, request_id, payload_hash, workout_id, content_hash)
  values (v_uid, v_request, v_hash, v_id, private.gym_workout_content_hash(v_id));

  return query select g.id, g.started_at, g.set_count, g.volume_kg, false
    from public.gym_workouts g where g.id = v_id;
end;
$$;

-- ─────────────────────────── Asking ───────────────────────────

create or replace function private.mcp_own_data_write_gate()
returns uuid
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
begin
  if v_uid is null or private.request_client_id() is null or not private.mcp_session_live() then
    raise exception 'Access to Threkir was revoked or has expired; reconnect the connector.'
      using errcode = 'MCPF1';
  end if;
  if not private.mcp_own_data_write_enabled() then
    raise exception 'Asking to change what the runner entered is not switched on for connected apps.'
      using errcode = 'MCPF1';
  end if;
  perform private.mcp_require_page('own_data_write');
  return v_uid;
end;
$$;

revoke execute on function private.mcp_own_data_write_gate() from public, anon, authenticated;

-- What the app is told: which fields, never what they hold. The app may not be
-- allowed to read a title or note that mentions heart rate.
create or replace function private.change_request_reply(p_id uuid, p_repeated boolean)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select jsonb_build_object(
           'change_id', c.id,
           'workout_id', c.item_id,
           'started_at', c.item_date,
           'action', c.action,
           'fields', case when c.action = 'edit' then (select coalesce(jsonb_agg(k order by k), '[]') from jsonb_object_keys(c.before) k) end,
           'status', case when c.status = 'waiting' and private.change_request_expires_at(c) <= now() then 'expired' else c.status end,
           'expires_at', private.change_request_expires_at(c),
           'repeated', p_repeated)
    from public.change_requests c
   where c.id = p_id;
$$;

revoke execute on function private.change_request_reply(uuid, boolean) from public, anon, authenticated;

-- The id of the request this app already made with this request_id, or null.
-- Takes the runner's lock, so call it before reading the item.
create or replace function private.find_change_request(p_user_id uuid, p_request_id text, p_hash text)
returns uuid
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_id uuid;
  v_hash text;
begin
  if p_request_id is null or p_request_id !~ '^[A-Za-z0-9_-]{8,64}$' then
    raise exception 'request_id is required, 8 to 64 letters, digits, - or _, such as a UUID: a new one for every request, and the same one only to retry a call whose reply was lost'
      using errcode = 'MCPV1';
  end if;
  perform private.lock_change_requests(p_user_id);
  select c.id, c.payload_hash into v_id, v_hash
    from public.change_requests c
   where c.user_id = p_user_id and c.client_id = private.request_client_id() and c.request_id = p_request_id;
  if v_hash <> p_hash then
    raise exception 'this request_id was already used for a different request; send a new one' using errcode = 'MCPV1';
  end if;
  return v_id;
end;
$$;

revoke execute on function private.find_change_request(uuid, text, text) from public, anon, authenticated;

-- The runner's own workout as a connected app may know it, locked: not a
-- follow-along session, and not one they are still in.
create or replace function private.gym_workout_to_change(p_user_id uuid, p_id uuid)
returns public.gym_workouts
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_workout public.gym_workouts;
begin
  select g.* into v_workout
    from public.gym_workouts g
   where g.id = p_id and g.user_id = p_user_id and not (g.metadata ? 'session_plan_id')
     for update;
  if not found then
    raise exception 'The runner has no gym workout of their own with that id; take it from list_gym_workouts.' using errcode = 'MCPN1';
  end if;
  if v_workout.metadata ? 'gym_session_draft' then
    raise exception 'The runner has not finished that workout yet; they can finish or discard it in Threkir.' using errcode = 'MCPV1';
  end if;
  return v_workout;
end;
$$;

revoke execute on function private.gym_workout_to_change(uuid, uuid) from public, anon, authenticated;

-- Stores the request, in place of one this app still has waiting for the same
-- item, and answers it. A refusal here undoes the replacement and spends nothing.
create or replace function private.store_change_request(p_request public.change_requests)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  c_edits_a_day constant integer := 50;
  c_deletes_a_day constant integer := 20;
  c_max_waiting constant integer := 5;
  v_id uuid;
  v_max integer := case p_request.action when 'edit' then c_edits_a_day else c_deletes_a_day end;
  v_allowed boolean;
  v_retry integer;
begin
  delete from public.change_requests c
   where c.user_id = p_request.user_id and c.client_id = private.request_client_id()
     and c.item_kind = p_request.item_kind and c.item_id = p_request.item_id and c.status = 'waiting';
  if (select count(*) from public.change_requests c
       where c.user_id = p_request.user_id and c.status = 'waiting'
         and c.created_at > now() - private.change_request_answer_window()) >= c_max_waiting then
    raise exception 'The runner already has % changes from connected apps waiting for their answer, the most there can be. They can answer them in Threkir, under Waiting for you.',
      c_max_waiting using errcode = 'MCPL1';
  end if;

  if p_request.action = 'edit' then
    select c.allowed, c.retry_after_seconds into v_allowed, v_retry
      from public.check_rate_limit(p_request.user_id, 'mcp_own_edit_request_day', c_edits_a_day, 86400) c;
  else
    select c.allowed, c.retry_after_seconds into v_allowed, v_retry
      from public.check_rate_limit(p_request.user_id, 'mcp_own_delete_request_day', c_deletes_a_day, 86400) c;
  end if;
  if not v_allowed then
    v_retry := greatest(coalesce(v_retry, 0), 60);
    raise exception 'Connected apps can ask for at most % % a day; try again in %.',
      v_max, case p_request.action when 'edit' then 'edits' else 'deletes' end,
      case when v_retry >= 3600 then ceil(v_retry / 3600.0)::integer || ' hour(s)'
           else ceil(v_retry / 60.0)::integer || ' minute(s)' end
      using errcode = 'MCPL1';
  end if;

  insert into public.change_requests (
    user_id, client_id, request_id, payload_hash, item_kind, item_id, item_name, item_date, action, before, after, fingerprint)
  values (
    p_request.user_id, private.request_client_id(), p_request.request_id, p_request.payload_hash, p_request.item_kind,
    p_request.item_id, p_request.item_name, p_request.item_date, p_request.action, p_request.before, p_request.after,
    p_request.fingerprint)
  returning id into v_id;
  return private.change_request_reply(v_id, false);
end;
$$;

revoke execute on function private.store_change_request(public.change_requests) from public, anon, authenticated;

-- payload: { request_id, workout_id, title?, notes?, started_at?, duration_s?,
--            exercises? and unit: every set the workout is to have, as in
--            mcp_log_gym_workout }
-- A field left out stays as it is. title and notes may be null, which clears them.
create or replace function public.mcp_request_gym_workout_edit(payload jsonb)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  c_max_workout_s constant integer := 86400;
  v_uid uuid := private.mcp_own_data_write_gate();
  v_request public.change_requests;
  v_workout public.gym_workouts;
  v_id uuid;
  v_field text;
  v_text text;
  v_old jsonb;
  v_new jsonb := '{}'::jsonb;
  v_started timestamptz;
  v_duration integer;
  v_clash record;
begin
  perform private.mcp_require_level('edit');
  if payload is null or jsonb_typeof(payload) <> 'object' then
    raise exception 'change: the change must be an object' using errcode = 'MCPV1';
  end if;
  perform private.mcp_gym_known_fields(payload, 'change',
    array['request_id', 'workout_id', 'title', 'notes', 'started_at', 'duration_s', 'unit', 'exercises']);
  if jsonb_typeof(payload -> 'workout_id') is distinct from 'string'
     or (payload ->> 'workout_id') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
    raise exception 'change: workout_id is not a workout id; take it from list_gym_workouts' using errcode = 'MCPV1';
  end if;
  v_request.request_id := payload ->> 'request_id';
  v_request.payload_hash := encode(sha256(convert_to('edit' || (payload - 'request_id')::text, 'UTF8')), 'hex');
  v_id := private.find_change_request(v_uid, v_request.request_id, v_request.payload_hash);
  if v_id is not null then
    return private.change_request_reply(v_id, true);
  end if;
  v_workout := private.gym_workout_to_change(v_uid, (payload ->> 'workout_id')::uuid);

  foreach v_field in array array['title', 'notes'] loop
    if payload ? v_field then
      v_text := private.mcp_plan_text(payload -> v_field, 'change', v_field, case v_field when 'title' then 120 else 1000 end);
      if private.mcp_mentions_heart_rate(v_text) then
        raise exception 'change: a connected app cannot write heart rate into the %; leave it out', v_field using errcode = 'MCPV1';
      end if;
      v_new := v_new || jsonb_build_object(v_field, v_text);
    end if;
  end loop;

  v_started := v_workout.started_at;
  v_duration := v_workout.duration_s;
  if payload ? 'started_at' then
    v_started := private.mcp_gym_started_at(payload -> 'started_at');
    v_new := v_new || jsonb_build_object('started_at', v_started);
  end if;
  if payload ? 'duration_s' then
    v_duration := private.mcp_gym_number(payload -> 'duration_s', 'change', 'duration_s', 1, c_max_workout_s, true);
    if v_duration is null then
      raise exception 'change: duration_s cannot be cleared; leave it out to keep it' using errcode = 'MCPV1';
    end if;
    v_new := v_new || jsonb_build_object('duration_s', v_duration);
  end if;
  if payload ? 'exercises' then
    v_new := v_new || jsonb_build_object('sets', private.mcp_gym_payload_sets(payload -> 'exercises', payload -> 'unit'));
  end if;

  v_old := jsonb_build_object(
    'title', v_workout.title, 'notes', v_workout.notes, 'started_at', v_workout.started_at,
    'duration_s', v_workout.duration_s, 'sets', private.gym_workout_sets(v_workout.id));
  select coalesce(jsonb_object_agg(n.key, v_old -> n.key), '{}'), coalesce(jsonb_object_agg(n.key, n.value), '{}')
    into v_request.before, v_request.after
    from jsonb_each(v_new) n
   where n.value is distinct from v_old -> n.key;
  if v_request.after = '{}'::jsonb then
    raise exception 'change: nothing would change; the workout already has these values' using errcode = 'MCPV1';
  end if;

  if v_request.after ?| array['started_at', 'duration_s'] then
    perform private.mcp_gym_check_time(v_started, v_duration);
    select * into v_clash from private.clashing_gym_workout(v_uid, v_started, coalesce(v_duration, 0), v_workout.id);
    if found then
      raise exception 'change: another workout is already logged at that time (workout_id %)', v_clash.id using errcode = 'MCPV1';
    end if;
  end if;

  v_request.user_id := v_uid;
  v_request.item_kind := 'gym_workout';
  v_request.item_id := v_workout.id;
  v_request.item_name := v_workout.title;
  v_request.item_date := v_workout.started_at;
  v_request.action := 'edit';
  v_request.fingerprint := private.gym_workout_content_hash(v_workout.id);
  return private.store_change_request(v_request);
end;
$$;

create or replace function public.mcp_request_gym_workout_delete(p_workout_id uuid, p_request_id text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.mcp_own_data_write_gate();
  v_request public.change_requests;
  v_workout public.gym_workouts;
  v_id uuid;
begin
  perform private.mcp_require_level('edit');
  v_request.request_id := p_request_id;
  v_request.payload_hash := encode(sha256(convert_to('delete' || coalesce(p_workout_id::text, ''), 'UTF8')), 'hex');
  v_id := private.find_change_request(v_uid, v_request.request_id, v_request.payload_hash);
  if v_id is not null then
    return private.change_request_reply(v_id, true);
  end if;
  if not private.recently_deleted_enabled() then
    raise exception 'Recently deleted is not switched on for this runner, so a delete could not be undone and a connected app cannot ask for one. The runner can delete the workout in Threkir.'
      using errcode = 'MCPF1';
  end if;
  v_workout := private.gym_workout_to_change(v_uid, p_workout_id);

  v_request.user_id := v_uid;
  v_request.item_kind := 'gym_workout';
  v_request.item_id := v_workout.id;
  v_request.item_name := v_workout.title;
  v_request.item_date := v_workout.started_at;
  v_request.action := 'delete';
  v_request.before := jsonb_build_object(
    'title', v_workout.title, 'started_at', v_workout.started_at, 'duration_s', v_workout.duration_s,
    'exercise_count', (select count(distinct s.exercise_key) from public.gym_sets s where s.workout_id = v_workout.id),
    'set_count', v_workout.set_count);
  v_request.fingerprint := private.gym_workout_content_hash(v_workout.id);
  return private.store_change_request(v_request);
end;
$$;

-- This app's own requests still waiting, newest first. Another app's stay between
-- that app and the runner.
create or replace function public.mcp_waiting_changes()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.mcp_own_data_write_gate();
begin
  perform private.mcp_require_level('add');
  return coalesce((
    select jsonb_agg(private.change_request_reply(c.id, false) - 'repeated' order by c.created_at desc, c.id)
      from public.change_requests c
     where c.user_id = v_uid and c.client_id = private.request_client_id() and c.status = 'waiting'
       and private.change_request_expires_at(c) > now()), '[]'::jsonb);
end;
$$;

revoke execute on function public.mcp_request_gym_workout_edit(jsonb) from public, anon, authenticated;
revoke execute on function public.mcp_request_gym_workout_delete(uuid, text) from public, anon, authenticated;
revoke execute on function public.mcp_waiting_changes() from public, anon, authenticated;
grant execute on function public.mcp_request_gym_workout_edit(jsonb) to mcp_connector, service_role;
grant execute on function public.mcp_request_gym_workout_delete(uuid, text) to mcp_connector, service_role;
grant execute on function public.mcp_waiting_changes() to mcp_connector, service_role;

-- ─────────────────────────── The runner's answer ───────────────────────────

create or replace function private.change_request_caller(p_function text)
returns uuid
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
begin
  if v_uid is null or private.request_client_id() is not null then
    raise exception '%: only the runner''s own session may do this', p_function using errcode = '42501';
  end if;
  if not private.mcp_own_data_write_enabled() then
    raise exception '%: changes asked for by connected apps are not switched on', p_function
      using errcode = 'feature_not_supported';
  end if;
  return v_uid;
end;
$$;

revoke execute on function private.change_request_caller(text) from public, anon, authenticated;

create or replace function private.connected_app_name(p_user_id uuid, p_client_id text)
returns text
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if exists (select 1 from auth.oauth_consents g
              where g.user_id = p_user_id and g.client_id::text = p_client_id and g.revoked_at is null) then
    return private.oauth_client_name(p_client_id);
  end if;
  return null;
exception when undefined_table or undefined_column then
  return null;
end;
$$;

revoke execute on function private.connected_app_name(uuid, text) from public, anon, authenticated;

-- Whether the app may still have what it asked for: connected, and at 'edit'.
create or replace function private.change_request_app_may(p_client_id text)
returns boolean
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  return exists (select 1 from private.connector_grants() g
                  where g.client_id::text = p_client_id and g.level = 'edit');
exception when undefined_table or undefined_column then
  return false;
end;
$$;

revoke execute on function private.change_request_app_may(text) from public, anon, authenticated, service_role;

-- ─────────────────────────── What differs between kinds of item ───────────────────────────

create or replace function private.lock_change_item(p_request public.change_requests)
returns void
language plpgsql
volatile
security definer
set search_path = ''
as $$
begin
  if p_request.item_kind = 'gym_workout' then
    perform 1 from public.gym_workouts g
      where g.id = p_request.item_id and g.user_id = p_request.user_id for update;
  end if;
end;
$$;

-- What the item holds now, as one value to compare. Null when it is gone.
create or replace function private.change_item_fingerprint(p_request public.change_requests)
returns text
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  return case p_request.item_kind when 'gym_workout' then private.gym_workout_content_hash(p_request.item_id) end;
end;
$$;

-- Makes the edit and answers what it replaced, for the undo. Null, with nothing
-- done, when the item was free to change but the rest of the log is not.
create or replace function private.apply_change_edit(p_request public.change_requests)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
begin
  return case p_request.item_kind when 'gym_workout' then private.apply_gym_workout_edit(p_request) end;
end;
$$;

-- False, with nothing done, for the same reason.
create or replace function private.undo_change_edit(p_request public.change_requests)
returns boolean
language plpgsql
volatile
security definer
set search_path = ''
as $$
begin
  return case p_request.item_kind when 'gym_workout' then private.undo_gym_workout_edit(p_request) end;
end;
$$;

create or replace function private.apply_gym_workout_edit(p_request public.change_requests)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_workout public.gym_workouts;
  v_original jsonb;
begin
  select g.* into v_workout from public.gym_workouts g where g.id = p_request.item_id;
  v_original := jsonb_build_object(
    'title', v_workout.title, 'notes', v_workout.notes, 'started_at', v_workout.started_at,
    'duration_s', v_workout.duration_s);
  if p_request.after ?| array['started_at', 'duration_s'] then
    if exists (select 1 from private.clashing_gym_workout(
                 p_request.user_id,
                 coalesce((p_request.after ->> 'started_at')::timestamptz, v_workout.started_at),
                 coalesce((p_request.after ->> 'duration_s')::integer, v_workout.duration_s, 0),
                 v_workout.id)) then
      return null;
    end if;
    -- An overlap the runner had already is theirs, and the undo may put it back.
    v_original := v_original || jsonb_build_object('overlapped', exists (
      select 1 from private.clashing_gym_workout(
        p_request.user_id, v_workout.started_at, coalesce(v_workout.duration_s, 0), v_workout.id)));
  end if;
  if p_request.after ? 'sets' then
    v_original := v_original || jsonb_build_object('gym_sets', (
      select coalesce(jsonb_agg(to_jsonb(s) order by s.set_index, s.id), '[]')
        from public.gym_sets s where s.workout_id = v_workout.id));
  end if;

  perform private.write_gym_workout_fields(v_workout.id, p_request.after);
  if p_request.after ? 'sets' then
    delete from public.gym_sets s where s.workout_id = v_workout.id;
    perform private.insert_gym_sets(v_workout.id, p_request.user_id, p_request.after -> 'sets', v_original -> 'gym_sets');
  end if;
  return v_original;
end;
$$;

create or replace function private.undo_gym_workout_edit(p_request public.change_requests)
returns boolean
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_original jsonb := p_request.original;
begin
  if (v_original -> 'overlapped') = 'false'::jsonb
     and exists (select 1 from private.clashing_gym_workout(
                   p_request.user_id, (v_original ->> 'started_at')::timestamptz,
                   coalesce((v_original ->> 'duration_s')::integer, 0), p_request.item_id)) then
    return false;
  end if;
  perform private.write_gym_workout_fields(p_request.item_id, v_original);
  if v_original ? 'gym_sets' then
    delete from public.gym_sets s where s.workout_id = p_request.item_id;
    -- As restore_deleted_item: a catalogue entry deleted since leaves the name.
    perform private.insert_saved_rows('gym_sets', (
      select jsonb_agg(case
               when exists (select 1 from public.exercises e where e.id = (r.value ->> 'exercise_id')::uuid) then r.value
               else r.value || '{"exercise_id":null}'
             end order by r.ordinality)
        from jsonb_array_elements(v_original -> 'gym_sets') with ordinality r));
  end if;
  return true;
end;
$$;

revoke execute on function private.lock_change_item(public.change_requests) from public, anon, authenticated, service_role;
revoke execute on function private.change_item_fingerprint(public.change_requests) from public, anon, authenticated, service_role;
revoke execute on function private.apply_change_edit(public.change_requests) from public, anon, authenticated, service_role;
revoke execute on function private.undo_change_edit(public.change_requests) from public, anon, authenticated, service_role;
revoke execute on function private.apply_gym_workout_edit(public.change_requests) from public, anon, authenticated, service_role;
revoke execute on function private.undo_gym_workout_edit(public.change_requests) from public, anon, authenticated, service_role;

-- ─────────────────────────── List, answer, undo ───────────────────────────

-- An applied edit is listed only while its undo would still work, a delete only
-- while Recently deleted is on, which both its answer and its undo need, and a
-- waiting request only while the app may still have it.
create or replace function public.list_change_requests()
returns table (
  id uuid,
  app_name text,
  item_kind text,
  item_id uuid,
  item_name text,
  item_date timestamptz,
  action text,
  before jsonb,
  after jsonb,
  status text,
  created_at timestamptz,
  expires_at timestamptz
)
language plpgsql
stable
security definer
set search_path = ''
as $$
#variable_conflict use_column
declare
  v_uid uuid := private.change_request_caller('list_change_requests');
  v_trash boolean := private.recently_deleted_enabled();
begin
  return query
  select c.id, private.connected_app_name(v_uid, c.client_id), c.item_kind, c.item_id, c.item_name, c.item_date,
         c.action, c.before, c.after, c.status, c.created_at, private.change_request_expires_at(c)
    from public.change_requests c
   where c.user_id = v_uid
     and c.status in ('waiting', 'applied')
     and private.change_request_expires_at(c) > now()
     and (c.status = 'applied' or private.change_request_app_may(c.client_id))
     and case when c.action = 'delete' then v_trash
              when c.status = 'applied' then c.applied_fingerprint = private.change_item_fingerprint(c)
              else true end
   order by c.created_at desc, c.id
   limit 100;
end;
$$;

-- 'applied'    done
-- 'refused'    the runner said no
-- 'stale'      the item changed since the app asked, or another workout is now
--              logged at the time it asked for; nothing done, and the request
--              is closed
-- 'expired'    asked more than 24 hours ago
-- 'not_found'  not the caller's, answered already, its item is gone, or the app
--              may no longer change anything
create or replace function public.answer_change_request(p_id uuid, p_approve boolean)
returns text
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.change_request_caller('answer_change_request');
  v_request public.change_requests;
  v_original jsonb;
begin
  if p_approve is null then
    raise exception 'answer_change_request: say yes or no' using errcode = 'invalid_parameter_value';
  end if;
  -- mcp_log_gym_workout's own lock, taken first as it takes it, so an app cannot
  -- log a workout between the check for an overlap and the change.
  perform pg_advisory_xact_lock(hashtextextended('mcp_log_gym_workout:' || v_uid, 0));
  perform private.lock_change_requests(v_uid);
  select c.* into v_request from public.change_requests c where c.id = p_id and c.user_id = v_uid;
  perform private.lock_change_item(v_request);
  select c.* into v_request
    from public.change_requests c
   where c.id = p_id and c.user_id = v_uid and c.status = 'waiting'
     for update;
  if not found then
    return 'not_found';
  end if;
  if private.change_request_expires_at(v_request) <= now() then
    return 'expired';
  end if;
  if not p_approve then
    perform private.close_change_request(p_id, 'refused');
    return 'refused';
  end if;
  if not private.change_request_app_may(v_request.client_id) then
    perform private.close_change_request(p_id, 'refused');
    return 'not_found';
  end if;
  if v_request.fingerprint is distinct from private.change_item_fingerprint(v_request) then
    perform private.close_change_request(p_id, 'stale');
    return 'stale';
  end if;

  if v_request.action = 'delete' then
    perform private.require_recently_deleted();
    -- First, because the workout's deletion drops the requests still waiting on it.
    update public.change_requests c set status = 'applied', answered_at = now() where c.id = p_id;
    if private.put_in_trash(v_uid, v_request.item_kind, v_request.item_id) is null then
      raise exception 'answer_change_request: % was not put in the trash', v_request.item_id;
    end if;
    return 'applied';
  end if;

  v_original := private.apply_change_edit(v_request);
  if v_original is null then
    perform private.close_change_request(p_id, 'stale');
    return 'stale';
  end if;
  update public.change_requests c
     set status = 'applied', answered_at = now(), original = v_original,
         applied_fingerprint = private.change_item_fingerprint(v_request)
   where c.id = p_id;
  return 'applied';
end;
$$;

-- last_modified_at moves on, as the app's own save moves it, so that a phone
-- holding the older copy takes this one.
create or replace function private.write_gym_workout_fields(p_id uuid, p_values jsonb)
returns void
language sql
volatile
security definer
set search_path = ''
as $$
  update public.gym_workouts g
     set title = case when p_values ? 'title' then p_values ->> 'title' else g.title end,
         notes = case when p_values ? 'notes' then p_values ->> 'notes' else g.notes end,
         started_at = case when p_values ? 'started_at' then (p_values ->> 'started_at')::timestamptz else g.started_at end,
         duration_s = case when p_values ? 'duration_s' then (p_values ->> 'duration_s')::integer else g.duration_s end,
         last_modified_at = greatest(now(), g.last_modified_at + interval '1 microsecond')
   where g.id = p_id;
$$;

revoke execute on function private.write_gym_workout_fields(uuid, jsonb) from public, anon, authenticated;

-- 'undone'     the item is as it was
-- 'stale'      it changed since, or something stands where it was; nothing done.
--              After the first the request is closed; the second can be tried
--              again once the runner has moved what is in the way
-- 'expired'    past the 28 days
-- 'not_found'  not the caller's, not applied, undone already, or its item is gone
create or replace function public.undo_change_request(p_id uuid)
returns text
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.change_request_caller('undo_change_request');
  v_request public.change_requests;
begin
  -- mcp_log_gym_workout's own lock, taken first as it takes it, so an app cannot
  -- log a workout between the check for an overlap and the change.
  perform pg_advisory_xact_lock(hashtextextended('mcp_log_gym_workout:' || v_uid, 0));
  perform private.lock_change_requests(v_uid);
  select c.* into v_request from public.change_requests c where c.id = p_id and c.user_id = v_uid;
  perform private.lock_change_item(v_request);
  select c.* into v_request
    from public.change_requests c
   where c.id = p_id and c.user_id = v_uid and c.status = 'applied';
  if not found then
    return 'not_found';
  end if;
  if private.change_request_expires_at(v_request) <= now() then
    return 'expired';
  end if;

  -- The restore drops the request itself, through the trigger below.
  if v_request.action = 'delete' then
    return case public.restore_deleted_item(v_request.item_kind, v_request.item_id)
             when 'conflict' then 'stale'
             when 'not_found' then 'not_found'
             else 'undone' end;
  end if;

  if v_request.applied_fingerprint is distinct from private.change_item_fingerprint(v_request) then
    perform private.close_change_request(p_id, 'stale');
    return 'stale';
  end if;
  if not private.undo_change_edit(v_request) then
    return 'stale';
  end if;
  perform private.close_change_request(p_id, 'undone');
  return 'undone';
end;
$$;

revoke execute on function public.list_change_requests() from public, anon;
revoke execute on function public.answer_change_request(uuid, boolean) from public, anon;
revoke execute on function public.undo_change_request(uuid) from public, anon;
grant execute on function public.list_change_requests() to authenticated;
grant execute on function public.answer_change_request(uuid, boolean) to authenticated;
grant execute on function public.undo_change_request(uuid) to authenticated;

-- ─────────────────────────── When the stored values go ───────────────────────────

-- On gym_workouts: the item is deleted, in the app or into the trash, so what
-- an app asked about it and what an edit replaced go too. The one kept is the
-- delete being applied. On deleted_items: the item was restored, deleted for
-- good or purged, so that one goes as well.
create or replace function private.drop_change_requests()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if tg_table_name = 'deleted_items' then
    delete from public.change_requests c
     where c.item_id = old.item_id and c.user_id = old.user_id and c.item_kind = old.item_kind;
  else
    delete from public.change_requests c
     where c.item_id = old.id and c.item_kind = 'gym_workout'
       and not (c.action = 'delete' and c.status = 'applied');
  end if;
  return null;
end;
$$;

revoke execute on function private.drop_change_requests() from public, anon, authenticated;

create trigger gym_workouts_drop_change_requests
  after delete on public.gym_workouts
  for each row execute function private.drop_change_requests();
create trigger deleted_items_drop_change_requests
  after delete on public.deleted_items
  for each row execute function private.drop_change_requests();

-- Removing an app deletes its level (private.oauth_consent_app_connected), so
-- this covers both that and the runner lowering it. What was applied keeps its
-- undo.
create or replace function private.close_change_requests_below_edit()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_row private.connector_app_levels := coalesce(new, old);
begin
  if tg_op = 'DELETE' or v_row.level <> 'edit' then
    -- Not close_change_request(): an approval may be committing now, and only an
    -- update that names the status looks at it again after waiting for that row.
    update public.change_requests c
       set status = 'refused', answered_at = now(), item_name = null, item_date = null,
           before = '{}'::jsonb, after = null, original = null
     where c.user_id = v_row.user_id and c.client_id = v_row.client_id::text and c.status = 'waiting';
  end if;
  return null;
end;
$$;

revoke execute on function private.close_change_requests_below_edit() from public, anon, authenticated;

create trigger connector_app_levels_close_change_requests
  after insert or update or delete on private.connector_app_levels
  for each row execute function private.close_change_requests_below_edit();

-- From 20280422110000_deleted_items.sql, plus change requests. Their values are
-- the runner's own notes and sets, which can say anything about their health, so
-- a withdrawal keeps none of them.
create or replace function private.erase_health_records(p_user_id uuid)
returns void
language plpgsql
security definer
set search_path = public, private
as $$
declare
  v_keys text[] := private.run_hr_metadata_keys();
begin
  if p_user_id is null then
    return;
  end if;
  -- The runs gate would otherwise hold what this deletes.
  perform set_config('app.health_erase', 'on', true);

  delete from private.withheld_run_hr where user_id = p_user_id;

  update public.runs
     set metadata = metadata - v_keys,
         hr_series_url = null
   where user_id = p_user_id
     and (metadata ?| v_keys or hr_series_url is not null);

  delete from public.food_log where user_id = p_user_id;

  perform private.erase_deleted_items_health(p_user_id);
  delete from public.change_requests c where c.user_id = p_user_id;

  update public.live_run_pings
     set bpm = null
   where user_id = p_user_id and bpm is not null;

  update public.race_pings
     set bpm = null
   where user_id = p_user_id and bpm is not null;

  insert into public.jobs (kind, payload)
  values ('health_hr_erase', jsonb_build_object('user_id', p_user_id));

  perform set_config('app.health_erase', '', true);
end;
$$;

revoke execute on function private.erase_health_records(uuid) from public, anon, authenticated;
grant execute on function private.erase_health_records(uuid) to service_role;

create or replace function private.purge_change_requests()
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_count integer;
begin
  delete from public.change_requests c
   where c.status not in ('waiting', 'applied')
      or private.change_request_expires_at(c) <= now();
  get diagnostics v_count = row_count;
  return v_count;
end;
$$;

revoke execute on function private.purge_change_requests() from public, anon, authenticated, service_role;

select cron.schedule(
  'purge-change-requests',
  '2 5 * * *',
  $$select private.purge_change_requests()$$
);

-- From 20280422110000_deleted_items.sql, plus change requests, which are never
-- kept longer than the trash.
create or replace function private.deleted_items_overdue_summary()
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select jsonb_build_object(
    'overdue_count', count(*),
    'oldest_age_s', coalesce(extract(epoch from now() - min(k.since))::bigint, 0))
    from (select d.deleted_at as since from public.deleted_items d
          union all
          select c.created_at from public.change_requests c) k
   where k.since < now() - interval '29 days';
$$;

revoke execute on function private.deleted_items_overdue_summary() from public, anon, authenticated, service_role;
