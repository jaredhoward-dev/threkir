-- Post a public group run without a club (issue #1623, decisions § 2982,
-- docs/features/clubless_group_runs.md).
--
-- 1. The gate. `clubless_group_runs` is a private.feature_flags row that NO
--    MIGRATION WRITES, so every environment starts closed; seed.sql opens it
--    for local stacks and CI, and production holds it in prod_config.json.
--    private.clubless_group_runs_enabled() reads it (a missing row is off)
--    and public.clubless_group_runs_enabled() is the clients' wrapper. Both
--    are executable by anon: the discovery readers that consult the flag are
--    anon-callable (two of them SECURITY INVOKER), and a signed-out Near you
--    or Explore decides from it whether to offer "Post a group run". The
--    value is not a secret.
--
-- 2. post_group_run(...). SECURITY DEFINER, authenticated only. In one
--    transaction it refuses unless the flag is on, the host ticked "This is
--    a public place, not a home", the fields are valid (a title, a weekday
--    and a time, an IANA zone, a meeting place name and a pin on the globe,
--    a cadence of weekly / biweekly / once, an optional distance or pace),
--    and the caller has fewer than 3 live host runs (a host club not
--    shadow-hidden whose run has an occurrence today or later, in the run's
--    own zone). It then creates the host club (kind 'host', the caller's
--    display name as its name, slug `host-` plus 12 hex characters, public,
--    join_policy 'invite', its public point and label the meeting point) and
--    the run, a public 'run' event whose first occurrence is the next
--    weekday at that time in the poster's zone, and returns the event id.
--    The club rate limit trigger (5 creations an hour) still applies, and
--    enroll_club_owner makes the poster the host club's owner, so the run's
--    RSVP notifications and the event edit / delete paths reach them as an
--    organiser. Concurrent posts by one account are serialised on an
--    advisory lock so the limit holds.
--
-- 3. get_event_meet_point gains one branch: a public event in a public, not
--    shadow-hidden host club returns its point to anyone, because the host
--    made it public when posting. A club event stays members-only. The
--    branch does not read the flag: a run already posted stays reachable by
--    its link.
--
-- 4. admin_hide_target(kind, id), admin only (private.is_admin). For an
--    'event' it shadow-hides the event's club when that is a host club (a
--    club event is moderated through its club, so one is refused); for
--    'club', 'route' and 'user' it sets shadow_hidden as auto_hide_target
--    does. The owner gets the same content_hidden notice auto-hide sends.
--    admin_unhide_target (body from 20271202000003) learns 'event' the same
--    way, so a hidden run can be put back from its report.
--
-- ── Locks (docs/backend/migration_locks.md) ──
-- Function DDL, REVOKE and GRANT only: no lock on any table.

set search_path = public, extensions;

create or replace function private.clubless_group_runs_enabled()
returns boolean
language sql
stable
security definer
set search_path = public, private
as $$
  select coalesce(
    (select f.enabled from private.feature_flags f where f.name = 'clubless_group_runs'),
    false
  );
$$;

revoke execute on function private.clubless_group_runs_enabled() from public;
grant execute on function private.clubless_group_runs_enabled() to anon, authenticated, service_role;

create or replace function public.clubless_group_runs_enabled()
returns boolean
language sql
stable
security definer
set search_path = public, private
as $$
  select private.clubless_group_runs_enabled();
$$;

revoke execute on function public.clubless_group_runs_enabled() from public;
grant execute on function public.clubless_group_runs_enabled() to anon, authenticated, service_role;

comment on function public.clubless_group_runs_enabled() is
  'Whether a runner may post a public group run without a club and whether '
  'discovery lists posted runs (issue #1623, decisions § 2982). Clients hide '
  '"Post a group run" when false.';

create or replace function public.post_group_run(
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
  p_pace_target_sec  integer default null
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
    recurrence_freq, recurrence_byday, author_id
  )
  values (
    v_club, v_title, 'run', true, v_starts, p_timezone,
    v_label, p_meet_lat, p_meet_lng, p_distance_m, p_pace_target_sec,
    case when p_cadence = 'once' then null else p_cadence end,
    case when p_cadence = 'once' then null else array[p_weekday] end,
    v_uid
  )
  returning id into v_event;

  return v_event;
end;
$$;

revoke execute on function public.post_group_run(
  text, text, time, text, text, text, double precision, double precision, boolean, numeric, integer
) from public, anon;
grant execute on function public.post_group_run(
  text, text, time, text, text, text, double precision, double precision, boolean, numeric, integer
) to authenticated, service_role;

comment on function public.post_group_run(
  text, text, time, text, text, text, double precision, double precision, boolean, numeric, integer
) is
  'Posts a public group run without a club (issue #1623, decisions § 2982): '
  'creates a hidden host club (kind host) around one public run event and '
  'returns the event id. Refuses while the clubless_group_runs flag is off, '
  'without the public-place acknowledgement, on invalid fields, and at 3 '
  'live posted runs per account. p_weekday is MO..SU, p_cadence weekly, '
  'biweekly or once, p_timezone an IANA zone.';

-- Body from 20261027_001 (search_path from 20261120_001, STABLE from
-- 20270722000001) plus the host-run branch.
create or replace function public.get_event_meet_point(p_event_id uuid)
returns table (meet_lat double precision, meet_lng double precision)
language sql
stable
security definer
set search_path = public, private
as $$
  select e.meet_lat, e.meet_lng
  from events e
  join clubs c on c.id = e.club_id
  where e.id = p_event_id
    and e.meet_lat is not null
    and e.meet_lng is not null
    and (
      is_club_member(e.club_id)
      or (
        c.kind = 'host'
        and c.is_public = true
        and c.shadow_hidden = false
        and e.is_public = true
      )
    );
