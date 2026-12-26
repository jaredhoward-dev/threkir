-- Two rules about an event row (decisions § 3367).
--
-- ── 1. A start has a floor, and a walk starts near its window ──
--
-- `events.starts_at` took any date, and private.recurrence_occurrences walks a
-- series a day at a time from there, so one series saved with a start
-- centuries ago (a year typed "0026") made every read that expands it pay for
-- that walk, signed-out readers included: park_course_group_runs,
-- public_events_in_bbox, happening_near.
--
--   * `events_starts_at_floor`: no start before 31 December 1999 UTC. Local
--     1 January 2000, the first day the web form offers, is after that in
--     every time zone. `infinity` is refused too: a recurring event with that
--     start made the walk raise "interval out of range", and with it every
--     public read that expands series.
--   * With no `recurrence_count` to use up, the walk starts just before p_from.
--     It returns exactly what it returned before:
--       - The weekday and the biweekly phase come from the date itself and the
--         fixed Monday of the first start, and a monthly day from the first
--         start's day of month and the month's index, never from how many
--         steps the walk took. A step that returns nothing changes only the
--         counter of produced occurrences, which only a count reads.
--       - No skipped step could have returned anything. Let L be p_from's local
--         date. A UTC offset is under 16 hours, so an occurrence on local date
--         d is before d + 1 day + 16 hours read as UTC, and p_from is after
--         L - 16 hours read as UTC. Every d up to L - 3 is therefore before
--         p_from, whatever a clock change does. The weekly walk starts at
--         L - 3; the monthly one starts a month before that date's month.
--       - The monthly walk stops at the first occurrence past p_until or p_to.
--         Its instants rise with the month, so a stop inside the skipped part
--         is also a stop at the first step taken.
--     A series with a count keeps the full walk: which occurrences are left
--     depends on how many came before. The floor bounds it.
--
-- ── 2. A posted run's own page respects a block ──
--
-- The lists leave a posted run (host club) out for a reader blocked either way
-- with its host (§ 2993, § 3339); /events/<id> and the phone's run screen read
-- the row under the events policy, which knew nothing of blocks. The rule goes
-- in that policy, so the RSVPs, called-off dates, results, photos and course
-- lines that ask `exists (... from events ...)` follow it, and in the two
-- definer reads that restate the policy: private.is_event_visible_to (behind
-- is_event_visible) and get_event_meet_point, which would otherwise still hand
-- the pin to a reader who has the link.
--
-- Unchanged: a club's event (the club's listing, not its author's), the host,
-- a site admin, a signed-out reader (no identity, so no blocks), and a runner
-- who is going, maybe or on the waitlist for an occurrence that is ahead or
-- began in the last 24 hours, who still needs the meeting point, a called-off
-- notice and a way to drop out. A past or declined RSVP does not keep the
-- page: a host who blocks somebody who came once means next week too. A host
-- club has no members but its owner (20280214100002).
--
-- The exemption reads event_attendees, whose own policy reads events, so it
-- sits in a SECURITY DEFINER function; inline it would recurse. The named-user
-- form answers whether two people are blocked, so no client role may run it.
-- Cost: a club event pays one text comparison. A posted run pays one function
-- call with an indexed user_blocks probe, and the admin and RSVP probes only
-- when that finds a block.
--
-- ── Locks (docs/backend/migration_locks.md) ──
-- ADD CONSTRAINT ... NOT VALID and ALTER POLICY take ACCESS EXCLUSIVE on
-- events for a catalogue change; no scan, no rewrite. 20280618100100 validates.
-- The rest is function DDL. No column changes, so no generated type moves.

alter table public.events
  add constraint events_starts_at_floor
  check (starts_at >= timestamptz '1999-12-31 00:00:00+00' and starts_at < 'infinity')
  not valid;

-- Body from 20270808000011 plus v_near. CREATE OR REPLACE keeps the grants.
create or replace function private.recurrence_occurrences(
  p_starts_at timestamptz,
  p_freq      text,
  p_byday     text[],
  p_until     timestamptz,
  p_count     int,
  p_zone      text,
  p_from      timestamptz,
  p_to        timestamptz,
  p_max       int default null
)
returns setof timestamptz
language plpgsql
stable
set search_path = ''
as $$
declare
  v_codes    text[] := array['MO','TU','WE','TH','FR','SA','SU'];
  v_start    timestamptz := date_trunc('second', p_starts_at);
  v_local    timestamp := date_trunc('second', p_starts_at) at time zone p_zone;
  v_day0     date := (date_trunc('second', p_starts_at) at time zone p_zone)::date;
  v_tod      interval;
  v_last     date;
  v_byday    text[];
  v_step     int;
  v_anchor   date;
  v_day      date;
  v_at       timestamptz;
  v_produced bigint := 0;
  v_emitted  bigint := 0;
  v_i        int := 0;
  v_total    int;
  v_first_of date;
  v_budget   int;
  v_near     date;
