-- A plan a coach assigned adjusts itself like any other, and the coach is told
-- (issue #1753, decisions § 3596). apply_plan_adjustment (20280731100200) no
-- longer refuses such a plan with PADJ2; it calls the first function below
-- after it records the adjustment, and revert_plan_adjustment calls the second.
--
-- notifications_kind_check is the full list from 20280722100300 plus
-- 'plan_adjusted'. notifications is a high-volume table
-- (docs/backend/migration_locks.md), so the widened CHECK is added NOT VALID
-- and validated alone in 20280731100310.
--
-- Lock: a brief ACCESS EXCLUSIVE on notifications with no scan; the two
-- functions are catalogue-only.

alter table notifications drop constraint notifications_kind_check;
alter table notifications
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
      'plan_adjusted'
    )
  )
  not valid;

-- Tells the coach who assigned p_plan_id that it adjusted itself: one in-app
-- 'plan_adjusted' notice per plan, refreshed rather than repeated while an
-- earlier one is unread. It acts only for the caller's own plan, only toward
-- the coach that plan names, and only while that coach's link with the caller
-- is active; a plan from a former coach, or one the runner made, tells nobody.
-- An error here is not caught by apply_plan_adjustment, so a plan never
-- adjusts with the coach left untold.
create function private.notify_coach_of_plan_adjustment(p_plan_id uuid)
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
end;
$$;

revoke execute on function private.notify_coach_of_plan_adjustment(uuid) from public, anon, authenticated;

-- Called by revert_plan_adjustment once the adjustment is stamped reverted,
-- with the number of workouts it put back. A revert sends the coach nothing.
-- It takes back the notice the coach has not read yet when that notice no
-- longer describes the plan: every change of this adjustment went back and
-- the plan holds no other adjustment still in place. A notice the coach has
-- read stays, as does one for a week the revert restored only in part.
create function private.withdraw_plan_adjustment_notice(p_adjustment_id uuid, p_restored integer)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_adj public.plan_adjustments%rowtype;
begin
  select * into v_adj
  from public.plan_adjustments pa
  where pa.id = p_adjustment_id;
  if not found or v_adj.user_id is distinct from auth.uid()
     or v_adj.reverted_at is null
     or p_restored is null
     or p_restored < jsonb_array_length(v_adj.changes) then
    return;
  end if;
  if exists (
    select 1 from public.plan_adjustments other
    where other.plan_id = v_adj.plan_id and other.reverted_at is null
  ) then
    return;
  end if;

  delete from public.notifications n
  using public.training_plans tp
  where tp.id = v_adj.plan_id
    and n.user_id = tp.assigned_by_coach_id
    and n.actor_id = v_adj.user_id
    and n.kind = 'plan_adjusted'
    and n.plan_id = v_adj.plan_id
    and n.read_at is null;
end;
$$;

revoke execute on function private.withdraw_plan_adjustment_notice(uuid, integer) from public, anon, authenticated;
