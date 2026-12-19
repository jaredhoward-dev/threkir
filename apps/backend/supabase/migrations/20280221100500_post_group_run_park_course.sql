-- A posted group run can name the park course it runs at posting time
-- (issue #1627, decisions § 3054, docs/features/clubless_group_runs.md).
--
-- post_group_run gains a trailing `p_park_course_id uuid default null`, put
-- in the run's event insert. The course check is the one every event write
-- takes: `events_park_course_live` (20280221100000) refuses a course that is
-- not live with 23514 `event_park_course_not_live`, and the refusal rolls
-- back the host club the call had created, so a refused post leaves nothing.
-- A host still edits the course afterwards through the event row, as before.
--
-- A new parameter is a new signature, so the 11-argument function is dropped
-- and the 12-argument one created with the same grants and comment. Every
-- existing call, positional or named, still resolves: the new argument is
-- last and defaulted.
--
-- ── Locks (docs/backend/migration_locks.md) ──
-- Function DDL, COMMENT, REVOKE and GRANT only: no lock on any table.

set search_path = public, extensions;

drop function public.post_group_run(
  text, text, time, text, text, text, double precision, double precision, boolean, numeric, numeric
);

create function public.post_group_run(
  p_title            text,
  p_weekday          text,
  p_start_time       time,
  p_cadence          text,
  p_timezone         text,
  p_meet_label       text,
  p_meet_lat         double precision,
  p_meet_lng         double precision,
  p_public_place_ack boolean,
  p_distance_m       numeric default null,
  p_pace_target_sec  numeric default null,
  p_park_course_id   uuid default null
)
returns uuid
language plpgsql
volatile
security definer
set search_path = public, extensions
as $$
declare
  c_live_limit constant integer := 3;
  c_weekdays   constant text[] := array['MO', 'TU', 'WE', 'TH', 'FR', 'SA', 'SU'];
  v_uid    uuid := auth.uid();
  v_title  text := btrim(p_title);
  v_label  text := btrim(p_meet_label);
  v_host   text;
  v_live   integer;
  v_today  date;
  v_date   date;
  v_starts timestamptz;
  v_club   uuid;
  v_event  uuid;
begin
  if v_uid is null then
    raise exception 'post_group_run: not authorized' using errcode = '42501';
  end if;

  if not private.clubless_group_runs_enabled() then
    raise exception 'group_runs_disabled'
      using errcode = 'P0001',
            hint = 'Posting a group run without a club is not open yet.';
  end if;

  if not coalesce(p_public_place_ack, false) then
    raise exception 'public_place_ack_required'
      using errcode = 'P0001',
            hint = 'Confirm the meeting point is a public place, not a home.';
  end if;

  if v_title is null or char_length(v_title) < 1 or char_length(v_title) > 120 then
    raise exception 'post_group_run: invalid title' using errcode = '22023';
  end if;
  if p_weekday is null or not (p_weekday = any (c_weekdays)) then
    raise exception 'post_group_run: invalid weekday %', p_weekday using errcode = '22023';
  end if;
  if p_start_time is null then
    raise exception 'post_group_run: invalid start time' using errcode = '22023';
  end if;
  if p_cadence is null or p_cadence not in ('weekly', 'biweekly', 'once') then
    raise exception 'post_group_run: invalid cadence %', p_cadence using errcode = '22023';
  end if;
  if p_timezone is null or private.recurrence_zone(p_timezone) <> p_timezone then
    raise exception 'post_group_run: invalid timezone %', p_timezone using errcode = '22023';
  end if;
  if v_label is null or char_length(v_label) < 1 or char_length(v_label) > 80 then
    raise exception 'post_group_run: invalid meeting place' using errcode = '22023';
  end if;
  if p_meet_lat is null or p_meet_lng is null
     or not (p_meet_lat between -90 and 90)
     or not (p_meet_lng between -180 and 180) then
    raise exception 'post_group_run: invalid meeting point' using errcode = '22023';
  end if;
  if p_distance_m is not null and not (p_distance_m > 0 and p_distance_m <= 500000) then
    raise exception 'post_group_run: invalid distance' using errcode = '22023';
  end if;
  if p_pace_target_sec is not null and not (p_pace_target_sec > 0 and p_pace_target_sec <= 3600) then
    raise exception 'post_group_run: invalid pace' using errcode = '22023';
  end if;

  select left(coalesce(nullif(btrim(up.display_name), ''), nullif(btrim(up.handle), '')), 80)
    into v_host
    from user_profiles up
   where up.id = v_uid;
  if v_host is null then
    raise exception 'post_group_run: display name required'
      using errcode = '22023',
            hint = 'Set a display name; it is shown as the host of the run.';
  end if;

  perform pg_advisory_xact_lock(hashtextextended('post_group_run:' || v_uid::text, 0));

  select count(*)
    into v_live
    from clubs c
    join events e on e.club_id = c.id
   where c.owner_id = v_uid
     and c.kind = 'host'
     and c.shadow_hidden = false
     and private.public_event_next_occurrence(
           e.starts_at, e.recurrence_freq, e.recurrence_byday, e.recurrence_until,
           e.recurrence_count, e.timezone,
           date_trunc('day', now() at time zone private.recurrence_zone(e.timezone))
             at time zone private.recurrence_zone(e.timezone),
           now() + interval '366 days',
           null
         ) is not null;
  if v_live >= c_live_limit then
    raise exception 'group_run_limit_reached'
      using errcode = 'P0001',
            hint = format('An account can have %s posted group runs at a time.', c_live_limit);
  end if;

  v_today := (now() at time zone p_timezone)::date;
  v_date := v_today
    + ((array_position(c_weekdays, p_weekday) - extract(isodow from v_today)::int + 7) % 7);
  v_starts := (v_date + p_start_time) at time zone p_timezone;
  if v_starts <= now() then
    v_starts := ((v_date + 7) + p_start_time) at time zone p_timezone;
  end if;

  insert into clubs (
    owner_id, name, slug, is_public, join_policy, location_point, location_label, kind
  )
  values (
    v_uid,
    v_host,
    'host-' || left(replace(gen_random_uuid()::text, '-', ''), 12),
    true,
    'invite',
    ST_SetSRID(ST_MakePoint(p_meet_lng, p_meet_lat), 4326)::geography,
    v_label,
    'host'
  )
  returning id into v_club;

  insert into events (
    club_id, title, category, is_public, starts_at, timezone,
    meet_label, meet_lat, meet_lng, distance_m, pace_target_sec,
    recurrence_freq, recurrence_byday, author_id, park_course_id
  )
  values (
    v_club, v_title, 'run', true, v_starts, p_timezone,
    v_label, p_meet_lat, p_meet_lng, p_distance_m, p_pace_target_sec,
    case when p_cadence = 'once' then null else p_cadence end,
    case when p_cadence = 'once' then null else array[p_weekday] end,
    v_uid, p_park_course_id
  )
  returning id into v_event;

  return v_event;
end;
$$;

revoke execute on function public.post_group_run(
  text, text, time, text, text, text, double precision, double precision, boolean, numeric, numeric, uuid
) from public, anon;
grant execute on function public.post_group_run(
  text, text, time, text, text, text, double precision, double precision, boolean, numeric, numeric, uuid
) to authenticated, service_role;

comment on function public.post_group_run(
  text, text, time, text, text, text, double precision, double precision, boolean, numeric, numeric, uuid
) is
  'Posts a public group run without a club (issue #1623, decisions § 2982): '
  'creates a hidden host club (kind host) around one public run event and '
  'returns the event id. Refuses while the clubless_group_runs flag is off, '
  'without the public-place acknowledgement, on invalid fields, and at 3 '
  'live posted runs per account. p_weekday is MO..SU, p_cadence weekly, '
  'biweekly or once, p_timezone an IANA zone, p_pace_target_sec seconds per '
  'km to two decimals (decisions § 2991). p_park_course_id names the park '
  'course the run is on (issue #1627); the events trigger refuses one that '
  'is not live (23514 event_park_course_not_live), and nothing is created.';