begin
  if p_freq is null then
    if p_starts_at >= p_from and p_starts_at <= p_to then
      return next p_starts_at;
    end if;
    return;
  end if;
  if p_count is not null and p_count <= 0 then
    return;
  end if;

  v_tod := v_local - v_day0::timestamp;
  v_last := (least(p_to, coalesce(p_until, p_to)) at time zone p_zone)::date + 1;
  v_near := case when p_count is null and p_from > p_starts_at
                 then (p_from at time zone p_zone)::date - 3 end;

  if p_freq = 'monthly' then
    v_i := greatest(0,
      (extract(year from v_near)::int - extract(year from v_day0)::int) * 12
      + (extract(month from v_near)::int - extract(month from v_day0)::int) - 1);
    v_budget := (extract(year from v_last)::int - extract(year from v_day0)::int) * 12
              + (extract(month from v_last)::int - extract(month from v_day0)::int) + 1;
    loop
      exit when p_count is not null and v_produced >= p_count;
      exit when v_i > v_budget;
      v_total := extract(month from v_day0)::int - 1 + v_i;
      v_first_of := make_date(extract(year from v_day0)::int + v_total / 12, v_total % 12 + 1, 1);
      v_day := v_first_of + (least(
        extract(day from v_day0)::int,
        ((v_first_of + interval '1 month')::date - v_first_of)
      ) - 1);
      v_at := case when v_day = v_day0 then v_start
                   else private.wallclock_instant(v_day + v_tod, p_zone) end;
      exit when p_until is not null and v_at > p_until;
      v_produced := v_produced + 1;
      exit when v_at > p_to;
      if v_at >= p_from then
        return next v_at;
        v_emitted := v_emitted + 1;
        exit when p_max is not null and v_emitted >= p_max;
      end if;
      v_i := v_i + 1;
    end loop;
    return;
  end if;

  v_byday := coalesce(nullif(p_byday, '{}'::text[]),
                      array[v_codes[extract(isodow from v_day0)::int]]);
  v_step := case when p_freq = 'biweekly' then 2 else 1 end;
  v_anchor := v_day0 - (extract(isodow from v_day0)::int - 1);
  v_day := greatest(v_day0, v_near);
  while v_day <= v_last loop
    if ((v_day - v_anchor) / 7) % v_step = 0
       and v_codes[extract(isodow from v_day)::int] = any (v_byday) then
      v_at := case when v_day = v_day0 then v_start
                   else private.wallclock_instant(v_day + v_tod, p_zone) end;
      if not ((p_until is not null and v_at > p_until) or v_at > p_to or v_at < v_start) then
        exit when p_count is not null and v_produced >= p_count;
        v_produced := v_produced + 1;
        if v_at >= p_from then
          return next v_at;
          v_emitted := v_emitted + 1;
          exit when p_max is not null and v_emitted >= p_max;
        end if;
      end if;
    end if;
    v_day := v_day + 1;
  end loop;
end;
$$;

create or replace function private.posted_run_blocked_for(
  p_event_id uuid,
  p_host_id  uuid,
  p_user_id  uuid
)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select p_user_id is not null
     and public.is_blocked_either_way(p_user_id, p_host_id)
     and not private.is_admin(p_user_id)
     and not exists (
       select 1
         from public.event_attendees a
        where a.event_id = p_event_id
          and a.user_id = p_user_id
          and a.status in ('going', 'maybe', 'waitlisted')
          and a.instance_start >= now() - interval '24 hours'
     );
$$;

revoke execute on function private.posted_run_blocked_for(uuid, uuid, uuid)
  from public, anon, authenticated;

create or replace function private.viewer_blocked_from_posted_run(
  p_event_id uuid,
  p_host_id  uuid
)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select private.posted_run_blocked_for(p_event_id, p_host_id, auth.uid());
$$;

revoke execute on function private.viewer_blocked_from_posted_run(uuid, uuid) from public;
grant execute on function private.viewer_blocked_from_posted_run(uuid, uuid)
  to anon, authenticated, service_role;

alter policy "events readable with their club" on public.events
  using (
    exists (
      select 1 from public.clubs
       where clubs.id = events.club_id
         and (
           (clubs.is_public = true and clubs.shadow_hidden = false)
           or clubs.owner_id = (select auth.uid())
           or private.is_club_member(clubs.id)
         )
         and (
           clubs.kind = 'club'
           or not private.viewer_blocked_from_posted_run(events.id, clubs.owner_id)
         )
    )
    and (is_public = true or private.is_club_member(club_id))
  );

-- Body from 20271112000001 plus the posted-run clause.
create or replace function private.is_event_visible_to(p_event_id uuid, p_user_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
      from public.events e
      join public.clubs c on c.id = e.club_id
      cross join lateral (
        select exists (
          select 1 from public.club_members m
           where m.club_id = c.id
             and m.user_id = p_user_id
             and m.status = 'active'
        ) as is_member
      ) m
     where e.id = p_event_id
       and (public.is_public_club_by_id(c.id) or c.owner_id = p_user_id or m.is_member)
       and (e.is_public = true or m.is_member)
       and (c.kind = 'club' or not private.posted_run_blocked_for(e.id, c.owner_id, p_user_id))
  );
$$;

-- Body from 20280214100004 plus the block.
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
        and not private.viewer_blocked_from_posted_run(e.id, c.owner_id)
      )
    );
$$;

comment on function public.get_event_meet_point(uuid) is
  'Returns the meetup coordinates for an event to active members of its '
  'club, and to anyone for a public posted group run (a public, not '
  'shadow-hidden host club), whose host made the point public when posting '
  '(issue #1623), except a caller blocked either way with that host who has '
  'no RSVP still ahead (decisions § 3367). The meet_lat/meet_lng columns are '
  'otherwise revoked from all client roles (migrations 20260723_001 / '
  '20260806_001).';
