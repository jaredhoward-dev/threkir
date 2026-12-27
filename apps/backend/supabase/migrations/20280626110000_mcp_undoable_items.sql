-- A connected app can see which runs and gym workouts it can still take back
-- (decisions § 3387).
--
--   * private.manual_run_undo_refusal and private.gym_workout_undo_refusal: why
--     an undo would be refused for what happened to the item since it was
--     logged, or null. The two undo functions now ask them, so what a list says
--     and what an undo does cannot come apart.
--   * public.mcp_undoable_runs(ids) and public.mcp_undoable_gym_workouts(ids):
--     which of those the calling app logged itself and would be let take back
--     now. Nothing while the undo is switched off, not on the approved page or
--     above the app's level. The day's limit is not counted. An item left out
--     says nothing about who logged it.
--   * No new consent page: the answer is about the app's own writes, and an
--     undo it is already allowed gives the same one.
--
-- Lock: functions only (docs/backend/migration_locks.md).

set local lock_timeout = '5s';

-- ─────────────────────────── Runs ───────────────────────────

-- For a run with a row in private.mcp_logged_runs; the caller checks whose.
create or replace function private.manual_run_undo_refusal(p_run_id uuid)
returns text
language sql
stable
security definer
set search_path = ''
as $$
  select case
    when l.restored_at is not null then
      'The runner restored this run from Recently deleted, so it stays.'
    when l.content_hash is distinct from private.manual_run_content_hash(p_run_id) then
      'This run was changed since this app logged it, so removing it would lose the runner''s changes.'
    when exists (select 1 from public.run_photos x where x.run_id = p_run_id)
      or exists (select 1 from public.run_comments x where x.run_id = p_run_id)
      or exists (select 1 from public.run_kudos x where x.run_id = p_run_id)
      or exists (select 1 from public.run_reactions x where x.run_id = p_run_id)
      or exists (select 1 from public.run_shares x where x.run_id = p_run_id)
      or exists (select 1 from public.fundraisers x where x.run_id = p_run_id)
      or exists (select 1 from public.event_results x where x.run_id = p_run_id) then
      'This run has photos, comments, kudos, shares, a fundraiser or a race result on it now, which removing it would take away.'
    when exists (select 1 from public.plan_workouts w
                  where w.completed_run_id = p_run_id
                    and not exists (select 1 from private.plan_workout_auto_links a where a.workout_id = w.id)) then
      'The runner linked this run to a planned workout themselves, so it stays.'
  end
    from private.mcp_logged_runs l
   where l.run_id = p_run_id;
$$;

revoke execute on function private.manual_run_undo_refusal(uuid) from public, anon, authenticated, service_role;

-- From 20280625100000_mcp_undo_manual_run.sql, asking manual_run_undo_refusal.
create or replace function public.mcp_undo_manual_run(p_id uuid)
returns table (id uuid, started_at timestamptz, restorable_until timestamptz, repeated boolean)
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  c_undos_a_day constant integer := 30;
  c_ask constant text := ' You can ask the runner to approve deleting it with request_run_delete, or correcting it with request_run_edit, if those tools are offered; otherwise they can do it in Threkir.';
  v_uid uuid := private.mcp_training_write_gate();
  v_trash boolean := private.recently_deleted_enabled() and private.recently_deleted_runs_enabled();
  v_log private.mcp_logged_runs;
  v_refusal text;
  v_until timestamptz;
  v_allowed boolean;
  v_retry integer;
begin
  perform private.mcp_require_page('manual_run_undo');
  -- mcp_log_manual_run's own lock, so a retry waits for the call it repeats.
  perform pg_advisory_xact_lock(hashtextextended('mcp_log_manual_run:' || v_uid, 0));
  if v_trash then
    perform 1 from public.user_profiles p where p.id = v_uid for share;
  end if;
  -- Before the row, as private.put_run_in_trash and every write to runs take it.
  perform pg_advisory_xact_lock(hashtext('achievements:' || v_uid::text));

  select l.* into v_log from private.mcp_logged_runs l
   where l.run_id = p_id and l.user_id = v_uid and l.client_id = coalesce(private.request_client_id(), '');
  if not found then
    raise exception 'This app logged no run with that id, and it can take back only a run it logged itself with log_manual_run.%', c_ask
      using errcode = 'MCPN1';
  end if;
  -- Also stops a new photo, comment or kudos until this commits.
  perform 1 from public.runs r where r.id = p_id and r.user_id = v_uid for update;
  if not found then
    if v_log.removed_at is null then
      raise exception 'That run is not in Threkir any more: it was deleted there, so there is nothing to undo.' using errcode = 'MCPN1';
    end if;
    return query select p_id, v_log.started_at, v_log.restorable_until, true;
    return;
  end if;
  v_refusal := private.manual_run_undo_refusal(p_id);
  if v_refusal is not null then
    raise exception '%', v_refusal || c_ask using errcode = 'MCPP1';
  end if;

  select c.allowed, c.retry_after_seconds into v_allowed, v_retry
    from public.check_rate_limit(v_uid, 'mcp_manual_run_undo_day', c_undos_a_day, 86400) c;
  if not v_allowed then
    v_retry := greatest(coalesce(v_retry, 0), 60);
    raise exception 'Connected apps can take back at most % runs a day; try again in %.',
      c_undos_a_day,
      case when v_retry >= 3600 then ceil(v_retry / 3600.0)::integer || ' hour(s)'
           else ceil(v_retry / 60.0)::integer || ' minute(s)' end
      using errcode = 'MCPL1';
  end if;

  if v_trash then
    v_until := private.put_in_trash(v_uid, 'run', p_id);
    if v_until is null then
      raise exception 'run % was not put in the trash', p_id;
    end if;
  else
    delete from public.runs r where r.id = p_id;
  end if;
  update private.mcp_logged_runs l set removed_at = now(), restorable_until = v_until where l.run_id = p_id;
  return query select p_id, v_log.started_at, v_until, false;
