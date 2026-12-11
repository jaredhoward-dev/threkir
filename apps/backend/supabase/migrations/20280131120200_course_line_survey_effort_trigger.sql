-- Queue a course line survey when a course gets a new effort on a public run
-- (issue #1588, decisions § 2925). The weekly sweep of 20280131120000 is the
-- backstop: it also covers a run made public after its effort was written,
-- which this trigger does not see.
--
-- Statement level over the inserted rows, so a segment_match pass that times
-- a run on several courses is one firing. An upsert that re-times an existing
-- effort is an UPDATE and does not fire: the same runner's same run moves no
-- station. The gate is read first, so with the flag off a firing is one
-- lookup in a tiny table.
--
-- The enqueue is auxiliary to the effort write it rides on (conventions.md
-- § Layered resilience): a failure is a warning naming no run or user and the
-- effort commits. A class 40 error is re-raised, because that transaction is
-- meant to be retried whole.
--
-- Locks (docs/backend/migration_locks.md): CREATE TRIGGER takes SHARE ROW
-- EXCLUSIVE on global_segment_efforts, held to this file's commit, which
-- follows at once. Nothing scans and jobs is not touched.

create function public.global_segment_efforts_enqueue_course_line_survey()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_course uuid;
begin
  if not private.course_line_survey_enabled() then
    return null;
  end if;

  begin
    for v_course in
      select distinct pc.id
        from fresh f
        join public.runs r on r.id = f.run_id
        join public.park_courses pc on pc.global_segment_id = f.global_segment_id
       where private.effort_counts_on_boards(f.run_id, f.state)
         and r.is_public is true
       order by pc.id
    loop
      perform private.enqueue_course_line_survey(v_course);
    end loop;
  exception
    when transaction_rollback then
      raise;
    when others then
      raise warning 'course_line_survey: enqueue failed (%), the weekly sweep will queue it', sqlstate;
  end;
  return null;
end;
$$;

revoke execute on function public.global_segment_efforts_enqueue_course_line_survey() from public, anon, authenticated;

create trigger global_segment_efforts_enqueue_course_line_survey
  after insert on public.global_segment_efforts
  referencing new table as fresh
  for each statement execute function public.global_segment_efforts_enqueue_course_line_survey();
