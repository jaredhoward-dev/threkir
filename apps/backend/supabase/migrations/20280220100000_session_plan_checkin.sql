-- Session plans: "Ask a check-in before starting" (issue #1656).
--
-- A plan may ask the runner one 0-10 question before Start ("How does your
-- body feel? 0 = great, 10 = worst"). checkin_label holds the question; null
-- means the plan does not ask. The score is self-reported health data, so the
-- runners show the picker only to a runner who has given health-data consent,
-- and the logged answer lives in gym_workouts.metadata.session_checkin
-- ({label, score}, docs/backend/metadata.md).
-- The database holds the same rule: further down, a gym_workouts trigger
-- strips the key without consent and withdrawal erases it.
--
-- Lock: ADD COLUMN with no default is catalogue-only. The length CHECK is
-- added NOT VALID, so it binds every insert and update at once without
-- scanning session_plans; every existing row is null, which the CHECK admits,
-- so no VALIDATE is owed for correctness (docs/backend/migration_locks.md).

alter table session_plans
  add column checkin_label text;

alter table session_plans
  add constraint session_plans_checkin_label_length_check
  check (checkin_label is null or char_length(btrim(checkin_label)) between 1 and 120)
  not valid;

-- A member adopting a club template gets the template's check-in question.
create or replace function clone_session_template(template_id uuid)
returns uuid
language plpgsql
security definer
set search_path = public, private
as $$
declare
  caller uuid := auth.uid();
  tmpl session_plans%rowtype;
  new_plan_id uuid;
  new_block_id uuid;
  block_record record;
  item_record record;
begin
  if caller is null then
    raise exception 'clone_session_template: not authenticated';
  end if;

  perform enforce_create_rate_limit('clone_session_template', caller, 20, 3600);

  select * into tmpl from session_plans where id = template_id;
  if not found then
    raise exception 'clone_session_template: template not found';
  end if;

  if tmpl.author_id <> caller
     and not (tmpl.club_id is not null and is_club_member(tmpl.club_id))
  then
    raise exception 'clone_session_template: not authorised to clone template %', template_id;
  end if;

  insert into session_plans (
    author_id, club_id, title, discipline, equipment, est_duration_min, is_public,
    wait_between_steps, checkin_label
  )
  values (
    caller, null, tmpl.title, tmpl.discipline, tmpl.equipment, tmpl.est_duration_min, false,
    tmpl.wait_between_steps, tmpl.checkin_label
  )
  returning id into new_plan_id;

  for block_record in
    select * from session_plan_blocks where plan_id = template_id order by position
  loop
    insert into session_plan_blocks (
      plan_id, position, name, rounds, rest_between_s, rest_between_rounds_s
    )
    values (
      new_plan_id, block_record.position, block_record.name, block_record.rounds,
      block_record.rest_between_s, block_record.rest_between_rounds_s
    )
    returning id into new_block_id;

    for item_record in
      select * from session_plan_items
      where plan_id = template_id and block_id = block_record.id
      order by position
    loop
      insert into session_plan_items (
        plan_id, block_id, position, movement_name, kind,
        duration_s, reps, per_side, tempo, cue
      )
      values (
        new_plan_id, new_block_id, item_record.position, item_record.movement_name,
        item_record.kind, item_record.duration_s, item_record.reps,
        item_record.per_side, item_record.tempo, item_record.cue
      );
    end loop;
  end loop;

  for item_record in
    select * from session_plan_items
    where plan_id = template_id and block_id is null
    order by position
  loop
    insert into session_plan_items (
      plan_id, block_id, position, movement_name, kind,
      duration_s, reps, per_side, tempo, cue
    )
    values (
      new_plan_id, null, item_record.position, item_record.movement_name,
      item_record.kind, item_record.duration_s, item_record.reps,
      item_record.per_side, item_record.tempo, item_record.cue
    );
  end loop;

  return new_plan_id;
end;
$$;

revoke execute on function clone_session_template(uuid) from public, anon;
grant execute on function clone_session_template(uuid) to authenticated;

-- The check-in score is health data, so it is held only with consent, the
-- same rule as the other consent-gated values (decisions § 2542, § 2547):
--
--   * Withdrawal clears it: private.erase_consent_gated_values, which both
--     withdraw_health_data_consent() and a direct null of the stamp run, now
--     strips `session_checkin` from the runner's gym workouts.
--   * A write without consent keeps none: private.strip_session_checkin_without_consent
--     drops the key from a gym_workouts insert or metadata update whose owner
--     has no consent stamp. It strips rather than refuses, so a session a
--     phone logged offline before a withdrawal still syncs, without the score.
--
-- Both move the row's last_modified_at strictly past the copy the phone
-- holds. That clock is client-stamped and the mobile gym store keeps its
-- synced copy when it is strictly newer than the server's (newer-wins), so a
-- server-side change that left the clock alone reached the phone only on an
-- exact tie, and a copy stamped any later (a clock that runs ahead, a
-- round-trip that lost precision) would keep the erased score on the device
-- and push it back with its next edit. greatest(now(), clock + 1 µs) is past
-- both the server's moment and a client clock that runs ahead.
--
-- Lock: CREATE TRIGGER takes SHARE ROW EXCLUSIVE on gym_workouts for a
-- catalogue change only; nothing is scanned. No backfill is owed: every
-- writer asks only under consent, and the key is new with this migration.

create or replace function private.erase_consent_gated_values(p_user_id uuid)
returns void
language plpgsql
security definer
set search_path = public, private
as $$
declare
  v_keys text[] := private.health_consent_pref_keys();
begin
  if p_user_id is null then
    return;
  end if;
  -- `date_of_birth` stays: the column is the child-safety age record, not an
  -- Art 9 value (§ 721). Its health-use mirror is in v_keys.
  update public.user_profiles
     set height_cm = null, gender = null
   where id = p_user_id
     and (height_cm is not null or gender is not null);

  delete from public.body_metrics where user_id = p_user_id;

  update public.plan_workouts pw
     set target_hr_min_bpm = null, target_hr_max_bpm = null
    from public.plan_weeks pwk
    join public.training_plans tp on tp.id = pwk.plan_id
   where pw.week_id = pwk.id
     and tp.user_id = p_user_id
     and (pw.target_hr_min_bpm is not null or pw.target_hr_max_bpm is not null);

  update public.user_settings
     set prefs = prefs - v_keys
   where user_id = p_user_id
     and prefs ?| v_keys;

  update public.gym_workouts
     set metadata = metadata - 'session_checkin',
         last_modified_at = greatest(now(), last_modified_at + interval '1 microsecond')
   where user_id = p_user_id
     and metadata ? 'session_checkin';
end;
$$;

revoke execute on function private.erase_consent_gated_values(uuid) from public, anon, authenticated;
grant execute on function private.erase_consent_gated_values(uuid) to service_role;

create or replace function private.strip_session_checkin_without_consent()
returns trigger
language plpgsql
security definer
set search_path = public, private
as $$
begin
  if new.metadata ? 'session_checkin'
     and not exists (
       select 1 from public.user_profiles p
        where p.id = new.user_id and p.health_data_consent_at is not null
     )
  then
    new.metadata := new.metadata - 'session_checkin';
    new.last_modified_at := greatest(now(), new.last_modified_at + interval '1 microsecond');
  end if;
  return new;
end;
$$;

revoke execute on function private.strip_session_checkin_without_consent() from public, anon, authenticated;

create trigger gym_workouts_strip_session_checkin_without_consent
  before insert or update of metadata on gym_workouts
  for each row execute function private.strip_session_checkin_without_consent();

-- The connector's session read (decisions § 3036) gains the check-in, and
-- returns it only while the runner's health-data consent stands: a pain or
-- readiness score is health data, the same class the food_log policy gates.
-- The return type changes, so the function is dropped and re-created, and its
-- grants are stated again.
drop function public.mcp_session_workouts(timestamptz, timestamptz, text, uuid, integer);

create function public.mcp_session_workouts(
  p_from timestamptz default null,
  p_to timestamptz default null,
  p_plan_id text default null,
  p_workout_id uuid default null,
  p_limit integer default 30
)
returns table (
  id uuid,
  started_at timestamptz,
  title text,
  duration_s integer,
  plan_id text,
  adherence jsonb,
  step_results jsonb,
  checkin jsonb
)
language sql
stable
security definer
set search_path = ''
as $$
  select g.id, g.started_at, g.title, g.duration_s,
         g.metadata ->> 'session_plan_id',
         g.metadata -> 'session_adherence',
         g.metadata -> 'session_step_results',
         case when public.has_health_data_consent()
              then g.metadata -> 'session_checkin'
         end
    from public.gym_workouts g
   where g.user_id = auth.uid()
     and private.mcp_session_live()
     and g.metadata ->> 'session_plan_id' is not null
     and (p_workout_id is null or g.id = p_workout_id)
     and (p_from is null or g.started_at >= p_from)
     and (p_to is null or g.started_at < p_to)
     and (p_plan_id is null or g.metadata ->> 'session_plan_id' = p_plan_id)
   order by g.started_at desc
   limit least(greatest(coalesce(p_limit, 30), 1), 100);
$$;

revoke execute on function public.mcp_session_workouts(timestamptz, timestamptz, text, uuid, integer)
  from public, anon, authenticated;
grant execute on function public.mcp_session_workouts(timestamptz, timestamptz, text, uuid, integer)
  to mcp_connector, service_role;
