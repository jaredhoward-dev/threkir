-- Store the climb of every run saved before clients sent it (issue #1672 A2,
-- decisions § 3107): queues the first page of the run_climb backfill, which
-- the job worker then walks 50 runs at a time.
--
-- The worker that handles `run_climb` must be deployed before this runs: an
-- older one fails the job as an unknown kind and the walk never starts
-- (docs/ops/releasing.md has the order). It calls a function migration
-- 20280303100200 creates, so before that migration the task fails, rolls back
-- and stays pending.
--
-- Only a null is ever filled, so a walk that stopped can be started again from
-- the beginning by a new task with this same body. A runner can earn a vert
-- challenge's badge, and its notification, for climb they had already done.
--
-- `runs` is how many have a track and no climb; `vert_goals_open` is how many
-- joined climb goals have no badge yet, the most badges this can award.
select private.set_ops_task_result(jsonb_build_object(
  'runs', (
    select count(*) from public.runs r
     where r.elevation_gain_m is null and r.track_url <> ''
  ),
  'vert_goals_open', (
    select count(*)
      from public.challenge_participants pp
      join public.challenges c on c.id = pp.challenge_id
     where c.metric = 'vert'
       and c.goal_value is not null
       and not exists (
         select 1 from public.challenge_badges b
          where b.challenge_id = pp.challenge_id and b.user_id = pp.user_id
       )
  ),
  'queued', public.enqueue_run_climb_backfill()
));
