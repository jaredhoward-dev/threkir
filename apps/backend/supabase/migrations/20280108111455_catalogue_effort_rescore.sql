-- Re-score every stored catalogue effort under the physics check (issue #1455,
-- decisions § 2621).
--
-- Two sets of efforts were never read by the check in `segment-match`
-- (`globalSegmentEffortPhysicsRefusal`, § 2616): every effort scored before
-- that check existed, and every run whose owner changed its activity type
-- before 20280108081455 started re-queueing `segment_match` on that change (a
-- ride relabelled a run kept its ride-checked efforts, which the on-foot boards
-- of § 2617 now count). Both are fixed by the same thing: one more
-- `segment_match` pass over each run that holds an effort. Every pass of
-- `record_segment_match` deletes the run's effort on any candidate it did not
-- time, so an effort the check refuses is removed rather than kept.
--
-- That pass removes board places, records and badge progress people can see,
-- so it waits on the owner's go-ahead. Following 20270808000011 (decisions
-- § 1918, apps/backend/CLAUDE.md "A migration that re-keys populated rows
-- ships the function, never the call"), this file CREATES THE FUNCTION AND
-- NEVER CALLS IT. Its default is a dry run that writes nothing and returns the
-- number of jobs a live run would queue. The live run is an ops task the owner
-- signs off (docs/ops/catalogue_effort_rescore.md); the dry-run preview is
-- apps/backend/ops/tasks/20280108111455_preview_catalogue_effort_rescore.sql.
--
-- The insert is the triggers' (20271117100002, 20280108081455): kind
-- `segment_match`, payload `{run_id}`, the owner's tier-aware
-- `job_scheduled_at_for_user`, and `on conflict do nothing`, so a run with a
-- job already queued (`jobs_dedupe_segment_match`) is not queued twice and a
-- second call while the first call's jobs wait queues nothing. Only a run with
-- a track is queued, as the triggers require: the job scores nothing without
-- one and leaves the run's efforts as they are.
--
-- The runs are walked by run id in keyset batches over
-- `global_segment_efforts_run`, so no single statement reads or inserts more
-- than `p_batch_size` rows.
--
-- Locks (docs/backend/migration_locks.md): one function created and its
-- grants revoked. No table is touched and nothing scans.

create or replace function private.requeue_catalogue_effort_rescore(
  p_apply      boolean default false,
  p_batch_size int default 1000
)
returns bigint
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_batch  int := coalesce(p_batch_size, 0);
  v_after  uuid := '00000000-0000-0000-0000-000000000000';
  v_ids    uuid[];
  v_rows   bigint;
  v_total  bigint := 0;
begin
  if v_batch < 1 or v_batch > 10000 then
    raise exception 'requeue_catalogue_effort_rescore: p_batch_size must be 1..10000, got %', p_batch_size
      using errcode = '22023';
  end if;

  loop
    v_ids := array(
      select distinct e.run_id
        from public.global_segment_efforts e
       where e.run_id > v_after
       order by e.run_id
       limit v_batch
    );
    exit when cardinality(v_ids) = 0;
    v_after := v_ids[cardinality(v_ids)];

    if p_apply then
      insert into public.jobs (kind, payload, scheduled_at)
      select 'segment_match',
             jsonb_build_object('run_id', r.id),
             public.job_scheduled_at_for_user(r.user_id)
        from public.runs r
       where r.id = any (v_ids)
         and r.track_url is not null
         and r.track_url <> ''
      on conflict do nothing;
      get diagnostics v_rows = row_count;
    else
      select count(*)
        into v_rows
        from public.runs r
       where r.id = any (v_ids)
         and r.track_url is not null
         and r.track_url <> ''
         and not exists (
           select 1
             from public.jobs j
            where j.kind = 'segment_match'
              and j.status = 'queued'
              and j.payload ? 'run_id'
              and (j.payload ->> 'run_id')::uuid = r.id
         );
    end if;
    v_total := v_total + v_rows;
  end loop;

  return v_total;
end;
$$;

comment on function private.requeue_catalogue_effort_rescore(boolean, int) is
  'Queues one segment_match job for every run with a track that holds a catalogue effort, so each is re-scored under the physics check (decisions § 2621). Dry run by default: writes nothing and returns the count a live run would queue. Never called by a migration; the live run is an owner-approved ops task (docs/ops/catalogue_effort_rescore.md).';

revoke execute on function private.requeue_catalogue_effort_rescore(boolean, int)
  from public, anon, authenticated, service_role;
