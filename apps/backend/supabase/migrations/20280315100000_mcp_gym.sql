-- The Claude connector reads the runner's gym log and gym routines, and
-- creates and deletes gym routines (issue #1672 B3, C6, L3; decisions § 3118).
--
-- Reads. Two SECURITY DEFINER functions answer only auth.uid()'s own rows while
-- the grant's session lives; the role keeps no grant on any gym table, so a
-- direct PostgREST read returns nothing.
--
--   * public.mcp_gym_workouts: logged gym workouts with every set (exercise,
--     set type, reps, load in kg, RPE, duration). Follow-along sessions
--     (metadata.session_plan_id) are left out, because list_workout_sessions
--     reads them with their own rules, and so are guided sessions still in
--     flight (metadata.gym_session_draft). metadata is never returned: it holds
--     the follow-along check-in score, which is health data behind consent.
--     Nothing else here is: gym_workouts and gym_sets hold no heart rate
--     (20271227100003 refuses one in metadata), and the AI Coach already sends
--     gym summaries without health-data consent (sub-processors.md). A title
--     or note that mentions heart rate is withheld whole, as the plan reads do
--     (20280301100000), flagged so Claude can say a note is there.
--   * public.mcp_gym_routines: the runner's own personal routines (no club
--     owner) with exercises and planned sets, and whether Claude made each one.
--
-- Writes. Behind their own flag, `mcp_gym_write`, which no migration turns
-- on: seed.sql opens it for local stacks and CI, prod_config.json keeps it off.
--
--   * public.mcp_create_gym_routine(payload): one routine with its exercises
--     and sets. Loads go in their own fields, in the unit the payload names
--     ('kg' or 'lb'), stored in kg as every client stores them (settings.md,
--     weight_unit). An exercise name or note that carries a load ("Squat
--     60 kg") is refused, so a weight never ends up as text the runner cannot
--     log against (L3). request_id is required here as well as in the tool's
--     schema; a repeat returns the first routine and spends nothing, the same
--     id with other content is refused. 30 creates a UTC day on the shared
--     rate_limits counter (mcp_gym_routine_create_day) and 200 personal
--     routines in all, the session plan writes' shape (20280220110000).
--   * public.mcp_delete_gym_routine(id): the undo. Only a routine Claude made
--     (its request row names it), still as Claude made it, still personal,
--     not shared in the public library and not followed by a club class. Logged workouts keep their
--     sets; their metadata.routine_id dangles harmlessly, as after a delete
--     in the app (gym_programming.md).
--
-- create_session_plan's lifting refusal now names create_gym_routine.
--
-- Errors carry the session plan writes' SQLSTATEs: MCPV1 invalid payload,
-- MCPN1 no such routine Claude made, MCPF1 writes off or session gone, MCPP1
-- protected (public, followed by a class or edited since), MCPL1 a create limit.
--
-- Lock: one new private table, functions and grants; no existing table is
-- altered (docs/backend/migration_locks.md).

-- ─────────────────────────── Reads ───────────────────────────

create or replace function public.mcp_gym_workouts(
  p_from timestamptz,
  p_to timestamptz,
  p_limit integer default 20
)
returns table (
  id uuid,
  started_at timestamptz,
  title text,
  title_withheld boolean,
  notes text,
  notes_withheld boolean,
  duration_s integer,
  set_count integer,
  volume_kg double precision,
  from_routine_id uuid,
  sets jsonb
)
language sql
stable
security definer
set search_path = ''
as $$
  select g.id, g.started_at,
         case when not private.mcp_mentions_heart_rate(g.title) then nullif(btrim(g.title), '') end,
         private.mcp_mentions_heart_rate(g.title),
         case when not private.mcp_mentions_heart_rate(g.notes) then nullif(btrim(g.notes), '') end,
         private.mcp_mentions_heart_rate(g.notes),
         g.duration_s::integer, g.set_count::integer, g.volume_kg::double precision,
         case when g.metadata ->> 'routine_id' ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
              then (g.metadata ->> 'routine_id')::uuid end,
         coalesce((
           select jsonb_agg(jsonb_build_object(
                    'exercise', s.exercise_name,
                    'set_type', s.set_type,
                    'reps', s.reps,
                    'weight_kg', s.weight_kg,
                    'rpe', s.rpe,
                    'duration_s', s.duration_s) order by s.set_index, s.id)
             from public.gym_sets s
            where s.workout_id = g.id
         ), '[]'::jsonb)
    from public.gym_workouts g
   where g.user_id = auth.uid()
     and private.mcp_session_live()
     and g.started_at >= p_from
     and g.started_at < p_to
     and not (g.metadata ? 'session_plan_id')
     and not (g.metadata ? 'gym_session_draft')
   order by g.started_at desc, g.id
   limit least(greatest(coalesce(p_limit, 20), 1), 50) + 1;
$$;

-- The request rows double as the record of which routines Claude made.
create table private.mcp_gym_routine_requests (
  user_id uuid not null references auth.users (id) on delete cascade,
  request_id text not null,
  payload_hash text not null,
  routine_id uuid references public.gym_routines (id) on delete set null,
  -- private.gym_routine_content_hash as created, so the delete can tell
  -- whether the runner changed the routine since.
  content_hash text not null,
  created_at timestamptz not null default now(),
  primary key (user_id, request_id)
);

create index mcp_gym_routine_requests_routine_idx
  on private.mcp_gym_routine_requests (routine_id) where routine_id is not null;

comment on table private.mcp_gym_routine_requests is
  'The request_id of each gym routine the Claude connector created, so a retry returns that routine and the delete tool knows Claude made it. Kept while the routine exists; a row whose routine is gone goes after 30 days with the user''s next create.';

revoke all on private.mcp_gym_routine_requests from public, anon, authenticated;

-- Everything a routine says, without ids or timestamps:
-- sharing it and unsharing it again is not a change, saving it with the same
-- content is not either. Nulls are dropped, so a later nullable column does
-- not read as an edit.
create or replace function private.gym_routine_content_hash(p_routine_id uuid)
returns text
language sql
stable
security definer
set search_path = ''
as $$
  select encode(sha256(convert_to(jsonb_strip_nulls(jsonb_build_object(
           'title', r.title,
           'notes', r.notes,
           'periodisation', r.periodisation,
           'exercises', (
             select jsonb_agg((to_jsonb(e) - 'id' - 'routine_id') || jsonb_build_object('sets', (
                      select jsonb_agg(to_jsonb(s) - 'id' - 'routine_exercise_id' order by s.set_index, s.id)
                        from public.gym_routine_sets s
                       where s.routine_exercise_id = e.id)) order by e.position, e.id)
               from public.gym_routine_exercises e
              where e.routine_id = r.id)))::text, 'UTF8')), 'hex')
    from public.gym_routines r
   where r.id = p_routine_id;
$$;

revoke execute on function private.gym_routine_content_hash(uuid) from public, anon, authenticated;

create or replace function public.mcp_gym_routines()
returns table (
  id uuid,
  title text,
  title_withheld boolean,
  notes text,
  notes_withheld boolean,
  exercise_count integer,
  made_by_claude boolean,
  is_public_template boolean,
  updated_at timestamptz,
  exercises jsonb
)
language sql
stable
security definer
set search_path = ''
as $$
  select r.id,
         case when not private.mcp_mentions_heart_rate(r.title) then r.title end,
         private.mcp_mentions_heart_rate(r.title),
         case when not private.mcp_mentions_heart_rate(r.notes) then nullif(btrim(r.notes), '') end,
         private.mcp_mentions_heart_rate(r.notes),
         r.exercise_count::integer,
         exists (select 1 from private.mcp_gym_routine_requests q
                  where q.user_id = r.author_id and q.routine_id = r.id),
         r.is_public_template,
         r.last_modified_at,
         coalesce((
           select jsonb_agg(jsonb_build_object(
                    'name', e.exercise_name,
                    'modality', e.modality,
                    'superset_group', e.superset_group,
                    'notes', case when not private.mcp_mentions_heart_rate(e.notes) then e.notes end,
                    'sets', coalesce((
                      select jsonb_agg(jsonb_build_object(
                               'set_type', s.set_type,
                               'reps_min', s.target_reps_min,
                               'reps_max', s.target_reps_max,
                               'weight_kg', s.target_weight_kg,
                               'percent_1rm', s.target_percent_1rm,
                               'rpe', s.target_rpe,
                               'rest_s', s.rest_s,
                               'duration_s', s.target_duration_s,
                               'distance_m', s.target_distance_m) order by s.set_index, s.id)
                        from public.gym_routine_sets s
                       where s.routine_exercise_id = e.id), '[]'::jsonb))
                  order by e.position, e.superset_order nulls first, e.id)
             from public.gym_routine_exercises e
            where e.routine_id = r.id
         ), '[]'::jsonb)
    from public.gym_routines r
   where r.author_id = auth.uid()
     and private.mcp_session_live()
     and r.club_id is null
   order by r.last_modified_at desc, r.id
   limit 101;
$$;

revoke execute on function public.mcp_gym_workouts(timestamptz, timestamptz, integer) from public, anon, authenticated;
revoke execute on function public.mcp_gym_routines() from public, anon, authenticated;
grant execute on function public.mcp_gym_workouts(timestamptz, timestamptz, integer) to mcp_connector, service_role;
grant execute on function public.mcp_gym_routines() to mcp_connector, service_role;

-- ─────────────────────────── Flag ───────────────────────────

create or replace function private.mcp_gym_write_enabled()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(
    (select f.enabled from private.feature_flags f where f.name = 'mcp_gym_write'),
    false
  );
$$;

revoke execute on function private.mcp_gym_write_enabled() from public, anon, authenticated;

-- As 20280221130000, plus gym_write.
create or replace function public.mcp_tool_flags()
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select jsonb_object_agg(n.key, coalesce(f.enabled, false))
    from (values
      ('food_log', 'mcp_food_log'),
      ('food_write', 'mcp_food_write'),
      ('plan_write', 'mcp_plan_write'),
      ('training_write', 'mcp_training_write'),
      ('gym_write', 'mcp_gym_write')
    ) as n(key, flag)
    left join private.feature_flags f on f.name = n.flag;
$$;

create or replace function private.mcp_gym_write_gate()
returns uuid
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
begin
  if v_uid is null or not private.mcp_session_live() then
    raise exception 'Access to Threkir was revoked or has expired; reconnect the connector.'
      using errcode = 'MCPF1';
  end if;
  if not private.mcp_gym_write_enabled() then
    raise exception 'Creating gym routines from Claude is not switched on.'
      using errcode = 'MCPF1';
  end if;
  return v_uid;
end;
$$;

revoke execute on function private.mcp_gym_write_gate() from public, anon, authenticated;

-- ─────────────────────────── Payload helpers ───────────────────────────

-- Optional number within [p_min, p_max], whole when p_whole; null when absent.
create or replace function private.mcp_gym_number(
  p_value jsonb, p_where text, p_field text, p_min numeric, p_max numeric, p_whole boolean
)
returns numeric
language plpgsql
immutable
set search_path = ''
as $$
declare
  v numeric;
begin
  if p_value is null or jsonb_typeof(p_value) = 'null' then
    return null;
  end if;
  if jsonb_typeof(p_value) <> 'number' then
    raise exception '%: % must be a number', p_where, p_field using errcode = 'MCPV1';
  end if;
  v := (p_value #>> '{}')::numeric;
  if (p_whole and v <> trunc(v)) or v < p_min or v > p_max then
    raise exception '%: % must be a % from % to %', p_where, p_field,
      case when p_whole then 'whole number' else 'number' end, p_min, p_max
      using errcode = 'MCPV1';
  end if;
  return v;
end;
$$;

revoke execute on function private.mcp_gym_number(jsonb, text, text, numeric, numeric, boolean) from public, anon, authenticated;

-- An unknown field is refused by name, never dropped (G9's rule for plans).
create or replace function private.mcp_gym_known_fields(p_obj jsonb, p_where text, p_allowed text[])
returns void
language plpgsql
immutable
set search_path = ''
as $$
declare
  v_unknown text[];
begin
  select array_agg(left(k, 60) order by k) into v_unknown
    from jsonb_object_keys(p_obj) k
   where not (k = any(p_allowed));
  if v_unknown is not null then
    raise exception '%: unknown field "%"; it takes only %', p_where, array_to_string(v_unknown, '", "'),
      array_to_string(p_allowed, ', ') using errcode = 'MCPV1';
  end if;
end;
$$;

revoke execute on function private.mcp_gym_known_fields(jsonb, text, text[]) from public, anon, authenticated;

-- A load written as text: "60 kg", "135lb", "80% of 1RM", "@ 70%".
create or replace function private.mcp_gym_text_has_load(p_text text)
returns boolean
language sql
immutable
set search_path = ''
as $$
  select coalesce(p_text ~* '\d\s*(kg|kgs|kilos?|lbs?|pounds?)\y|\d\s*%\s*(of\s+)?(1\s*rm|e1rm|max)\y|@\s*\d+(\.\d+)?\s*%', false);
$$;

revoke execute on function private.mcp_gym_text_has_load(text) from public, anon, authenticated;

-- ─────────────────────────── Create ───────────────────────────

-- payload: { request_id, title, notes?, unit: 'kg' | 'lb',
--            exercises: [{ name, modality?, notes?,
--                          sets: [{ set_type?, reps?, reps_max?, load?,
--                                   percent_1rm?, rpe?, rest_s?,
--                                   duration_s?, distance_m? }] }] }
create or replace function public.mcp_create_gym_routine(payload jsonb)
returns table (id uuid, repeated boolean)
language plpgsql
security definer
set search_path = ''
as $$
declare
  c_max_routines constant integer := 200;
  c_creates_a_day constant integer := 30;
  c_max_exercises constant integer := 30;
  c_max_sets constant integer := 20;
  c_lb_kg constant numeric := 0.45359237;
  v_uid uuid := private.mcp_gym_write_gate();
  v_request text;
  v_body jsonb;
  v_hash text;
  v_first_hash text;
  v_id uuid;
  v_allowed boolean;
  v_retry integer;
  v_title text;
  v_notes text;
  v_unit text;
  v_exercises jsonb;
  v_ex jsonb;
  v_set jsonb;
  v_ei integer;
  v_si integer;
  v_where text;
  v_set_where text;
  v_name text;
  v_modality text;
  v_ex_notes text;
  v_ex_id uuid;
  v_set_type text;
  v_reps integer;
  v_reps_max integer;
  v_load numeric;
  v_pct numeric;
  v_rpe numeric;
  v_rest integer;
  v_duration integer;
  v_distance numeric;
begin
  if payload is null or jsonb_typeof(payload) <> 'object' then
    raise exception 'routine: the routine must be an object' using errcode = 'MCPV1';
  end if;
  if not payload ? 'request_id' or jsonb_typeof(payload -> 'request_id') = 'null' then
    raise exception 'request_id is required: send a new UUID with every create, and the same one only to retry a create whose reply was lost'
      using errcode = 'MCPV1';
  end if;
  if jsonb_typeof(payload -> 'request_id') <> 'string'
     or (payload ->> 'request_id') !~ '^[A-Za-z0-9_-]{8,64}$' then
    raise exception 'request_id must be 8 to 64 letters, digits, - or _, such as a UUID' using errcode = 'MCPV1';
  end if;
  v_request := payload ->> 'request_id';
  v_body := payload - 'request_id';
  v_hash := encode(sha256(convert_to(jsonb_strip_nulls(v_body)::text, 'UTF8')), 'hex');

  perform pg_advisory_xact_lock(hashtextextended('mcp_create_gym_routine:' || v_uid || ':' || v_request, 0));
  select q.payload_hash, q.routine_id into v_first_hash, v_id
    from private.mcp_gym_routine_requests q
   where q.user_id = v_uid and q.request_id = v_request;
  if found then
    if v_first_hash <> v_hash then
      raise exception 'this request_id already created a different routine; send a new request_id for a new routine'
        using errcode = 'MCPV1';
    end if;
    if v_id is null then
      raise exception 'the routine this request_id created has since been deleted; send a new request_id to create it again'
        using errcode = 'MCPV1';
    end if;
    return query select v_id, true;
    return;
  end if;

  perform private.mcp_gym_known_fields(v_body, 'routine', array['title', 'notes', 'unit', 'exercises']);
  v_title := private.mcp_plan_text(v_body -> 'title', 'routine', 'title', 120);
  if v_title is null then
    raise exception 'routine: title is required' using errcode = 'MCPV1';
  end if;
  v_notes := private.mcp_plan_text(v_body -> 'notes', 'routine', 'notes', 1000);
  if private.mcp_gym_text_has_load(v_title) or private.mcp_gym_text_has_load(v_notes) then
    raise exception 'routine: the title and notes must not carry a load; put each load on its set (load and unit, or percent_1rm)'
      using errcode = 'MCPV1';
  end if;
  v_unit := v_body ->> 'unit';
  if jsonb_typeof(v_body -> 'unit') is distinct from 'string' or v_unit not in ('kg', 'lb') then
    raise exception 'routine: unit must be "kg" or "lb", the unit every load in it is given in' using errcode = 'MCPV1';
  end if;
  v_exercises := v_body -> 'exercises';
  if jsonb_typeof(v_exercises) is distinct from 'array'
     or jsonb_array_length(v_exercises) not between 1 and c_max_exercises then
    raise exception 'routine: exercises must be a list of 1 to % exercises', c_max_exercises using errcode = 'MCPV1';
  end if;

  -- The counter first: its row lock holds a second create by the same user
  -- until this one commits, so the count below sees it. A refusal raises and
  -- rolls the count back.
  select c.allowed, c.retry_after_seconds into v_allowed, v_retry
    from public.check_rate_limit(v_uid, 'mcp_gym_routine_create_day', c_creates_a_day, 86400) c;
  if not v_allowed then
    v_retry := greatest(coalesce(v_retry, 0), 60);
    raise exception 'Claude can create at most % gym routines a day; try again in %.',
      c_creates_a_day,
      case when v_retry >= 3600 then ceil(v_retry / 3600.0)::integer || ' hour(s)'
           else ceil(v_retry / 60.0)::integer || ' minute(s)' end
      using errcode = 'MCPL1';
  end if;
  if (select count(*) from public.gym_routines r
       where r.author_id = v_uid and r.club_id is null) >= c_max_routines then
    raise exception 'You already have % personal gym routines, the most Claude can create routines beside; delete some in Threkir before Claude creates another.',
      c_max_routines using errcode = 'MCPL1';
  end if;

  insert into public.gym_routines (author_id, title, notes, exercise_count, last_modified_at)
  values (v_uid, v_title, v_notes, jsonb_array_length(v_exercises), now())
  returning gym_routines.id into v_id;

  v_ei := 0;
  for v_ex in select e from jsonb_array_elements(v_exercises) e loop
    v_ei := v_ei + 1;
    v_where := 'exercise ' || v_ei;
    if jsonb_typeof(v_ex) <> 'object' then
      raise exception '%: must be an object', v_where using errcode = 'MCPV1';
    end if;
    perform private.mcp_gym_known_fields(v_ex, v_where, array['name', 'modality', 'notes', 'sets']);
    v_name := private.mcp_plan_text(v_ex -> 'name', v_where, 'name', 120);
    if v_name is null then
      raise exception '%: name is required', v_where using errcode = 'MCPV1';
    end if;
    v_ex_notes := private.mcp_plan_text(v_ex -> 'notes', v_where, 'notes', 500);
    if private.mcp_gym_text_has_load(v_name) or private.mcp_gym_text_has_load(v_ex_notes) then
      raise exception '%: "%" carries a load in its text; name the exercise alone and put the load on each set (load and unit, or percent_1rm), so the runner can log against it',
        v_where, left(v_name, 60) using errcode = 'MCPV1';
    end if;
    v_modality := coalesce(v_ex ->> 'modality', 'weight_reps');
    if (v_ex ? 'modality' and jsonb_typeof(v_ex -> 'modality') not in ('string', 'null'))
       or v_modality not in ('weight_reps', 'bodyweight_reps', 'time', 'distance') then
      raise exception '%: modality must be weight_reps, bodyweight_reps, time or distance', v_where using errcode = 'MCPV1';
    end if;
    if jsonb_typeof(v_ex -> 'sets') is distinct from 'array'
       or jsonb_array_length(v_ex -> 'sets') not between 1 and c_max_sets then
      raise exception '%: sets must be a list of 1 to % sets', v_where, c_max_sets using errcode = 'MCPV1';
    end if;

    insert into public.gym_routine_exercises (routine_id, exercise_name, exercise_key, position, modality, notes)
    values (v_id, v_name, public.normalise_exercise_name(v_name), v_ei - 1, v_modality, v_ex_notes)
    returning gym_routine_exercises.id into v_ex_id;

    v_si := 0;
    for v_set in select s from jsonb_array_elements(v_ex -> 'sets') s loop
      v_si := v_si + 1;
      v_set_where := v_where || ', set ' || v_si;
      if jsonb_typeof(v_set) <> 'object' then
        raise exception '%: must be an object', v_set_where using errcode = 'MCPV1';
      end if;
      perform private.mcp_gym_known_fields(v_set, v_set_where,
        array['set_type', 'reps', 'reps_max', 'load', 'percent_1rm', 'rpe', 'rest_s', 'duration_s', 'distance_m']);
      v_set_type := coalesce(v_set ->> 'set_type', 'working');
      if (v_set ? 'set_type' and jsonb_typeof(v_set -> 'set_type') not in ('string', 'null'))
         or v_set_type not in ('warmup', 'working', 'dropset', 'amrap', 'failure', 'backoff') then
        raise exception '%: set_type must be warmup, working, dropset, amrap, failure or backoff', v_set_where
          using errcode = 'MCPV1';
      end if;
      v_reps := private.mcp_gym_number(v_set -> 'reps', v_set_where, 'reps', 1, 100, true);
      v_reps_max := private.mcp_gym_number(v_set -> 'reps_max', v_set_where, 'reps_max', 1, 100, true);
      v_load := private.mcp_gym_number(v_set -> 'load', v_set_where, 'load',
        0, case v_unit when 'lb' then 2200 else 1000 end, false);
      v_pct := private.mcp_gym_number(v_set -> 'percent_1rm', v_set_where, 'percent_1rm', 1, 120, false);
      v_rpe := private.mcp_gym_number(v_set -> 'rpe', v_set_where, 'rpe', 1, 10, false);
      v_rest := private.mcp_gym_number(v_set -> 'rest_s', v_set_where, 'rest_s', 0, 3600, true);
      v_duration := private.mcp_gym_number(v_set -> 'duration_s', v_set_where, 'duration_s', 1, 14400, true);
      v_distance := private.mcp_gym_number(v_set -> 'distance_m', v_set_where, 'distance_m', 1, 100000, false);

      if v_reps_max is not null and (v_reps is null or v_reps_max < v_reps) then
        raise exception '%: reps_max needs reps, and must be at least reps', v_set_where using errcode = 'MCPV1';
      end if;
      if v_load is not null and v_pct is not null then
        raise exception '%: give load or percent_1rm, not both', v_set_where using errcode = 'MCPV1';
      end if;
      if v_modality <> 'weight_reps' and (v_load is not null or v_pct is not null) then
        raise exception '%: a % exercise takes no load; use modality weight_reps for a loaded lift', v_set_where, v_modality
          using errcode = 'MCPV1';
      end if;
      if v_modality in ('weight_reps', 'bodyweight_reps') and v_reps is null and v_set_type not in ('amrap', 'failure') then
        raise exception '%: reps is required (or set_type amrap or failure)', v_set_where using errcode = 'MCPV1';
      end if;
      if v_modality = 'time' and v_duration is null then
        raise exception '%: a time exercise needs duration_s', v_set_where using errcode = 'MCPV1';
      end if;
      if v_modality = 'distance' and v_distance is null then
        raise exception '%: a distance exercise needs distance_m', v_set_where using errcode = 'MCPV1';
      end if;

      insert into public.gym_routine_sets (
        routine_exercise_id, set_index, set_type, target_reps_min, target_reps_max,
        target_weight_kg, target_percent_1rm, target_rpe, rest_s, target_duration_s, target_distance_m)
      values (
        v_ex_id, v_si - 1, v_set_type, v_reps, coalesce(v_reps_max, v_reps),
        round(case v_unit when 'lb' then v_load * c_lb_kg else v_load end, 2),
        v_pct, round(v_rpe, 1), v_rest, v_duration, round(v_distance, 2));
    end loop;
  end loop;

  delete from private.mcp_gym_routine_requests q
   where q.user_id = v_uid and q.routine_id is null and q.created_at < now() - interval '30 days';
  insert into private.mcp_gym_routine_requests (user_id, request_id, payload_hash, routine_id, content_hash)
  values (v_uid, v_request, v_hash, v_id, private.gym_routine_content_hash(v_id));

  return query select v_id, false;
end;
$$;

-- ─────────────────────────── Delete (the undo) ───────────────────────────

create or replace function public.mcp_delete_gym_routine(p_id uuid)
returns table (id uuid, title text, workouts_kept integer)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.mcp_gym_write_gate();
  v_title text;
  v_public boolean;
  v_kept integer;
  v_made_hash text;
begin
  select r.title, r.is_public_template into v_title, v_public
    from public.gym_routines r
   where r.id = p_id and r.author_id = v_uid and r.club_id is null
     and exists (select 1 from private.mcp_gym_routine_requests q
                  where q.user_id = v_uid and q.routine_id = r.id)
     for update;
  if not found then
    raise exception 'No gym routine Claude made for you has that id. Claude can delete only routines it created; the runner deletes others in Threkir.'
      using errcode = 'MCPN1';
  end if;
  if v_public then
    raise exception 'This routine is shared in the public library now; the runner can unshare or delete it in Threkir.'
      using errcode = 'MCPP1';
  end if;
  if exists (select 1 from public.events e where e.gym_routine_id = p_id) then
    raise exception 'A club class follows this routine, so deleting it would take it from the class; the runner can change that in Threkir.'
      using errcode = 'MCPP1';
  end if;

  select q.content_hash into v_made_hash
    from private.mcp_gym_routine_requests q
   where q.user_id = v_uid and q.routine_id = p_id;
  if v_made_hash is distinct from private.gym_routine_content_hash(p_id) then
    raise exception 'This routine was edited since Claude made it, so deleting it would lose the runner''s changes; the runner can delete it in Threkir.'
      using errcode = 'MCPP1';
  end if;

  select count(*)::integer into v_kept
    from public.gym_workouts g
   where g.user_id = v_uid and g.metadata ->> 'routine_id' = p_id::text;

  delete from public.gym_routines r where r.id = p_id;

  return query select p_id, v_title, v_kept;
end;
$$;

revoke execute on function public.mcp_create_gym_routine(jsonb) from public, anon, authenticated;
revoke execute on function public.mcp_delete_gym_routine(uuid) from public, anon, authenticated;
grant execute on function public.mcp_create_gym_routine(jsonb) to mcp_connector, service_role;
grant execute on function public.mcp_delete_gym_routine(uuid) to mcp_connector, service_role;

-- ─────────────────────────── create_session_plan names the gym tool (L3) ───────────────────────────

-- As 20280306110000, with the weights hint naming create_gym_routine.
create or replace function private.mcp_plan_known_fields(p_obj jsonb, p_where text, p_allowed text[])
returns void
language plpgsql
immutable
set search_path = ''
as $$
declare
  v_unknown text[];
begin
  select array_agg(left(k, 60) order by k) into v_unknown
    from jsonb_object_keys(p_obj) k
   where not (k = any(p_allowed));
  if v_unknown is null then
    return;
  end if;
  raise exception '%: unknown field "%"%', p_where, array_to_string(v_unknown, '", "'),
    case when array_to_string(v_unknown, ' ') ~* '(weight|load|kg|lbs?|rpe|1rm)'
         then '; a follow-along plan has no weights: save a lifting session with loads with create_gym_routine' else '' end
    using errcode = 'MCPV1';
end;
$$;

revoke execute on function private.mcp_plan_known_fields(jsonb, text, text[]) from public, anon, authenticated;

-- As 20280306110000, with the lifting refusal naming create_gym_routine.
create or replace function public.mcp_create_session_plan(payload jsonb)
returns table (id uuid, updated_at timestamptz, repeated boolean)
language plpgsql
security definer
set search_path = ''
as $$
declare
  c_max_plans constant integer := 200;
  c_creates_a_day constant integer := 50;
  v_uid uuid := private.mcp_plan_write_gate();
  v_id uuid;
  v_allowed boolean;
  v_retry integer;
  v_request text;
  v_plan jsonb;
  v_hash text;
  v_first_hash text;
begin
  if payload is null or jsonb_typeof(payload) <> 'object' then
    raise exception 'plan: the plan must be an object' using errcode = 'MCPV1';
  end if;
  v_plan := payload - 'request_id';

  -- Required here as well as in the tool's schema: a connector token can call
  -- this function directly, and a create without one has no retry safety.
  if not payload ? 'request_id' or jsonb_typeof(payload -> 'request_id') = 'null' then
    raise exception 'request_id is required: send a new UUID with every create, and the same one only to retry a create whose reply was lost'
      using errcode = 'MCPV1';
  end if;
  if jsonb_typeof(payload -> 'request_id') <> 'string'
     or (payload ->> 'request_id') !~ '^[A-Za-z0-9_-]{8,64}$' then
    raise exception 'request_id must be 8 to 64 letters, digits, - or _, such as a UUID' using errcode = 'MCPV1';
  end if;
  v_request := payload ->> 'request_id';
  v_hash := encode(sha256(convert_to(jsonb_strip_nulls(v_plan)::text, 'UTF8')), 'hex');
  perform pg_advisory_xact_lock(hashtextextended('mcp_create_session_plan:' || v_uid || ':' || v_request, 0));
  select r.payload_hash, r.plan_id into v_first_hash, v_id
    from private.mcp_session_plan_requests r
   where r.user_id = v_uid and r.request_id = v_request;
  if found then
    if v_first_hash <> v_hash then
      raise exception 'this request_id already created a different plan; send a new request_id for a new plan, or use update_session_plan to change that one'
        using errcode = 'MCPV1';
    end if;
    if v_id is null then
      raise exception 'the plan this request_id created has since been deleted; send a new request_id to create it again'
        using errcode = 'MCPV1';
    end if;
    return query select p.id, p.updated_at, true from public.session_plans p where p.id = v_id;
    return;
  end if;

  -- The counter first: its row lock holds a second create by the same user
  -- until this one commits, so the count below sees it.
  select c.allowed, c.retry_after_seconds into v_allowed, v_retry
    from public.check_rate_limit(v_uid, 'mcp_session_plan_create_day', c_creates_a_day, 86400) c;
  if not v_allowed then
    v_retry := greatest(coalesce(v_retry, 0), 60);
    raise exception 'Claude can create at most % session plans a day; try again in %.',
      c_creates_a_day,
      case when v_retry >= 3600 then ceil(v_retry / 3600.0)::integer || ' hour(s)'
           else ceil(v_retry / 60.0)::integer || ' minute(s)' end
      using errcode = 'MCPL1';
  end if;
  if (select count(*) from public.session_plans p
       where p.author_id = v_uid and p.club_id is null) >= c_max_plans then
    raise exception 'You already have % personal session plans, the most Claude can create plans beside; delete some in Threkir before Claude creates another.',
      c_max_plans using errcode = 'MCPL1';
  end if;

  insert into public.session_plans (author_id, club_id, title, is_public)
  values (v_uid, null, 'untitled', false)
  returning session_plans.id into v_id;

  perform private.mcp_write_session_plan(v_id, v_plan, true);

  case private.mcp_session_plan_misfiled(v_id)
    when 'run' then
      raise exception 'this is a run, and following a session plan records no run and completes no planned workout. Change the run in the training plan instead, or tell the runner to, so it is tracked. A short warm-up jog inside a routine is fine.'
        using errcode = 'MCPV1';
    when 'lifting' then
      raise exception 'this is a lifting session with loads, and a session plan cannot record weights. Save it with create_gym_routine instead, each load on its set rather than in a name or cue; if that tool is not available, tell the runner to add it as a gym routine in Threkir. For a circuit to follow along, leave the loads out of the names and cues.'
        using errcode = 'MCPV1';
    else null;
  end case;

  if v_request is not null then
    delete from private.mcp_session_plan_requests r
     where r.user_id = v_uid and r.created_at < now() - interval '30 days';
    insert into private.mcp_session_plan_requests (user_id, request_id, payload_hash, plan_id)
    values (v_uid, v_request, v_hash, v_id);
  end if;

  return query select p.id, p.updated_at, false from public.session_plans p where p.id = v_id;
end;
$$;

revoke execute on function public.mcp_create_session_plan(jsonb) from public, anon, authenticated;
grant execute on function public.mcp_create_session_plan(jsonb) to mcp_connector, service_role;
