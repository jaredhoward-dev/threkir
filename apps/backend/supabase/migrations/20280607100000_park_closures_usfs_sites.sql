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
-- Locks (docs/backend/migration_locks.md): one flag row and two function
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
    join park_courses pc on pc.park_id = pk.id and pc.status <> 'closed'
    join global_segments gs on gs.id = pc.global_segment_id
   where pk.is_active and pk.agency = 'usfs'
     and pk.centroid_lat is not null and pk.centroid_lng is not null
     and coalesce(
       (select f.enabled from private.feature_flags f where f.name = 'park_closures_usfs_sites'), false)
   group by pk.id, pk.name, pk.centroid_lat, pk.centroid_lng
   order by pk.name;
$$;

comment on function public.park_usfs_sweep_targets() is
  'The active Forest Service parks with a course that is not closed, each with its centroid and courses, for the '
  'closures sweep''s Forest Service source. Empty while the park_closures_usfs_sites flag is off (decisions § 3277).';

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
