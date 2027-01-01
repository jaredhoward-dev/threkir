-- The coach is told when the runner puts the original week back, if they had
-- already seen the notice that it changed (issue #1753, decisions § 3661).
-- Until now a revert only withdrew an unread 'plan_adjusted' notice
-- (20280731100300), so a coach who had read it was left with a change that no
-- longer existed.
--
-- 1. plan_adjustments.restored_count: how many workouts the revert put back,
--    null until a revert and on rows reverted before this column. The coach's
--    card needs it to tell a whole week put back from part of one. No new
--    policy: whoever reads the row reads it.
-- 2. A notification kind, 'plan_adjustment_reverted'. notifications_kind_check
--    is the full list from 20280731100300 plus that kind, added NOT VALID and
--    validated alone in 20280806200100.
-- 3. private.plan_adjustment_coach_notices: which coach was told of which
--    adjustment, written where the 'plan_adjusted' notice is. A plan can pass
--    to another coach, and a notice names only the plan, so without this a
--    coach could be told that a change they never heard of was undone. It is
--    in private because the coach a plan passes to reads its plan_adjustments
--    rows and has no reason to learn who coached the runner before.
-- 4. private.settle_plan_adjustment_notice replaces
--    private.withdraw_plan_adjustment_notice.
-- 5. revert_plan_adjustment has the body of 20280731100200, storing the count
--    and calling the new function.
--
-- Lock: a brief ACCESS EXCLUSIVE on plan_adjustments (a nullable column with
-- no default, no rewrite; its CHECK reads the table's few rows) and then on
-- notifications (no scan), in the order revert_plan_adjustment takes them. The
-- new table's foreign keys take SHARE ROW EXCLUSIVE on plan_adjustments and
-- auth.users for the instant of the CREATE. The functions are catalogue-only.

alter table public.plan_adjustments add column restored_count integer check (restored_count between 0 and 20);

create table private.plan_adjustment_coach_notices (
  adjustment_id uuid primary key references public.plan_adjustments (id) on delete cascade,
  coach_id      uuid not null references auth.users (id) on delete cascade
);
create index plan_adjustment_coach_notices_coach
  on private.plan_adjustment_coach_notices (coach_id);

comment on table private.plan_adjustment_coach_notices is
  'The coach who was sent a plan_adjusted notice for an adjustment. No row: '
  'nobody was told. Written only by private.notify_coach_of_plan_adjustment.';

alter table private.plan_adjustment_coach_notices enable row level security;
revoke all on table private.plan_adjustment_coach_notices
  from public, anon, authenticated, service_role;

-- Adjustments made before this table: the coach the plan names was told when
-- they still hold a notice that covers it. Where none is left nobody is
-- recorded, and a revert says nothing.
insert into private.plan_adjustment_coach_notices (adjustment_id, coach_id)
select pa.id, tp.assigned_by_coach_id
from public.plan_adjustments pa
join public.training_plans tp on tp.id = pa.plan_id
where tp.assigned_by_coach_id is not null
  and exists (
    select 1
    from public.notifications n
    where n.user_id = tp.assigned_by_coach_id
      and n.actor_id = pa.user_id
      and n.kind = 'plan_adjusted'
      and n.plan_id = pa.plan_id
      and n.created_at >= pa.created_at
  );

alter table public.notifications drop constraint notifications_kind_check;
alter table public.notifications
  add constraint notifications_kind_check
  check (
    kind in (
      'kudos', 'comment', 'comment_reply', 'follow',
      'event_rsvp', 'event_cancel', 'plan_update', 'message',
      'club_post', 'run_completed', 'event_reminder', 'plan_assigned',
      'achievement', 'challenge_complete', 'content_hidden',
      'data_export_ready', 'refund_failed', 'event_waitlist_slot',
      'follow_request',
      'reaction', 'comment_like', 'mention',
      'workout_reminder',
      'plan_ai_edit',
      'personal_record',
      'club_join_request', 'club_join_approved', 'event_updated',
      'plan_change_request', 'plan_change_decision',
      'club_verification',
      'race_starting_soon', 'race_start_moved',
      'course_alert',
      'organiser_dispute',
      'park_course_report',
      'group_invite',
      'park_course_month_closed',
      'effort_off_board', 'effort_back_on_board',
      'data_export_failed',
      'policy_notice',
      'data_export_expired',
      'strava_run_removed',
      'payment_returned',
      'safety_contact_gone',
      'plan_adjusted',
      'plan_adjustment_reverted'
    )
  )
  not valid;

-- The body of 20280731100300, which also records the coach it told. It is
-- called in the transaction that filed the adjustment, whose created_at is
-- therefore now().
create or replace function private.notify_coach_of_plan_adjustment(p_plan_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_owner uuid;
  v_coach uuid;
begin
  select tp.user_id, tp.assigned_by_coach_id into v_owner, v_coach
  from public.training_plans tp
  where tp.id = p_plan_id;
  if v_owner is null or v_owner is distinct from auth.uid()
     or v_coach is null or v_coach = v_owner
     or not private.is_active_coach_of(v_coach, v_owner) then
    return;
  end if;

  update public.notifications
  set created_at = now()
  where user_id = v_coach
    and actor_id = v_owner
    and kind = 'plan_adjusted'
    and plan_id = p_plan_id
    and read_at is null;
  if not found then
    insert into public.notifications (user_id, actor_id, kind, plan_id)
    values (v_coach, v_owner, 'plan_adjusted', p_plan_id);
  end if;

  insert into private.plan_adjustment_coach_notices (adjustment_id, coach_id)
  select pa.id, v_coach
  from public.plan_adjustments pa
  where pa.plan_id = p_plan_id and pa.created_at = now()
  on conflict (adjustment_id) do nothing;
end;
$$;

revoke execute on function private.notify_coach_of_plan_adjustment(uuid) from public, anon, authenticated;

-- Called by revert_plan_adjustment once the adjustment is stamped with
-- reverted_at and restored_count. It does nothing when no workout went back:
-- the plan is as the coach was last told.
--
-- First it withdraws the coach's unread 'plan_adjusted' notice when nothing
-- that notice tells of is left in the plan: this adjustment went back whole,
-- and so did every other one this coach was told of since the last notice they
-- read.
--
-- Then it tells the coach the plan names, while their link with the runner is
-- active and only when they were told of this adjustment and had seen the
-- notice. A notice covers every adjustment up to its created_at, which a
-- refresh moves on, so one read notice at or after this adjustment is enough.
-- With none left at all, the coach cleared it from their list. An unread
-- notice means they have not seen it, and opens the plan as it now is.
--
-- One unread 'plan_adjustment_reverted' notice per plan, refreshed rather
-- than repeated, as for 'plan_adjusted'.
create function private.settle_plan_adjustment_notice(p_adjustment_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_adj public.plan_adjustments%rowtype;
  v_coach uuid;
  v_last_read timestamptz;
  v_withdrawn integer := 0;
  v_seen boolean;
begin
  select * into v_adj
  from public.plan_adjustments pa
  where pa.id = p_adjustment_id;
  if not found or v_adj.user_id is distinct from auth.uid()
     or v_adj.reverted_at is null
     or coalesce(v_adj.restored_count, 0) = 0 then
    return;
  end if;

  select tp.assigned_by_coach_id into v_coach
  from public.training_plans tp
  where tp.id = v_adj.plan_id;
  if v_coach is null or v_coach = v_adj.user_id then
    return;
  end if;

  select max(n.created_at) into v_last_read
  from public.notifications n
  where n.user_id = v_coach
    and n.actor_id = v_adj.user_id
    and n.kind = 'plan_adjusted'
    and n.plan_id = v_adj.plan_id
    and n.read_at is not null;

  if v_adj.restored_count >= jsonb_array_length(v_adj.changes)
     and not exists (
       select 1
       from public.plan_adjustments other
       join private.plan_adjustment_coach_notices told on told.adjustment_id = other.id
       where other.plan_id = v_adj.plan_id
         and other.id <> v_adj.id
         and told.coach_id = v_coach
         and (other.reverted_at is null
              or other.restored_count < jsonb_array_length(other.changes))
         and (v_last_read is null or other.created_at > v_last_read)
     ) then
    delete from public.notifications n
    where n.user_id = v_coach
      and n.actor_id = v_adj.user_id
      and n.kind = 'plan_adjusted'
      and n.plan_id = v_adj.plan_id
      and n.read_at is null;
    get diagnostics v_withdrawn = row_count;
  end if;

  if not private.is_active_coach_of(v_coach, v_adj.user_id)
     or not exists (
       select 1
       from private.plan_adjustment_coach_notices told
       where told.adjustment_id = v_adj.id and told.coach_id = v_coach
     ) then
    return;
  end if;

  select bool_or(n.read_at is not null) into v_seen
  from public.notifications n
  where n.user_id = v_coach
    and n.actor_id = v_adj.user_id
    and n.kind = 'plan_adjusted'
    and n.plan_id = v_adj.plan_id
    and n.created_at >= v_adj.created_at;
  if not coalesce(v_seen, v_withdrawn = 0) then
    return;
  end if;

  update public.notifications n
  set created_at = now()
  where n.user_id = v_coach
    and n.actor_id = v_adj.user_id
    and n.kind = 'plan_adjustment_reverted'
    and n.plan_id = v_adj.plan_id
    and n.read_at is null;
  if not found then
    insert into public.notifications (user_id, actor_id, kind, plan_id)
    values (v_coach, v_adj.user_id, 'plan_adjustment_reverted', v_adj.plan_id);
  end if;
end;
$$;

revoke execute on function private.settle_plan_adjustment_notice(uuid) from public, anon, authenticated;

-- Puts back what an adjustment changed and returns how many workouts went
-- back; the rules are in 20280731100200. New here: the count is stored in
-- restored_count, and the coach's notices are settled from it.
create or replace function public.revert_plan_adjustment(p_adjustment_id uuid)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  caller uuid := auth.uid();
  v_adj public.plan_adjustments%rowtype;
  v_with_dates boolean;
  v_tz text;
  v_today date;
  v_count integer := 0;
begin
  if caller is null then
    raise exception using
      errcode = 'insufficient_privilege',
      message = 'revert_plan_adjustment: not authenticated';
  end if;

  select * into v_adj
  from public.plan_adjustments pa
  where pa.id = p_adjustment_id
  for update;
  if not found or v_adj.user_id is distinct from caller then
    raise exception using
      errcode = 'insufficient_privilege',
      message = 'revert_plan_adjustment: not the adjustment''s owner';
  end if;
  if v_adj.reverted_at is not null then
    return 0;
  end if;

  perform 1 from public.training_plans tp where tp.id = v_adj.plan_id for update;

  select us.prefs ->> 'time_zone' into v_tz
  from public.user_settings us
  where us.user_id = caller;
  v_today := private.athlete_local_date(v_tz, now());
  if v_tz is null then
    v_today := v_today - 1;
  end if;

  foreach v_with_dates in array array[true, false] loop
    begin
      if v_with_dates then
        set constraints public.plan_workouts_one_per_day deferred;
      end if;
      update public.plan_workouts wo set
        scheduled_date = case when v_with_dates then c.before_date else wo.scheduled_date end,
        kind = c.before_kind::public.workout_kind,
        target_distance_m = c.before_m,
        target_duration_seconds = case when c.retargeted
          then (c.restore->>'target_duration_seconds')::integer else wo.target_duration_seconds end,
        structure = case when c.retargeted
          then private.savable_workout_structure(nullif(c.restore->'structure', 'null'::jsonb))
          else wo.structure end,
        pace_zone = case when c.rekinded
          then c.restore->>'pace_zone' else wo.pace_zone end,
        target_pace_sec_per_km = case when c.rekinded
          then (c.restore->>'target_pace_sec_per_km')::integer else wo.target_pace_sec_per_km end,
        target_pace_end_sec_per_km = case when c.rekinded
          then (c.restore->>'target_pace_end_sec_per_km')::integer else wo.target_pace_end_sec_per_km end,
        target_pace_tolerance_sec = case when c.rekinded
          then (c.restore->>'target_pace_tolerance_sec')::integer else wo.target_pace_tolerance_sec end,
        target_hr_min_bpm = case when c.rekinded
          then (c.restore->>'target_hr_min_bpm')::integer else wo.target_hr_min_bpm end,
        target_hr_max_bpm = case when c.rekinded
          then (c.restore->>'target_hr_max_bpm')::integer else wo.target_hr_max_bpm end,
        target_rpe_min = case when c.rekinded
          then (c.restore->>'target_rpe_min')::integer else wo.target_rpe_min end,
        target_rpe_max = case when c.rekinded
          then (c.restore->>'target_rpe_max')::integer else wo.target_rpe_max end
      from (
        select
          (e.value->>'workout_id')::uuid as workout_id,
          (e.value->'before'->>'scheduled_date')::date as before_date,
          e.value->'before'->>'kind' as before_kind,
          round((e.value->'before'->>'target_distance_m')::numeric, 2) as before_m,
          (e.value->'after'->>'scheduled_date')::date as after_date,
          e.value->'after'->>'kind' as after_kind,
          round((e.value->'after'->>'target_distance_m')::numeric, 2) as after_m,
          e.value->'restore' as restore,
          (e.value->'before'->>'kind') <> (e.value->'after'->>'kind') as rekinded,
          (e.value->'before'->>'kind') <> (e.value->'after'->>'kind')
            or round((e.value->'before'->>'target_distance_m')::numeric, 2)
               is distinct from round((e.value->'after'->>'target_distance_m')::numeric, 2) as retargeted
        from jsonb_array_elements(v_adj.changes) e
      ) c, public.plan_weeks w
      where wo.id = c.workout_id
        and w.id = wo.week_id
        and w.plan_id = v_adj.plan_id
        and wo.scheduled_date = c.after_date
        and wo.kind::text = c.after_kind
        and wo.target_distance_m is not distinct from c.after_m
        and wo.completed_run_id is null
        and not wo.manually_completed
        and wo.skipped_at is null
        and wo.scheduled_date >= v_today
        and c.before_date >= v_today;
      get diagnostics v_count = row_count;
      if v_with_dates then
        set constraints public.plan_workouts_one_per_day immediate;
      end if;
      exit;
    exception when unique_violation then
      if not v_with_dates then
        raise;
      end if;
    end;
  end loop;

  if v_count > 0 then
    update public.plan_workouts wo
       set advice = 'back_to_back'
      from public.plan_weeks w
     where w.id = wo.week_id
       and w.plan_id = v_adj.plan_id
       and wo.advice is null
       and wo.kind = 'long'
       and wo.scheduled_date >= v_today
       and wo.id in (
         select (c.value->>'workout_id')::uuid
           from jsonb_array_elements(v_adj.changes) c
          where c.value->'restore'->>'advice' = 'back_to_back'
         union all
         select (c.value->'restore'->>'advised_day_before')::uuid
           from jsonb_array_elements(v_adj.changes) c
          where c.value->'restore'->>'advised_day_before' is not null)
       and exists (
         select 1
           from public.plan_workouts n
           join public.plan_weeks nw on nw.id = n.week_id
          where nw.plan_id = v_adj.plan_id
            and n.scheduled_date = wo.scheduled_date + 1
            and n.kind = 'long');
  end if;

  update public.plan_adjustments
     set reverted_at = now(), restored_count = v_count
   where id = p_adjustment_id;
  perform private.settle_plan_adjustment_notice(p_adjustment_id);
  return v_count;
end;
$$;

revoke execute on function public.revert_plan_adjustment(uuid) from public, anon;
grant execute on function public.revert_plan_adjustment(uuid) to authenticated;

drop function private.withdraw_plan_adjustment_notice(uuid, integer);
