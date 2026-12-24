-- Park closures: the Forest Service recreation-site status as a second source
-- for the daily sweep (issue #1647, decisions § 3277).
--
-- The sweep reads the Forest Service's public Recreation Opportunities layer
-- for each active Forest Service park with a course and flags a course for
-- review when a site near it is marked closed. It records into the same table
-- and the same review queue as an NPS alert, and never closes a course.
--
-- Default off: park_usfs_sweep_targets returns nothing until the
-- park_closures_usfs_sites flag is on (apps/backend/ops/prod_config.json), so
-- the sweep asks the Forest Service nothing before then.
--
-- A course an admin closes from one of its flags is settled as an NPS one is:
-- it stays in the source's read, and settle_park_alert_closures takes a
-- Forest Service park, so the course reopens (or, with the
-- park_course_alert_reopen flag off, is recorded as ready to) once the site
-- has been off the closed list for three days and three reads.
--
-- Locks (docs/backend/migration_locks.md): one flag row and three function
-- definitions; no table is altered.

insert into private.feature_flags (name, enabled)
values ('park_closures_usfs_sites', false)
on conflict (name) do nothing;

create function public.park_usfs_sweep_targets()
returns table (park_id uuid, name text, centroid_lat double precision, centroid_lng double precision, courses jsonb)
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  select pk.id, pk.name, pk.centroid_lat, pk.centroid_lng,
         jsonb_agg(jsonb_build_object('id', pc.id, 'name', gs.name, 'trail_names', pc.trail_names) order by pc.slug)
    from parks pk
    join park_courses pc on pc.park_id = pk.id
    join global_segments gs on gs.id = pc.global_segment_id
   where pk.is_active and pk.agency = 'usfs'
     -- A course closed for one of the source's alerts stays in the read, so
     -- the sweep sees the site reopen (park_alert_watch_targets does the
     -- same for an NPS park).
     and (pc.status <> 'closed'
          or exists (select 1 from park_course_alert_closures c
                      where c.park_course_id = pc.id and private.park_alert_closure_open(c.id)))
     and pk.centroid_lat is not null and pk.centroid_lng is not null
     and coalesce(
       (select f.enabled from private.feature_flags f where f.name = 'park_closures_usfs_sites'), false)
   group by pk.id, pk.name, pk.centroid_lat, pk.centroid_lng
   order by pk.name;
$$;

comment on function public.park_usfs_sweep_targets() is
  'The active Forest Service parks, each with its centroid and its courses that are not closed or are closed for an '
  'alert nobody has acted on since, for the closures sweep''s Forest Service source. Empty while the park_closures_usfs_sites flag is off (decisions § 3277).';

revoke execute on function public.park_usfs_sweep_targets() from public, anon, authenticated;
grant execute on function public.park_usfs_sweep_targets() to service_role;

-- The same body as 20280411100000, with one change: a Forest Service park may
-- record flags too.
create or replace function public.record_park_nps_alerts(
  p_park_id uuid,
  p_flags jsonb,
  p_seen_alert_ids text[]
)
returns table (created integer, seen integer, gone integer)
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_flag jsonb;
  v_created integer := 0;
  v_seen integer := 0;
  v_gone integer := 0;
  v_row record;
begin
  if jsonb_typeof(p_flags) is distinct from 'array' or p_seen_alert_ids is null then
    raise exception 'record_park_nps_alerts: flags must be a list and the seen ids given' using errcode = '22023';
  end if;
  if not exists (select 1 from parks where id = p_park_id and agency in ('nps', 'usfs')) then
    raise exception 'record_park_nps_alerts: % is not a park a closure source reads', p_park_id using errcode = '22023';
  end if;
  if exists (
    select 1 from jsonb_array_elements(p_flags) f
     where not exists (select 1 from park_courses pc
                        where pc.id = (f ->> 'course_id')::uuid and pc.park_id = p_park_id)
  ) then
    raise exception 'record_park_nps_alerts: a flag names a course outside the park' using errcode = '22023';
  end if;
  if exists (
    select 1 from jsonb_array_elements(p_flags) f
     where not (f ->> 'alert_id' = any (p_seen_alert_ids))
  ) then
    raise exception 'record_park_nps_alerts: a flag names an alert the sweep did not see' using errcode = '22023';
  end if;

  for v_flag in select * from jsonb_array_elements(p_flags) loop
    insert into park_course_nps_alerts as a
      (park_course_id, alert_id, category, title, description, url, match, matched_trail, matched_text)
    values (
      (v_flag ->> 'course_id')::uuid, v_flag ->> 'alert_id', coalesce(v_flag ->> 'category', ''),
      v_flag ->> 'title', coalesce(v_flag ->> 'description', ''), nullif(v_flag ->> 'url', ''), v_flag ->> 'match',
      nullif(v_flag ->> 'matched_trail', ''), nullif(v_flag ->> 'matched_text', '')
    )
    on conflict (park_course_id, alert_id) do update set
      category = excluded.category,
      title = excluded.title,
      description = excluded.description,
      url = excluded.url,
      match = excluded.match,
      matched_trail = excluded.matched_trail,
      matched_text = excluded.matched_text,
      last_seen_at = now(),
      gone_at = null,
      review_status = case
        when (a.title, a.description, a.category) is distinct from
             (excluded.title, excluded.description, excluded.category) then 'pending'
        else a.review_status
      end,
      reviewed_by = case
        when (a.title, a.description, a.category) is distinct from
             (excluded.title, excluded.description, excluded.category) then null
        else a.reviewed_by
      end,
      reviewed_at = case
        when (a.title, a.description, a.category) is distinct from
             (excluded.title, excluded.description, excluded.category) then null
        else a.reviewed_at
      end
    returning (xmax = 0) as inserted into v_row;
    if v_row.inserted then
      v_created := v_created + 1;
    else
      v_seen := v_seen + 1;
    end if;
  end loop;

  update park_course_nps_alerts a
     set gone_at = now()
    from park_courses pc
   where pc.id = a.park_course_id
     and pc.park_id = p_park_id
     and a.gone_at is null
     and not (a.alert_id = any (p_seen_alert_ids));
  get diagnostics v_gone = row_count;

  return query select v_created, v_seen, v_gone;
end;
$$;

revoke execute on function public.record_park_nps_alerts(uuid, jsonb, text[]) from public, anon, authenticated;
grant execute on function public.record_park_nps_alerts(uuid, jsonb, text[]) to service_role;

-- The same body as 20280422140000, with two changes: a Forest Service park is
-- settled too, and its reopening note names the Forest Service.
create or replace function public.settle_park_alert_closures(
  p_park_id uuid,
  p_seen_alert_ids text[],
  p_complete boolean,
  p_alerts jsonb
)
returns table (reopened integer, would_reopen integer)
language plpgsql
security definer
set search_path = public, private, pg_temp
as $$
declare
  v_enabled boolean := coalesce(
    (select f.enabled from private.feature_flags f where f.name = 'park_course_alert_reopen'), false);
  v_today date;
  v_agency text;
  v_row record;
  v_reason text;
  v_action bigint;
  v_reopened integer := 0;
  v_would integer := 0;
begin
  if p_seen_alert_ids is null or p_complete is null or jsonb_typeof(p_alerts) is distinct from 'array' then
    raise exception 'settle_park_alert_closures: the seen ids, whether the read was complete and the alerts are required'
      using errcode = '22023';
  end if;
  select (now() at time zone p.timezone)::date, p.agency into v_today, v_agency
    from parks p where p.id = p_park_id and p.agency in ('nps', 'usfs') and p.is_active;
  if not found then
    raise exception 'settle_park_alert_closures: % is not an active park a closure source reads', p_park_id
      using errcode = '22023';
  end if;

  update park_course_nps_alerts a
     set title = n.title, description = n.description, category = n.category,
         review_status = 'pending', reviewed_by = null, reviewed_at = null
    from park_courses pc,
         (select distinct on (x ->> 'id') x ->> 'id' as id, x ->> 'title' as title,
                 coalesce(x ->> 'description', '') as description, coalesce(x ->> 'category', '') as category
            from jsonb_array_elements(p_alerts) x order by x ->> 'id') n
   where pc.id = a.park_course_id and pc.park_id = p_park_id
     and n.id = a.alert_id
     and (a.title, a.description, a.category) is distinct from (n.title, n.description, n.category)
     and exists (select 1 from park_course_alert_closures c
                  where c.flag_id = a.id and private.park_alert_closure_open(c.id));

  -- A listed alert is listed whatever else the read missed.
  update park_course_nps_alerts a
     set missing_since = null, missing_reads = 0
    from park_courses pc
   where pc.id = a.park_course_id and pc.park_id = p_park_id
     and a.missing_since is not null
     and a.alert_id = any (p_seen_alert_ids);

  if not p_complete then
    return query select 0, 0;
    return;
  end if;

  update park_course_nps_alerts a
     set missing_since = coalesce(a.missing_since, now()), missing_reads = a.missing_reads + 1
    from park_courses pc
   where pc.id = a.park_course_id and pc.park_id = p_park_id
     and not (a.alert_id = any (p_seen_alert_ids));

  for v_row in
    select c.id, c.park_course_id
      from park_course_alert_closures c
      join park_courses pc on pc.id = c.park_course_id
     where pc.park_id = p_park_id and pc.status = 'closed' and c.reopen_action_id is null
     order by c.park_course_id, c.id
  loop
    -- admin_set_park_course_status takes the same row lock, so what follows
    -- reads the course after any admin action that landed first.
    perform 1 from park_courses pc where pc.id = v_row.park_course_id and pc.status = 'closed' for update;
    continue when not found;

    v_reason := null;
    select case
             when private.park_alert_ended(a.missing_since, a.missing_reads) then 'alert_ended'
             -- The day is gone once the alert's text changes (the trigger).
             -- An alert that is listed but could not be read may have changed.
             when c.reopens_on <= v_today and a.review_status <> 'pending'
                  and (not (a.alert_id = any (p_seen_alert_ids))
                       or exists (select 1 from jsonb_array_elements(p_alerts) x where x ->> 'id' = a.alert_id))
               then 'end_date'
           end
      into v_reason
      from park_course_alert_closures c
      join park_course_nps_alerts a on a.id = c.flag_id
      join park_course_status_actions s on s.id = c.close_action_id
      join park_courses pc on pc.id = c.park_course_id
     where c.id = v_row.id
       -- Nobody and nothing has closed or reopened the course since.
       and not exists (select 1 from park_course_status_actions later
                        where later.park_course_id = pc.id and later.id > s.id)
       -- No report was open when it closed, and none has come in.
       and s.reports_resolved = 0
       and not exists (select 1 from reports r
                        where r.target_kind = 'park_course' and r.target_id = pc.id and r.status = 'pending')
       -- Not in a season, by the stored state and by the closures themselves
       -- (the stored state can be an hour behind).
       and pc.season_reopens_on is null
       and not pc.season_open_ended
       and private.park_course_season_reopens_on(pc.seasonal_closures, v_today) is null
       -- Seasonal by an operator's hand, with no dates to say when it ends.
       and (s.status_before = 'open' or jsonb_array_length(pc.seasonal_closures) > 0)
       -- No other alert on the course still stands, unless an admin said it
       -- does not affect it.
       and not exists (
         select 1 from park_course_nps_alerts o
          where o.park_course_id = pc.id and o.id <> a.id
            and o.review_status <> 'dismissed'
            and not private.park_alert_ended(o.missing_since, o.missing_reads));
    continue when v_reason is null;

    if not v_enabled then
      update park_course_alert_closures c
         set ready_at = now(), ready_reason = v_reason
       where c.id = v_row.id and c.ready_at is null;
      v_would := v_would + 1;
      continue;
    end if;

    update park_courses pc
       set status = 'open', status_note = null, status_checked_at = now()
     where pc.id = v_row.park_course_id;

    insert into park_course_status_actions
      (park_course_id, course_slug, actor_id, action, status_before, note, reports_resolved)
    select pc.id, pc.slug, null, 'reopen', 'closed',
           case when v_agency = 'usfs' then 'Forest Service closure' else 'NPS alert' end
             || case v_reason when 'alert_ended' then ' ended: ' else '''s end date passed: ' end
             || a.title,
           0
      from park_course_alert_closures c
      join park_courses pc on pc.id = c.park_course_id
      join park_course_nps_alerts a on a.id = c.flag_id
     where c.id = v_row.id
    returning id into v_action;

    update park_course_alert_closures c
       set ready_at = coalesce(c.ready_at, now()), ready_reason = v_reason, reopen_action_id = v_action
     where c.id = v_row.id;
    v_reopened := v_reopened + 1;
  end loop;

  return query select v_reopened, v_would;
end;
$$;

comment on function public.settle_park_alert_closures(uuid, text[], boolean, jsonb) is
  'Called by park-closures-sweep after it reads one park''s alerts. Stores the listed text of each alert tied to '
  'a closure (a change sends it back to review and drops the recorded reopening day). Counts how long each alert has '
  'been off the feed (only a complete read counts), then reopens each course closed for an alert that is over: off the feed '
  'for three days and three reads, or past its recorded reopening day on the park''s calendar. Holds a course '
  'with a later status change, a report, a season or another standing alert. Logs the reopening with a null '
  'actor. With the park_course_alert_reopen flag off it only records ready_at (decisions § 3207). Takes a National '
  'Park Service or a Forest Service park (decisions § 3277).';

revoke execute on function public.settle_park_alert_closures(uuid, text[], boolean, jsonb) from public, anon, authenticated;
grant execute on function public.settle_park_alert_closures(uuid, text[], boolean, jsonb) to service_role;
