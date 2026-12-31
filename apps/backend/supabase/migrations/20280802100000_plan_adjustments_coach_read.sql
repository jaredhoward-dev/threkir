-- The coach who assigned a plan can read what it changed about itself (issue
-- #1753, decisions § 3612). Since § 3596 that coach is told the plan adjusted
-- and reads the plan as it now stands, but plan_adjustments, the before and
-- after of each change, was the runner's alone.
--
-- One more SELECT policy beside the owner's, the mechanism that read already
-- uses. It passes only for the coach the plan names in assigned_by_coach_id,
-- only while that coach's coach_athletes link with the runner is active
-- (private.is_active_coach_of, as the coach's read of plan_weeks and
-- plan_workouts), and never for a template. It is narrower than the coach's
-- read of the plan itself on purpose: it is the audience
-- private.notify_coach_of_plan_adjustment tells, so the people who can read a
-- change are the people who were told of it, and a plan the runner made for
-- themselves keeps its adjustments private.
--
-- Nothing else opens: authenticated keeps SELECT only on the table
-- (20280731100000), and apply_plan_adjustment / revert_plan_adjustment still
-- refuse anyone but the plan's owner.
--
-- Lock: CREATE POLICY takes a brief ACCESS EXCLUSIVE on plan_adjustments,
-- catalogue-only, no scan and no rewrite.

create policy "assigning coach reads athlete plan adjustments"
  on public.plan_adjustments for select
  to authenticated
  using (
    exists (
      select 1
      from public.training_plans p
      where p.id = plan_adjustments.plan_id
        and p.user_id = plan_adjustments.user_id
        and coalesce(p.is_template, false) = false
        and p.assigned_by_coach_id = (select auth.uid())
        and private.is_active_coach_of((select auth.uid()), p.user_id)
    )
  );
