-- Ranks are worked out once per race a statement touches. Once per row, a
-- results sheet of 5,000 runners ranked the whole field 5,000 times.
create or replace function public.event_results_rerank_inserted()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  perform recompute_event_ranks(r.event_id, r.instance_start)
     from (select distinct event_id, instance_start from new_rows) r;
  return null;
end;
$$;

create or replace function public.event_results_rerank_deleted()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  perform recompute_event_ranks(r.event_id, r.instance_start)
     from (select distinct event_id, instance_start from old_rows) r;
  return null;
end;
$$;

-- recompute_event_ranks updates event_results, so this fires on its own work.
-- A trigger with a transition table cannot name columns; the join does, and a
-- change of rank alone ends here. Without nested loops, because the plan is kept
-- for the session: one made for a single result took 4 s on a field of 5,000.
create or replace function public.event_results_rerank_updated()
returns trigger
language plpgsql
security definer
set search_path = public
set enable_nestloop = off
as $$
begin
  perform recompute_event_ranks(r.event_id, r.instance_start)
     from (
       select n.event_id, n.instance_start
         from new_rows n join old_rows o using (id)
        where (n.event_id, n.instance_start, n.duration_s, n.finisher_status, n.course_id)
              is distinct from
              (o.event_id, o.instance_start, o.duration_s, o.finisher_status, o.course_id)
       union
       select o.event_id, o.instance_start
         from new_rows n join old_rows o using (id)
        where (n.event_id, n.instance_start) is distinct from (o.event_id, o.instance_start)
     ) r;
  return null;
end;
$$;

revoke execute on function public.event_results_rerank_inserted() from public, anon, authenticated;
revoke execute on function public.event_results_rerank_deleted() from public, anon, authenticated;
revoke execute on function public.event_results_rerank_updated() from public, anon, authenticated;

drop trigger event_results_rerank_after_change on public.event_results;

create trigger event_results_rerank_after_insert
  after insert on public.event_results
  referencing new table as new_rows
  for each statement execute function public.event_results_rerank_inserted();

create trigger event_results_rerank_after_update
  after update on public.event_results
  referencing old table as old_rows new table as new_rows
  for each statement execute function public.event_results_rerank_updated();

create trigger event_results_rerank_after_delete
  after delete on public.event_results
  referencing old table as old_rows
  for each statement execute function public.event_results_rerank_deleted();

drop function public.event_results_rerank_trigger();