$$;

revoke all on function public.get_event_meet_point(uuid) from public;
grant execute on function public.get_event_meet_point(uuid) to anon, authenticated;

comment on function public.get_event_meet_point(uuid) is
  'Returns the meetup coordinates for an event to active members of its '
  'club, and to anyone for a public posted group run (a public, not '
  'shadow-hidden host club), whose host made the point public when posting '
  '(issue #1623). The meet_lat/meet_lng columns are otherwise revoked from '
  'all client roles (migrations 20260723_001 / 20260806_001).';

create or replace function public.admin_hide_target(
  p_target_kind text,
  p_target_id   uuid
)
returns boolean
language plpgsql
security definer
set search_path = public, private
as $$
declare
  v_owner uuid;
  v_club  uuid;
  v_kind  text;
begin
  if not private.is_admin(auth.uid()) then
    raise exception 'admin_hide_target: not authorized'
      using errcode = '42501';
  end if;

  if p_target_kind is null or p_target_kind not in ('event', 'club', 'route', 'user') then
    raise exception 'admin_hide_target: invalid target_kind %', p_target_kind
      using errcode = '22023';
  end if;

  if p_target_kind = 'event' then
    select c.id, c.kind into v_club, v_kind
      from events e
      join clubs c on c.id = e.club_id
     where e.id = p_target_id;
    if v_club is null then
      return false;
    end if;
    if v_kind <> 'host' then
      raise exception 'admin_hide_target: a club event is hidden through its club'
        using errcode = '22023';
    end if;
    update clubs set shadow_hidden = true
      where id = v_club and shadow_hidden = false
      returning owner_id into v_owner;
  elsif p_target_kind = 'club' then
    update clubs set shadow_hidden = true
      where id = p_target_id and shadow_hidden = false
      returning owner_id into v_owner;
  elsif p_target_kind = 'route' then
    update routes set shadow_hidden = true
      where id = p_target_id and shadow_hidden = false
      returning user_id into v_owner;
  else
    update user_profiles set shadow_hidden = true
      where id = p_target_id and shadow_hidden = false
      returning id into v_owner;
  end if;

  if v_owner is null then
    return false;
  end if;

  insert into notifications (user_id, actor_id, kind)
  values (v_owner, null, 'content_hidden');
  return true;
end;
$$;

revoke execute on function public.admin_hide_target(text, uuid) from public, anon;
grant execute on function public.admin_hide_target(text, uuid) to authenticated;

comment on function public.admin_hide_target(text, uuid) is
  'Admin only: shadow-hides a report target. event hides its host club (a '
  'posted group run; a club event is refused, hide its club), club / route / '
  'user set shadow_hidden as auto-hide does. Notifies the owner '
  '(content_hidden). True when something was hidden (issue #1623).';

-- Body from 20271202000003 plus 'event' (the run's host club).
create or replace function public.admin_unhide_target(
  p_target_kind text,
  p_target_id   uuid
)
returns boolean
language plpgsql
security definer
set search_path = public, private
as $$
declare
  v_admin uuid := auth.uid();
  v_rows integer := 0;
begin
  if not private.is_admin(v_admin) then
    raise exception 'admin_unhide_target: not authorized'
      using errcode = '42501';
  end if;

  if p_target_kind not in ('user', 'club', 'route', 'training_plan', 'gym_routine', 'challenge', 'event') then
    raise exception 'admin_unhide_target: invalid target_kind %', p_target_kind
      using errcode = '22023';
  end if;

  if p_target_kind = 'user' then
    update user_profiles set shadow_hidden = false
      where id = p_target_id and shadow_hidden = true;
    get diagnostics v_rows = row_count;
  elsif p_target_kind = 'club' then
    update clubs set shadow_hidden = false
      where id = p_target_id and shadow_hidden = true;
    get diagnostics v_rows = row_count;
  elsif p_target_kind = 'route' then
    update routes set shadow_hidden = false
      where id = p_target_id and shadow_hidden = true;
    get diagnostics v_rows = row_count;
  elsif p_target_kind = 'event' then
    update clubs c set shadow_hidden = false
      from events e
     where e.id = p_target_id
       and c.id = e.club_id
       and c.kind = 'host'
       and c.shadow_hidden = true;
    get diagnostics v_rows = row_count;
  elsif private.organiser_dispute_hidden(p_target_kind, p_target_id) then
    v_rows := 1;
  end if;

  if p_target_kind <> 'user' and private.organiser_dispute_hidden(p_target_kind, p_target_id) then
    insert into organiser_dispute_actions (
      target_kind, target_id, organiser_club_id, organiser_club_name, target_owner_id, actor_id, action,
      source_plan_id
    )
    select a.target_kind, a.target_id, a.organiser_club_id, a.organiser_club_name,
           private.organiser_dispute_target_owner(p_target_kind, p_target_id), v_admin, 'unhide',
           a.source_plan_id
      from organiser_dispute_actions a
     where a.target_kind = p_target_kind and a.target_id = p_target_id and a.action = 'takedown'
     order by a.created_at desc, a.id desc
     limit 1;
  end if;

  return v_rows > 0;
end;
$$;

revoke execute on function public.admin_unhide_target(text, uuid) from public, anon;
grant execute on function public.admin_unhide_target(text, uuid) to authenticated;
