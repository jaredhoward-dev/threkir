-- An import announces no record and no badge, last week's runs included
-- (issue #1638, decisions § 3690, replacing part of § 2266 and § 3209).
--
-- Both announcements went by age: a run under seven days old was news whoever
-- wrote it. An archive or a health store can arrive newest first, so each of last
-- week's runs was compared with an empty history and announced, in the app, by
-- push and by email, as a record or a first badge the runner had held for years.
--
-- private.run_is_news says what may be announced: a run that is no import, as
-- before, and one a linked Strava account delivers as it happens. Two facts the
-- database holds tell the second from a sync that fills the history. Strava's
-- own notice of the activity leaves a webhook_events row before the run is
-- written, on both receivers, whatever the sync is doing. And a sync that had
-- reached its end in the last seven days is only catching up, oldest first, over
-- a history already held, when a run started after that end. Either way the run
-- is under seven days old and no later Strava run is on the account, so an
-- activity added to Strava late stays quiet.
-- Everything is still earned, logged and counted.
--
-- Rejected: a mark in runs.metadata set by the worker, which would announce
-- nothing until the worker was released too.
--
-- Locks (docs/backend/migration_locks.md): function DDL only.
set search_path = public, extensions;

create or replace function private.run_is_news(
  p_user_id uuid, p_source text, p_metadata jsonb, p_started_at timestamptz, p_external_id text
)
returns boolean
language sql
stable
set search_path = public, pg_temp
as $$
  select case
    when not private.run_is_import(p_source, p_metadata) then true
    when p_source is distinct from 'strava' or coalesce(p_metadata ? 'restored_at', false)
      or p_started_at < now() - interval '7 days' then false
    else exists (
        select 1 from integrations i
         where i.user_id = p_user_id
           and i.provider = 'strava'
           and i.disconnected_at is null
           and (
             (i.last_sync_at < p_started_at and i.last_sync_at > now() - interval '7 days')
             or exists (
               select 1 from webhook_events w
                where w.provider = 'strava'
                  and w.event_id collate "C" > i.external_id || ':' || substr(p_external_id, 8) || ':create:'
                  and w.event_id collate "C" < i.external_id || ':' || substr(p_external_id, 8) || ':create;'
                  and p_external_id like 'strava:%'
             )
           )
      )
      and not exists (
        select 1 from runs r
         where r.user_id = p_user_id
           and r.source = 'strava'
           and r.started_at > p_started_at
      )
  end;
$$;

comment on function private.run_is_news(uuid, text, jsonb, timestamptz, text) is
  'Whether a run may be announced as a record or a badge: recorded here, or delivered by a linked Strava account as '
  'it happened. Never an import filling a history. 20280817100300.';

revoke execute on function private.run_is_news(uuid, text, jsonb, timestamptz, text) from public, anon, authenticated;

create or replace function public.trigger_award_achievements_runs()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_user_id uuid;
  v_quiet boolean := false;
begin
  -- Quiet when the statement holds no run that is news (private.run_is_news).
  if tg_op <> 'DELETE' then
    select coalesce(
             not bool_or(private.run_is_news(n.user_id, n.source, n.metadata, n.started_at, n.external_id)),
             false)
      into v_quiet
      from new_runs n;
  end if;
  perform set_config('threkir.quiet_achievements', case when v_quiet then 'on' else '' end, true);

  if tg_op = 'INSERT' then
    for v_user_id in select distinct user_id from new_runs loop
      perform award_achievements_for_user(v_user_id);
    end loop;
  elsif tg_op = 'UPDATE' then
    for v_user_id in
      select u.user_id
      from (
        select n.user_id
        from new_runs n
        join old_runs o on o.id = n.id
        where (n.distance_m, n.source, n.is_dnf, n.user_id, n.activity_type)
          is distinct from (o.distance_m, o.source, o.is_dnf, o.user_id, o.activity_type)
        union
        select o.user_id
        from old_runs o
        join new_runs n on n.id = o.id
        where (n.distance_m, n.source, n.is_dnf, n.user_id, n.activity_type)
          is distinct from (o.distance_m, o.source, o.is_dnf, o.user_id, o.activity_type)
      ) u
    loop
      perform award_achievements_for_user(v_user_id);
    end loop;
  else
    for v_user_id in select distinct user_id from old_runs loop
      perform award_achievements_for_user(v_user_id);
    end loop;
  end if;
  return null;
end;
$function$
;
create or replace function private.record_personal_record_improvements(p_user uuid, p_before jsonb)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  with improved as (
    insert into personal_record_improvements
      (user_id, run_id, distance, best_time_s, previous_time_s, achieved_at)
    select
      pr.user_id, pr.run_id, pr.distance, pr.best_time_s,
      (p_before ->> pr.distance)::integer, pr.achieved_at
    from personal_records pr
    where pr.user_id = p_user
      and pr.run_id is not null
      and (
        not (p_before ? pr.distance)
        or pr.best_time_s < (p_before ->> pr.distance)::integer
      )
    on conflict (run_id, distance) do nothing
    returning run_id, achieved_at
  )
  insert into notifications (user_id, kind, run_id, activity_kind, activity_id)
  select p_user, 'personal_record', i.run_id, 'run', i.run_id
  from (select distinct run_id from improved where achieved_at >= now() - interval '7 days') i
  join runs r on r.id = i.run_id
   and private.run_is_news(r.user_id, r.source, r.metadata, r.started_at, r.external_id)
  -- The CTE's rows are not visible to this scan, so it sees only what was
  -- recorded before this statement.
  where not exists (
    select 1 from personal_record_improvements prior where prior.run_id = i.run_id
  );
end;
$function$
;
