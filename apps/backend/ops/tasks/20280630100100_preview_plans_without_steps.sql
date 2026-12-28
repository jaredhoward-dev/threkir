-- How many session plans hold no steps. WRITES NOTHING: it only counts, so the
-- step summary says whether any shared plan needs its author's attention.
select private.set_ops_task_result(
  (select jsonb_build_object(
     'dry_run', true,
     'public_plans', count(*) filter (where is_public),
     'public_without_steps', count(*) filter (where is_public and empty),
     'club_plans', count(*) filter (where club_id is not null),
     'club_without_steps', count(*) filter (where club_id is not null and empty),
     'private_plans', count(*) filter (where not is_public and club_id is null),
     'private_without_steps', count(*) filter (where not is_public and club_id is null and empty)
   )
   from (
     select p.is_public, p.club_id,
            not exists (select 1 from public.session_plan_items i where i.plan_id = p.id) as empty
     from public.session_plans p
   ) plans)
);