end;
$$;

create or replace function public.mcp_undoable_runs(p_run_ids uuid[])
returns table (run_id uuid)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_uid uuid;
begin
  begin
    v_uid := private.mcp_training_write_gate();
    perform private.mcp_require_page('manual_run_undo');
  exception when sqlstate 'MCPF1' then
    return;
  end;
  return query
    select r.id
      from public.runs r
      join private.mcp_logged_runs l on l.run_id = r.id and l.user_id = v_uid
       and l.client_id = coalesce(private.request_client_id(), '')
     where r.id = any (p_run_ids[1:100])
       and r.user_id = v_uid
       and private.manual_run_undo_refusal(r.id) is null;
end;
$$;

revoke execute on function public.mcp_undoable_runs(uuid[]) from public, anon, authenticated;
grant execute on function public.mcp_undoable_runs(uuid[]) to mcp_connector, service_role;

-- ─────────────────────────── Gym workouts ───────────────────────────

-- For a workout with a row in private.mcp_gym_workout_requests; the caller
-- checks whose.
create or replace function private.gym_workout_undo_refusal(p_workout_id uuid)
returns text
language sql
stable
security definer
set search_path = ''
as $$
  select case
    when q.restored_at is not null then
      'The runner restored this workout from Recently deleted, so it stays. You can ask the runner to approve deleting it with request_gym_workout_delete, or request_session_delete for a follow-along session, if those tools are offered; otherwise they can do it in Threkir.'
    when g.is_public then
      'The runner has shared this workout, so a connected app cannot remove it; the runner can delete it in Threkir.'
    when q.content_hash is distinct from private.gym_workout_content_hash(p_workout_id) then
      'This workout was edited since this app logged it, so removing it would lose the runner''s changes; the runner can delete it in Threkir.'
  end
    from public.gym_workouts g
    join private.mcp_gym_workout_requests q on q.workout_id = g.id and q.user_id = g.user_id
   where g.id = p_workout_id;
$$;

revoke execute on function private.gym_workout_undo_refusal(uuid) from public, anon, authenticated, service_role;

-- From 20280625100000_mcp_undo_manual_run.sql, asking gym_workout_undo_refusal.
create or replace function public.mcp_undo_gym_workout(p_id uuid)
returns table (id uuid, started_at timestamptz, restorable_until timestamptz)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.mcp_gym_log_write_gate();
  v_trash boolean := private.recently_deleted_enabled();
  v_until timestamptz;
  v_started timestamptz;
  v_refusal text;
begin
  if v_trash then
    perform 1 from public.user_profiles p where p.id = v_uid for share;
  end if;
  select g.started_at into v_started
    from public.gym_workouts g
    join private.mcp_gym_workout_requests q on q.workout_id = g.id and q.user_id = v_uid
      and q.client_id = private.request_client_id()
   where g.id = p_id and g.user_id = v_uid
     for update of g;
  if not found then
    raise exception 'This app logged no gym workout with that id, or it is removed already. A connected app can remove only a workout it logged itself; the runner deletes others in Threkir.'
      using errcode = 'MCPN1';
  end if;
  v_refusal := private.gym_workout_undo_refusal(p_id);
  if v_refusal is not null then
    raise exception '%', v_refusal using errcode = 'MCPP1';
  end if;

  if v_trash then
    v_until := private.put_in_trash(v_uid, 'gym_workout', p_id);
    if v_until is null then
      raise exception 'gym_workout % was not put in the trash', p_id;
    end if;
  else
    delete from public.gym_workouts g where g.id = p_id;
  end if;

  return query select p_id, v_started, v_until;
end;
$$;

-- A follow-along session is a gym workout too, and undone the same way.
create or replace function public.mcp_undoable_gym_workouts(p_workout_ids uuid[])
returns table (workout_id uuid)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_uid uuid;
begin
  begin
    v_uid := private.mcp_gym_log_write_gate();
  exception when sqlstate 'MCPF1' then
    return;
  end;
  return query
    select g.id
      from public.gym_workouts g
      join private.mcp_gym_workout_requests q on q.workout_id = g.id and q.user_id = v_uid
       and q.client_id = private.request_client_id()
     where g.id = any (p_workout_ids[1:100])
       and g.user_id = v_uid
       and private.gym_workout_undo_refusal(g.id) is null;
end;
$$;

revoke execute on function public.mcp_undoable_gym_workouts(uuid[]) from public, anon, authenticated;
grant execute on function public.mcp_undoable_gym_workouts(uuid[]) to mcp_connector, service_role;
