-- Holds the efforts the narrower rule of 20280108180000 / 20280108200000 left
-- `ok` on a run whose scored track its owner rewrote (decisions § 2631,
-- 20280109210000): an `ok` effort on a stamped run that has never had a
-- decision (no state log row) goes `under_review` through
-- private.hold_rewritten_effort, as a system decision. These efforts are on
-- runs that did not count on boards when they were rewritten, so in the
-- usual case no `effort_off_board` notice is sent: the time was never on a
-- board. An effort an admin
-- restored has a log row and is left alone.
--
-- Bounded: only runs in private.run_track_scored_hash with
-- rewritten_after_scoring_at set (owner rewrites since 20280108180000), each
-- looked up by its run_id index. Row locks on those efforts only.

do $$
declare
  v_effort_id uuid;
begin
  perform set_config('threkir.effort_state_system', 'on', true);
  for v_effort_id in
    select e.id
      from private.run_track_scored_hash h
      join public.global_segment_efforts e on e.run_id = h.run_id
     where h.rewritten_after_scoring_at is not null
       and e.state = 'ok'
       and not exists (
         select 1 from private.segment_effort_state_log l where l.effort_id = e.id
       )
     order by e.id
  loop
    perform private.hold_rewritten_effort(
      v_effort_id,
      'This time is off the board while it is checked, because the run''s track was changed after the time was scored.');
  end loop;
  perform set_config('threkir.effort_state_system', '', true);
end;
$$;
