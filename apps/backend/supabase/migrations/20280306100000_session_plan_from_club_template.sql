-- Who wrote a session plan's text (decisions § 3110).
--
-- A plan adopted from a club template is the runner's own row, but its title,
-- cues and movements were typed by someone else. The Claude connector has to
-- say so, because text by other people must reach Claude as data and never as
-- something the runner asked for. Nothing recorded the origin, so the clone
-- now does. Copies made before this migration read false: their origin was
-- never stored and cannot be recovered.
--
-- Lock: ADD COLUMN with a constant default is catalogue-only
-- (docs/backend/migration_locks.md).

alter table public.session_plans
  add column from_club_template boolean not null default false;

comment on column public.session_plans.from_club_template is
  'True when clone_session_template made this plan from a club''s template, so its text may be another person''s.';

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
    wait_between_steps, checkin_label, from_club_template
  )
  values (
    caller, null, tmpl.title, tmpl.discipline, tmpl.equipment, tmpl.est_duration_min, false,
    tmpl.wait_between_steps, tmpl.checkin_label,
    tmpl.from_club_template or tmpl.club_id is not null or tmpl.author_id <> caller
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

-- What the connector's plan reads gain: the pacing choice an update could
-- otherwise reset unseen, the plan's age and its origin.
grant select (created_at, wait_between_steps, from_club_template)
  on public.session_plans to mcp_connector;
