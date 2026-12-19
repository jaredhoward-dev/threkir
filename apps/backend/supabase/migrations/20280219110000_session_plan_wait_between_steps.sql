-- Session plans: "Wait for me between steps" (issue #1653).
--
-- When on, the follow-along runner stops after a timed step ends and shows
-- the next step with a Start button; nothing counts until it is tapped. When
-- off, the runner auto-advances through a 3 s lead-in, as before. The timing
-- itself lives in session_pacing (web session_pacing.ts <-> mobile
-- session_pacing.dart); this column is only the plan's choice.
--
-- Existing plans keep today's auto-advance: the column is added with a false
-- default (a constant default on ADD COLUMN is metadata-only, no rewrite),
-- then the default moves to true for plans created from now on (SET DEFAULT
-- is metadata-only too). Neither statement scans session_plans.

alter table session_plans
  add column wait_between_steps boolean not null default false;

alter table session_plans
  alter column wait_between_steps set default true;

-- A member adopting a club template gets the template's pacing choice.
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
    wait_between_steps
  )
  values (
    caller, null, tmpl.title, tmpl.discipline, tmpl.equipment, tmpl.est_duration_min, false,
    tmpl.wait_between_steps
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
