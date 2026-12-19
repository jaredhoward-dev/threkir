-- Session plans: rounds on a block and a `rest` item kind (issue #1654).
--
-- A circuit (8 moves x 45 s on / 15 s rest, 2 rounds) used to be written out
-- by hand: every rest as a fake `hold` named "Rest" and the whole block
-- duplicated per round. The block now carries how many times it repeats and
-- the rest the follow-along runner inserts between its items and between its
-- rounds; expandSessionSteps (web session_steps.ts <-> mobile
-- session_steps.dart) unrolls them. A `rest` item is a timed step the runner
-- shows with the next step's preview, and adherence never counts it.
--
-- rest_between_s: seconds between consecutive items inside one round.
-- rest_between_rounds_s: seconds between the last item of a round and the
-- first of the next; null falls back to rest_between_s, 0 means none.
--
-- Both tables are small, bounded config tables (migration_locks.md names
-- session_plan_items as one), so the NOT VALID + VALIDATE split below is the
-- house form rather than a safety need; nothing here rewrites a table (a
-- constant default on ADD COLUMN is metadata-only).

alter table session_plan_blocks
  add column rounds integer not null default 1,
  add column rest_between_s integer,
  add column rest_between_rounds_s integer;

alter table session_plan_blocks
  add constraint session_plan_blocks_rounds_check
    check (rounds between 1 and 10) not valid;
alter table session_plan_blocks
  add constraint session_plan_blocks_rest_between_s_check
    check (rest_between_s is null or rest_between_s between 0 and 600) not valid;
alter table session_plan_blocks
  add constraint session_plan_blocks_rest_between_rounds_s_check
    check (rest_between_rounds_s is null or rest_between_rounds_s between 0 and 1800) not valid;

alter table session_plan_blocks validate constraint session_plan_blocks_rounds_check;
alter table session_plan_blocks validate constraint session_plan_blocks_rest_between_s_check;
alter table session_plan_blocks validate constraint session_plan_blocks_rest_between_rounds_s_check;

-- The kind union widens to `rest` (check_constraint_unions.mjs PAIRS names
-- every client rail). A rest is always timed and never split into sides.
alter table session_plan_items drop constraint session_plan_items_kind_check;
alter table session_plan_items add constraint session_plan_items_kind_check
  check (kind in ('hold', 'reps', 'flow', 'rest')) not valid;
alter table session_plan_items
  add constraint session_plan_items_rest_shape_check
    check (kind <> 'rest' or (duration_s is not null and duration_s > 0 and not per_side)) not valid;

alter table session_plan_items validate constraint session_plan_items_kind_check;
alter table session_plan_items validate constraint session_plan_items_rest_shape_check;

-- A member adopting a club template must get the rounds and rests too, or the
-- clone silently becomes a one-round circuit.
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
    author_id, club_id, title, discipline, equipment, est_duration_min, is_public
  )
  values (
    caller, null, tmpl.title, tmpl.discipline, tmpl.equipment, tmpl.est_duration_min, false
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
