-- Close a course for an NPS alert that leaves nothing to weigh (issue #1647,
-- decisions § 3254).
--
-- Until now every alert that matched a course waited at /admin/park-alerts
-- for a person. The sweep (park-closures-sweep/close.ts) now picks out the
-- few whose words settle it: a trail the course walks is what a sentence
-- closes, whole; the alert is filed as a Park Closure; the title or that
-- sentence gives a date; neither speaks of a closure still to come.
--
--   * park_course_nps_alerts.close_ready_at: when a sweep first found the
--     flag closes its course.
--   * close_park_courses_for_alerts(park, closes): called by the sweep after
--     record_park_nps_alerts with the (course, alert) pairs its rule passed.
--     It checks what the database can see again (the flag is this park's, a
--     whole-trail match, a Park Closure, still listed, still waiting for
--     review, never closed for before; the course is open), then closes the
--     course when `park_course_alert_close` is on. With it off it only stamps
--     close_ready_at and leaves the flag in the queue.
--
-- A closure made here is logged with no actor and tied to its alert by
-- private.link_park_course_alert_closure, so settle_park_alert_closures
-- reopens it when the alert is over (decisions § 3207) and
-- admin_park_alert_activity lists it with the alert as its source. The
-- course's note is written here, in our words, and names the source and its
-- address; it never carries the alert's text. A link too long to fit in the
-- note whole gives way to the park's conditions page.
--
-- Each flag is locked and read again before its course is, the order
-- admin_review_park_nps_alert takes the two rows in, so a flag an admin files
-- while the sweep runs is not overwritten and the two cannot deadlock.
--
-- An admin who reopens such a course is not overruled: the flag was filed as
-- reviewed when the course closed and has a closure on record, and either
-- keeps it out of every later call.
--
-- Locks (docs/backend/migration_locks.md): one nullable column with no
-- default on park_course_nps_alerts, a catalog-only change.

insert into private.feature_flags (name, enabled)
values ('park_course_alert_close', false)
on conflict (name) do nothing;

alter table public.park_course_nps_alerts
  add column close_ready_at timestamptz;

comment on column public.park_course_nps_alerts.close_ready_at is
  'When a sweep first found that this alert closes its course with nothing left to weigh. Written by '
  'close_park_courses_for_alerts, whether or not park_course_alert_close let it close the course (decisions § 3254).';

create or replace function public.close_park_courses_for_alerts(
  p_park_id uuid,
  p_closes jsonb
)
returns table (closed integer, would_close integer)
language plpgsql
security definer
set search_path = public, private, pg_temp
as $$
declare
  v_enabled boolean := coalesce(
    (select f.enabled from private.feature_flags f where f.name = 'park_course_alert_close'), false);
  v_code text;
  v_row record;
  v_lead text;
  v_page text;
  v_note text;
  v_closed integer := 0;
  v_would integer := 0;
begin
  if jsonb_typeof(p_closes) is distinct from 'array' then
    raise exception 'close_park_courses_for_alerts: the closures must be a list' using errcode = '22023';
  end if;
  select p.nps_park_code into v_code
    from parks p where p.id = p_park_id and p.agency = 'nps' and p.is_active and p.nps_park_code is not null;
  if not found then
    raise exception 'close_park_courses_for_alerts: % is not an active National Park Service park', p_park_id
      using errcode = '22023';
  end if;

  for v_row in
    select a.id as flag_id, a.park_course_id, a.matched_trail, a.url, pc.slug
      from (select distinct (x ->> 'course_id')::uuid as course_id, x ->> 'alert_id' as alert_id
              from jsonb_array_elements(p_closes) x) n
      join park_courses pc on pc.id = n.course_id and pc.park_id = p_park_id
      join park_course_nps_alerts a on a.park_course_id = pc.id and a.alert_id = n.alert_id
     where a.match = 'trail'
       and a.matched_trail is not null
       and lower(a.category) = 'park closure'
       and a.review_status = 'pending'
       and a.gone_at is null
       and a.missing_since is null
       and not exists (select 1 from park_course_alert_closures c where c.flag_id = a.id)
     order by pc.slug, a.id
  loop
    -- The flag first, then the course: the order admin_review_park_nps_alert
    -- takes them in. Read again under the lock, so a flag an admin filed
    -- while this call ran is left as they filed it.
    perform 1 from park_course_nps_alerts a
      where a.id = v_row.flag_id
        and a.review_status = 'pending'
        and a.gone_at is null
        and a.missing_since is null
        and not exists (select 1 from park_course_alert_closures c where c.flag_id = a.id)
        for update;
    continue when not found;

    -- admin_set_park_course_status takes the same row lock. A seasonal or
    -- closed course is left to whoever made it so.
    perform 1 from park_courses pc where pc.id = v_row.park_course_id and pc.status = 'open' for update;
    continue when not found;

    update park_course_nps_alerts a
       set close_ready_at = now()
     where a.id = v_row.flag_id and a.close_ready_at is null;

    if not v_enabled then
      v_would := v_would + 1;
      continue;
    end if;

    v_lead := 'Closed: the National Park Service lists the ' || v_row.matched_trail
              || ' as closed. Source: National Park Service, ';
    v_page := 'https://www.nps.gov/' || lower(v_code) || '/planyourvisit/conditions.htm';
    v_note := v_lead || coalesce(v_row.url, v_page);
    -- A note is at most 500 characters and an address cut short leads
    -- nowhere, so a link too long to fit gives way to the park's page.
    if char_length(v_note) > 500 then
      v_note := v_lead || v_page;
    end if;

    update park_courses pc
       set status = 'closed', status_note = v_note, status_checked_at = now()
     where pc.id = v_row.park_course_id;

    insert into park_course_status_actions
      (park_course_id, course_slug, actor_id, action, status_before, note, reports_resolved)
    values (v_row.park_course_id, v_row.slug, null, 'close', 'open', v_note, 0);

    perform private.link_park_course_alert_closure(v_row.flag_id, null);

    update park_course_nps_alerts a
       set review_status = 'reviewed', reviewed_by = null, reviewed_at = now()
     where a.id = v_row.flag_id;

    v_closed := v_closed + 1;
  end loop;

  return query select v_closed, v_would;
end;
$$;

comment on function public.close_park_courses_for_alerts(uuid, jsonb) is
  'Called by park-closures-sweep after record_park_nps_alerts with the [{course_id, alert_id}] pairs its rule found '
  'to close a course outright. Keeps a pair only when its flag is this park''s, matched a whole trail, is a Park '
  'Closure, is still listed and pending and has never closed the course, and the course is open. Stamps '
  'close_ready_at, then closes the course with a note naming the source (the alert''s link, or the park''s conditions page when there is none or it would not fit in 500 characters), logs it with a null actor, ties it to the '
  'alert so settle_park_alert_closures reopens it, and files the flag as reviewed. With the '
  'park_course_alert_close flag off it only stamps close_ready_at (decisions § 3254).';

revoke execute on function public.close_park_courses_for_alerts(uuid, jsonb) from public, anon, authenticated;
grant execute on function public.close_park_courses_for_alerts(uuid, jsonb) to service_role;
