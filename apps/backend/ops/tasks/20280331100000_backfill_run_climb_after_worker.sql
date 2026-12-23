-- Queue the climb backfill again (decisions § 3164). backend@1.0.57 ran
-- 20280303100400 while the deployed worker had no `run_climb` handler, so its
-- first page failed as an unknown kind and the walk never started. The body is
-- that task's.
--
-- The walk reads every run with a track and no climb, so it also fills the
-- runs saved since that release, whose own jobs failed the same way, and those
-- whose climb was cleared when their track was uploaded again. The failed rows
-- do not stand in the way: the dedupe indexes cover queued rows only.
--
-- Only a null is filled, and a badge and its notice are given once per runner
-- and challenge. `runs` is how many have a track and no climb;
-- `vert_goals_open` is the most badges this can award.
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
