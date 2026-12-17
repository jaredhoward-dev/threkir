-- An imported run counts towards the badge of every joined challenge whose
-- window it falls in, ended or not (issue #1638, decisions § 3018).
--
-- The leaderboard sums runs on every read, so an import moves the standings of
-- a past challenge at once. The badge did not follow: the web recomputes after
-- each save but only for challenges that ended under 7 days ago, the phone's
-- import screen did not recompute at all, the connected import never did, and
-- the nightly sweep covers one day past the end. One runner could stand over
-- the goal with a badge and another without, by where they imported. The
-- database now does it for every path, with no cut-off, so badge and standing
-- agree. The achievement badges already work this way
-- (runs_award_achievements_*).
--
-- Imports only: a run recorded here keeps the clients' recompute and the
-- sweep. Statement-level, so a 100-row chunk looks up its challenges once. Any
-- failure is a warning: a badge never fails a save.
--
-- The triggers are in the next file (docs/backend/migration_locks.md).

create or replace function private.recompute_challenges_for_imports()
returns trigger
language plpgsql
security definer
set search_path = public, pg_catalog
as $$
declare
  v_rec record;
begin
  for v_rec in
    select distinct pp.challenge_id, pp.user_id
      from new_runs n
      join challenge_participants pp on pp.user_id = n.user_id
      join challenges c on c.id = pp.challenge_id
     where private.run_is_import(n.source, n.metadata)
       and c.goal_value is not null
       and n.started_at >= c.starts_at
       and n.started_at < c.ends_at
       and not exists (
         select 1 from challenge_badges b
          where b.challenge_id = pp.challenge_id and b.user_id = pp.user_id
       )
     order by pp.user_id, pp.challenge_id
  loop
    begin
      perform recompute_challenge_completion(v_rec.challenge_id, v_rec.user_id);
    exception when others then
      raise warning 'challenge recompute after an import failed: % (%)', sqlerrm, sqlstate;
    end;
  end loop;
  return null;
end;
$$;

revoke execute on function private.recompute_challenges_for_imports() from public, anon, authenticated;
