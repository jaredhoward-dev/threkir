-- A connected app asks to delete one of the runner's runs, and the runner's
-- answer in Threkir is what moves it to Recently deleted (issue #1684 "Safety
-- design" 2 to 4, P4.3; decisions § 3281).
--
-- It uses public.change_requests as a gym workout's delete does
-- (20280430100000) and the run's kind from 20280510100000: its 24 hours, the
-- run's fingerprint (so a run changed since the app asked is left alone), its
-- lock, and the trigger on runs that keeps the applied delete for its undo.
--
--   * public.mcp_request_run_delete(p_run_id, p_request_id): behind
--     `mcp_own_data_write`, the runner's "edit" level for the app, and both
--     `recently_deleted` and `recently_deleted_runs`, so no app can ask for a
--     delete that could not be undone. Only a run the app's reads give it
--     (private.mcp_source_hidden), and not one still being recorded.
--   * The approval goes through private.put_in_trash, as a delete in the app
--     does (20280501100000): the run and what hangs off it leave public.runs
--     in the same transaction, so every list, total and public page loses it
--     at once. The runner's undo is public.restore_deleted_item.
--   * A day's deleted runs have their own limit of 10, apart from the 20 other
--     deletes.
--   * The app may not read titles or notes, so the reply names the run by its
--     id and start. The title is in the request for the runner's eyes only.
--
-- Replaced, each from its latest definition (20280430100000):
-- private.store_change_request (the runs' own daily limit),
-- public.list_change_requests and public.answer_change_request (a run's
-- delete also needs `recently_deleted_runs`).
--
-- SQLSTATEs as there: MCPV1 refused as asked, MCPN1 no such item, MCPF1 switched
-- off or not allowed, MCPL1 a limit.
--
-- Lock: functions only (docs/backend/migration_locks.md).

set local lock_timeout = '5s';

-- From 20280430100000, plus a day's limit of its own for deleted runs.
create or replace function private.store_change_request(p_request public.change_requests)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  c_edits_a_day constant integer := 50;
  c_deletes_a_day constant integer := 20;
  c_run_deletes_a_day constant integer := 10;
  c_max_waiting constant integer := 5;
  v_id uuid;
  v_run_delete constant boolean := p_request.action = 'delete' and p_request.item_kind = 'run';
  v_max integer := case when p_request.action = 'edit' then c_edits_a_day when v_run_delete then c_run_deletes_a_day else c_deletes_a_day end;
  v_allowed boolean;
  v_retry integer;
begin
  delete from public.change_requests c
   where c.user_id = p_request.user_id and c.client_id = private.request_client_id()
     and c.item_kind = p_request.item_kind and c.item_id = p_request.item_id and c.status = 'waiting';
  if (select count(*) from public.change_requests c
       where c.user_id = p_request.user_id and c.status = 'waiting'
         and c.created_at > now() - private.change_request_answer_window()) >= c_max_waiting then
    raise exception 'The runner already has % changes from connected apps waiting for their answer, the most there can be. They can answer them in Threkir, under Waiting for you.',
      c_max_waiting using errcode = 'MCPL1';
  end if;

  if p_request.action = 'edit' then
    select c.allowed, c.retry_after_seconds into v_allowed, v_retry
      from public.check_rate_limit(p_request.user_id, 'mcp_own_edit_request_day', c_edits_a_day, 86400) c;
  elsif v_run_delete then
    select c.allowed, c.retry_after_seconds into v_allowed, v_retry
      from public.check_rate_limit(p_request.user_id, 'mcp_run_delete_request_day', c_run_deletes_a_day, 86400) c;
  else
    select c.allowed, c.retry_after_seconds into v_allowed, v_retry
      from public.check_rate_limit(p_request.user_id, 'mcp_own_delete_request_day', c_deletes_a_day, 86400) c;
  end if;
  if not v_allowed then
    v_retry := greatest(coalesce(v_retry, 0), 60);
    raise exception 'Connected apps can ask for at most % % a day; try again in %.',
      v_max, case when p_request.action = 'edit' then 'edits' when v_run_delete then 'deleted runs' else 'deletes' end,
      case when v_retry >= 3600 then ceil(v_retry / 3600.0)::integer || ' hour(s)'
           else ceil(v_retry / 60.0)::integer || ' minute(s)' end
      using errcode = 'MCPL1';
  end if;

  insert into public.change_requests (
    user_id, client_id, request_id, payload_hash, item_kind, item_id, item_name, item_date, action, before, after, fingerprint)
  values (
    p_request.user_id, private.request_client_id(), p_request.request_id, p_request.payload_hash, p_request.item_kind,
    p_request.item_id, p_request.item_name, p_request.item_date, p_request.action, p_request.before, p_request.after,
    p_request.fingerprint)
  returning id into v_id;
  return private.change_request_reply(v_id, false);
end;
$$;

-- From 20280430100000; a run's delete is listed only while runs have Recently deleted.
create or replace function public.list_change_requests()
returns table (
  id uuid,
  app_name text,
  item_kind text,
  item_id uuid,
  item_name text,
  item_date timestamptz,
  action text,
  before jsonb,
  after jsonb,
  status text,
  created_at timestamptz,
  expires_at timestamptz
)
language plpgsql
stable
security definer
set search_path = ''
as $$
#variable_conflict use_column
declare
  v_uid uuid := private.change_request_caller('list_change_requests');
  v_trash boolean := private.recently_deleted_enabled();
  v_run_trash boolean := private.recently_deleted_runs_enabled();
begin
  return query
  select c.id, private.connected_app_name(v_uid, c.client_id), c.item_kind, c.item_id, c.item_name, c.item_date,
         c.action, c.before, c.after, c.status, c.created_at, private.change_request_expires_at(c)
    from public.change_requests c
   where c.user_id = v_uid
     and c.status in ('waiting', 'applied')
     and private.change_request_expires_at(c) > now()
     and (c.status = 'applied' or private.change_request_app_may(c.client_id))
     and case when c.action = 'delete' then v_trash and (c.item_kind <> 'run' or v_run_trash)
              when c.status = 'applied' then c.applied_fingerprint = private.change_item_fingerprint(c)
              else true end
   order by c.created_at desc, c.id
   limit 100;
end;
$$;

-- From 20280430100000; a run's delete also needs the runs' own switch, which
-- private.put_in_trash leaves to its caller.
create or replace function public.answer_change_request(p_id uuid, p_approve boolean)
returns text
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.change_request_caller('answer_change_request');
  v_request public.change_requests;
  v_original jsonb;
begin
  if p_approve is null then
    raise exception 'answer_change_request: say yes or no' using errcode = 'invalid_parameter_value';
  end if;
  -- mcp_log_gym_workout's own lock, taken first as it takes it, so an app cannot
  -- log a workout between the check for an overlap and the change.
  perform pg_advisory_xact_lock(hashtextextended('mcp_log_gym_workout:' || v_uid, 0));
  perform private.lock_change_requests(v_uid);
  select c.* into v_request from public.change_requests c where c.id = p_id and c.user_id = v_uid;
  perform private.lock_change_item(v_request);
  select c.* into v_request
    from public.change_requests c
   where c.id = p_id and c.user_id = v_uid and c.status = 'waiting'
     for update;
  if not found then
    return 'not_found';
  end if;
  if private.change_request_expires_at(v_request) <= now() then
    return 'expired';
  end if;
  if not p_approve then
    perform private.close_change_request(p_id, 'refused');
    return 'refused';
  end if;
  if not private.change_request_app_may(v_request.client_id) then
    perform private.close_change_request(p_id, 'refused');
    return 'not_found';
  end if;
  if v_request.fingerprint is distinct from private.change_item_fingerprint(v_request) then
    perform private.close_change_request(p_id, 'stale');
    return 'stale';
  end if;

  if v_request.action = 'delete' then
    perform private.require_recently_deleted();
    if v_request.item_kind = 'run' and not private.recently_deleted_runs_enabled() then
      raise exception 'recently deleted is not switched on for runs' using errcode = 'feature_not_supported';
    end if;
    -- First, because the item's deletion drops the requests still waiting on it.
    update public.change_requests c set status = 'applied', answered_at = now() where c.id = p_id;
    if private.put_in_trash(v_uid, v_request.item_kind, v_request.item_id) is null then
      raise exception 'answer_change_request: % was not put in the trash', v_request.item_id;
    end if;
    return 'applied';
  end if;

  v_original := private.apply_change_edit(v_request);
  if v_original is null then
    perform private.close_change_request(p_id, 'stale');
    return 'stale';
  end if;
  update public.change_requests c
     set status = 'applied', answered_at = now(), original = v_original,
         applied_fingerprint = private.change_item_fingerprint(v_request)
   where c.id = p_id;
  return 'applied';
end;
$$;

create or replace function public.mcp_request_run_delete(p_run_id uuid, p_request_id text)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.mcp_own_data_write_gate();
  v_request public.change_requests;
  v_run public.runs;
  v_id uuid;
begin
  perform private.mcp_require_level('edit');
  v_request.request_id := p_request_id;
  v_request.payload_hash := encode(sha256(convert_to('run delete' || coalesce(p_run_id::text, ''), 'UTF8')), 'hex');
  v_id := private.find_change_request(v_uid, v_request.request_id, v_request.payload_hash);
  if v_id is not null then
    return private.change_request_reply(v_id, true);
  end if;
  if not (private.recently_deleted_enabled() and private.recently_deleted_runs_enabled()) then
    raise exception 'Recently deleted is not switched on for this runner''s runs, so a delete could not be undone and a connected app cannot ask for one. The runner can delete the run in Threkir.'
      using errcode = 'MCPF1';
  end if;

  perform pg_advisory_xact_lock(hashtext('achievements:' || v_uid::text));
  select r.* into v_run
    from public.runs r
   where r.id = p_run_id and r.user_id = v_uid
     and not private.mcp_source_hidden(r.source)
     and (r.metadata -> 'in_progress') is distinct from 'true'::jsonb
     for update;
  if not found then
    raise exception 'The runner has no finished run of their own that a connected app can read with that id; take it from list_recent_runs.' using errcode = 'MCPN1';
  end if;

  v_request.user_id := v_uid;
  v_request.item_kind := 'run';
  v_request.item_id := v_run.id;
  v_request.item_name := left(nullif(btrim(v_run.metadata ->> 'title'), ''), 120);
  v_request.item_date := v_run.started_at;
  v_request.action := 'delete';
  -- What goes with the run is counted for the runner's card, and only what
  -- there is some of. The app's reply holds none of it.
  v_request.before := jsonb_build_object(
    'title', v_run.metadata -> 'title', 'started_at', v_run.started_at, 'duration_s', v_run.duration_s,
    'distance_m', v_run.distance_m, 'activity_type', v_run.activity_type)
    || jsonb_strip_nulls(jsonb_build_object(
         'photo_count', nullif((select count(*) from public.run_photos p where p.run_id = v_run.id), 0),
         'comment_count', nullif((select count(*) from public.run_comments c where c.run_id = v_run.id), 0),
         'kudos_count', nullif((select count(*) from public.run_kudos k where k.run_id = v_run.id), 0)));
  v_request.fingerprint := private.change_item_fingerprint(v_request);
  return private.store_change_request(v_request);
end;
$$;

revoke execute on function public.mcp_request_run_delete(uuid, text) from public, anon, authenticated;
grant execute on function public.mcp_request_run_delete(uuid, text) to mcp_connector, service_role;
