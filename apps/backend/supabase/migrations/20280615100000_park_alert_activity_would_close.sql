-- /admin/park-alerts/activity lists what the sweep would have closed
-- (issue #1647, decisions § 3344).
--
-- With park_course_alert_close off, close_park_courses_for_alerts only stamps
-- park_course_nps_alerts.close_ready_at (decisions § 3268), and the check
-- before turning the flag on was a SQL query. admin_park_alert_activity now
-- answers two more keys:
--
--   * close_enabled: whether park_course_alert_close is on.
--   * would_close: the flags stamped in the period that no closure is tied
--     to, each with its alert, its course and the trail the alert closes.
--     A flag that did close its course has a park_course_alert_closures row
--     and is in `changes` instead.
--
-- Locks (docs/backend/migration_locks.md): one function replaced; no table
-- is altered.

create or replace function public.admin_park_alert_activity(p_days integer default 30)
returns jsonb
language plpgsql
stable
security definer
set search_path = public, private, pg_temp
as $$
declare
  v_since timestamptz;
begin
  if not private.is_admin(auth.uid()) then
    raise exception 'admin_park_alert_activity: not authorized' using errcode = '42501';
  end if;
  if p_days is null or p_days not between 1 and 365 then
    raise exception 'admin_park_alert_activity: days must be 1 to 365' using errcode = '22023';
  end if;
  v_since := now() - make_interval(days => p_days);

  return jsonb_build_object(
    'reopen_enabled', coalesce(
      (select f.enabled from private.feature_flags f where f.name = 'park_course_alert_reopen'), false),
    'close_enabled', coalesce(
      (select f.enabled from private.feature_flags f where f.name = 'park_course_alert_close'), false),
    'outcomes', (
      select jsonb_build_object(
               'closed', count(*) filter (where t.outcome = 'closed'),
               'dismissed', count(*) filter (where t.outcome = 'dismissed'),
               'reviewed', count(*) filter (where t.outcome = 'reviewed'),
               'waiting', count(*) filter (where t.outcome = 'waiting'),
               'ambiguous', count(*) filter (where t.outcome = 'ambiguous'))
        from (
          select case
                   -- Neither the course nor a trail it walks is named, or the
                   -- wording leaves it open: only a person can tell.
                   when a.review_status = 'pending' and a.match not in ('named', 'trail') then 'ambiguous'
                   when a.review_status = 'pending' then 'waiting'
                   when a.review_status = 'dismissed' then 'dismissed'
                   -- One closure files every waiting flag on its course.
                   when exists (select 1 from park_course_alert_closures c
                                 where c.flag_id = a.id
                                    or (c.park_course_id = a.park_course_id and c.created_at = a.reviewed_at))
                     then 'closed'
                   else 'reviewed'
                 end as outcome
            from park_course_nps_alerts a
           where a.first_seen_at >= v_since
        ) t),
    'changes', (
      select coalesce(jsonb_agg(jsonb_build_object(
               'id', s.id, 'at', s.created_at, 'action', s.action,
               'source', case
                 when a.id is not null then 'alert'
                 when s.note like 'Closed automatically: %' then 'failing_runs'
                 when s.note like 'Seasonal closure%' or s.note = 'Closure with no reopening date yet.' then 'season'
                 else 'other'
               end,
               'note', s.note, 'alert_title', a.title, 'url', a.url,
               'course_name', gs.name, 'course_slug', pc.slug,
               'park_name', pk.name, 'park_slug', pk.slug, 'region_code', pk.region_code
             ) order by s.created_at desc, s.id desc), '[]'::jsonb)
        from park_course_status_actions s
        join park_courses pc on pc.id = s.park_course_id
        join parks pk on pk.id = pc.park_id
        join global_segments gs on gs.id = pc.global_segment_id
        left join park_course_alert_closures c on s.id in (c.close_action_id, c.reopen_action_id)
        left join park_course_nps_alerts a on a.id = c.flag_id
       where s.actor_id is null and s.created_at >= v_since),
    'held', (
      select coalesce(jsonb_agg(jsonb_build_object(
               'id', c.id, 'at', c.ready_at, 'reason', c.ready_reason, 'reopens_on', c.reopens_on,
               'alert_title', a.title, 'url', a.url,
               'course_name', gs.name, 'course_slug', pc.slug,
               'park_name', pk.name, 'park_slug', pk.slug, 'region_code', pk.region_code
             ) order by c.ready_at desc, c.id desc), '[]'::jsonb)
        from park_course_alert_closures c
        join park_course_nps_alerts a on a.id = c.flag_id
        join park_courses pc on pc.id = c.park_course_id
        join parks pk on pk.id = pc.park_id
        join global_segments gs on gs.id = pc.global_segment_id
       where c.reopen_action_id is null and c.ready_at >= v_since),
    'would_close', (
      select coalesce(jsonb_agg(jsonb_build_object(
               'id', a.id, 'at', a.close_ready_at, 'matched_trail', a.matched_trail,
               'alert_title', a.title, 'url', a.url,
               'course_name', gs.name, 'course_slug', pc.slug,
               'park_name', pk.name, 'park_slug', pk.slug, 'region_code', pk.region_code
             ) order by a.close_ready_at desc, a.id desc), '[]'::jsonb)
        from park_course_nps_alerts a
        join park_courses pc on pc.id = a.park_course_id
        join parks pk on pk.id = pc.park_id
        join global_segments gs on gs.id = pc.global_segment_id
       where a.close_ready_at >= v_since
         and not exists (select 1 from park_course_alert_closures c where c.flag_id = a.id))
  );
end;
$$;

comment on function public.admin_park_alert_activity(integer) is
  'For app admins (42501 otherwise): over the last p_days, the status changes made with no actor (changes), the '
  'reopenings recorded while park_course_alert_reopen was off (held), the flags close_park_courses_for_alerts '
  'stamped without closing a course (would_close), whether each of the two flags is on, and how the alert flags '
  'first seen in the period stand now (outcomes; one flag per course an alert may affect) (decisions § 3207, § 3344).';

revoke execute on function public.admin_park_alert_activity(integer) from public, anon;
grant execute on function public.admin_park_alert_activity(integer) to authenticated;
