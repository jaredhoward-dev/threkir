-- A run's activity type changing re-scores its catalogue efforts (issue #1455,
-- decisions § 2616 and § 2617).
--
-- The physics check in `segment-match` (§ 2616) holds an effort to the
-- ceiling of the run's activity as it reads it when the run is scored: a
-- `cycle` run gets only the ride ceiling, every other type the on-foot
-- ceiling and the world-best check. The boards (§ 2617) read the LIVE
-- activity type through `private.run_counts_on_boards`. A `segment_match` job
-- was queued only on a new `track_url` or new bytes (20271117002392,
-- 20271117100002), so a run stored as `cycle` and later changed to `run` by
-- its owner (the self-fix #1455 points a runner to) took its ride-checked
-- efforts onto the on-foot boards without the on-foot check ever reading them.
--
-- This queues the same `segment_match` job, with the same payload and
-- tier-aware `scheduled_at`, when an existing run's `activity_type` changes
-- and the run has a track. Every pass of `record_segment_match` deletes the
-- run's stored effort on any candidate the pass did not time, so an effort the
-- on-foot check now refuses is removed rather than surviving from the ride
-- pass; and a run changed back to `cycle` is re-scored under the ride rule.
-- Any change of type fires, not only one across the on-foot line: changes are
-- rare owner edits, the queued-job dedupe (`jobs_dedupe_segment_match`)
-- absorbs a repeat, and it keeps the trigger free of a second copy of either
-- classification (the physics check keys on `cycle`, the boards on an
-- allowlist).
--
-- The enqueue is auxiliary to the owner's save, so a failure is logged and
-- never fails it, as in the track trigger.
--
-- Locks (docs/backend/migration_locks.md): one function created, one trigger
-- created on runs (SHARE ROW EXCLUSIVE, held to this file's commit, which
-- follows at once; nothing scans). No rows written, no backfill: a run whose
-- type changed before this migration is re-scored on its next track change or
-- by the manual rebuild in docs/backend/derived_state.md.

create or replace function public.runs_activity_type_enqueue_segment_match()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  if new.activity_type is not distinct from old.activity_type then
    return null;
  end if;
  if new.track_url is null or new.track_url = '' then
    return null;
  end if;

  begin
    insert into jobs (kind, payload, scheduled_at)
    values (
      'segment_match',
      jsonb_build_object('run_id', new.id),
      job_scheduled_at_for_user(new.user_id)
    )
    on conflict do nothing;
  exception when others then
    raise warning 'runs_activity_type_enqueue_segment_match: run % not queued: % (%)', new.id, sqlerrm, sqlstate;
  end;
  return null;
end;
$$;

revoke execute on function public.runs_activity_type_enqueue_segment_match() from public, anon, authenticated;

drop trigger if exists runs_activity_type_enqueue_segment_match on public.runs;
create trigger runs_activity_type_enqueue_segment_match
  after update of activity_type on public.runs
  for each row
  when (old.activity_type is distinct from new.activity_type)
  execute function public.runs_activity_type_enqueue_segment_match();
