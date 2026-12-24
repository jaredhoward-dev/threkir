-- Reopen a course closed for an NPS alert once the alert is over (issue #1647,
-- decisions § 3207).
--
-- Closing a course from an alert (admin_review_park_nps_alert) left nothing
-- tying the closure to the alert, so an alert that ended left its course
-- closed until a person noticed.
--
--   * park_course_alert_closures: one row per closure made for an alert, from
--     the alert's flag to the closure's row in park_course_status_actions.
--     private.link_park_course_alert_closure writes it; any later way of
--     closing a course for an alert calls the same function.
--   * park_course_nps_alerts.missing_since / missing_reads: since when, and
--     over how many complete reads in a row, NPS has not listed the alert.
--     `gone_at` cannot carry this: it is stamped by one read, by an empty
--     answer too, and is not cleared for a course the sweep does not list.
--   * park_alert_watch_targets(): the courses closed for an alert, which
--     park_nps_sweep_targets leaves out, so their park is still read and a
--     second alert on them is still flagged.
--   * A trigger on park_course_nps_alerts drops a closure's recorded reopening
--     day as soon as its alert's text changes: the day was read from the old
--     text. An admin who reviews the changed alert gives the new day or none.
--   * settle_park_alert_closures(park, seen ids, complete, alerts): called by
--     the sweep after each park's read. It first stores the listed text of
--     every alert tied to a closure, because record_park_nps_alerts is only
--     given alerts that still match a course. Then it decides which closures
--     are over, and reopens them when `park_course_alert_reopen` is on. With it off it
--     records when it would have (ready_at, ready_reason) and leaves the
--     course closed.
--   * admin_review_park_nps_alert takes the day the park says the course
--     reopens, for a closure and for a changed alert marked reviewed, so the
--     function is dropped and created with the same grants.
--   * admin_park_alert_open_closures(): the closures still waiting on their
--     alert, so the review page knows where a reopening day can be given.
--   * admin_park_alert_activity(days): the admin view of what the jobs did.
--
-- Locks (docs/backend/migration_locks.md): park_course_nps_alerts is empty
-- until the sweep has its key; its two columns are metadata-only. The new
-- table's foreign keys take a brief lock on three small catalogue tables.

insert into private.feature_flags (name, enabled)
values ('park_course_alert_reopen', false)
on conflict (name) do nothing;

alter table public.park_course_nps_alerts
  add column missing_since timestamptz,
  add column missing_reads integer not null default 0
    constraint park_course_nps_alerts_missing_reads_check check (missing_reads >= 0);

comment on column public.park_course_nps_alerts.missing_since is
  'When a complete read of the feed first did not list this alert, null while it is listed. Written by '
  'settle_park_alert_closures; a failed, partial or empty read never sets it (decisions § 3207).';
comment on column public.park_course_nps_alerts.missing_reads is
  'Complete reads in a row that did not list this alert (decisions § 3207).';

create table public.park_course_alert_closures (
  id               bigint generated always as identity primary key,
  park_course_id   uuid not null references public.park_courses (id) on delete cascade,
  flag_id          bigint not null references public.park_course_nps_alerts (id) on delete cascade
                     constraint park_course_alert_closures_flag_check check (flag_id > 0),
  close_action_id  bigint not null references public.park_course_status_actions (id) on delete cascade
                     constraint park_course_alert_closures_close_action_check check (close_action_id > 0),
  reopens_on       date,
  ready_at         timestamptz,
  ready_reason     text
                     constraint park_course_alert_closures_ready_reason_check
                     check (ready_reason in ('alert_ended', 'end_date')),
  reopen_action_id bigint references public.park_course_status_actions (id) on delete set null
                     constraint park_course_alert_closures_reopen_action_check check (reopen_action_id > 0),
  created_at       timestamptz not null default now(),
  constraint park_course_alert_closures_close_action_key unique (close_action_id),
  constraint park_course_alert_closures_ready_ck check ((ready_at is null) = (ready_reason is null))
);

create index park_course_alert_closures_course_idx on public.park_course_alert_closures (park_course_id);
create index park_course_alert_closures_flag_idx on public.park_course_alert_closures (flag_id);
create index park_course_alert_closures_reopen_action_idx on public.park_course_alert_closures (reopen_action_id)
  where reopen_action_id is not null;
create index park_course_alert_closures_ready_idx on public.park_course_alert_closures (ready_at)
  where ready_at is not null;

comment on table public.park_course_alert_closures is
  'A park course closure made for an NPS alert: the alert''s flag, the closure''s row in the status log, the day '
  'the park gave for reopening if any, when the alert was first found over (ready_at), and the reopening''s log '
  'row. Holds no personal data; read by admins through admin_park_alert_activity (decisions § 3207).';
comment on column public.park_course_alert_closures.reopens_on is
  'The first open day, on the park''s own calendar. Null when the alert gives none, or when its text has changed '
  'since the day was given.';

alter table public.park_course_alert_closures enable row level security;
revoke all on public.park_course_alert_closures from public, anon, authenticated;
grant select on public.park_course_alert_closures to service_role;

-- ── Linking a closure to its alert ──────────────────────────────────────────

create or replace function private.link_park_course_alert_closure(
  p_flag_id bigint,
  p_reopens_on date default null
)
returns bigint
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_course uuid;
  v_action record;
  v_id bigint;
begin
  select a.park_course_id into v_course from park_course_nps_alerts a where a.id = p_flag_id;
  if not found then
    raise exception 'link_park_course_alert_closure: alert not found' using errcode = '02000';
  end if;
  select s.id, s.action, s.status_before into v_action
    from park_course_status_actions s
   where s.park_course_id = v_course
   order by s.id desc
   limit 1;
  if not found or v_action.action <> 'close' then
    raise exception 'link_park_course_alert_closure: the course was not just closed' using errcode = '22023';
  end if;
  -- The course was already closed for some other reason, which this alert
  -- ending says nothing about.
  if v_action.status_before = 'closed' then
    return null;
  end if;
  insert into park_course_alert_closures (park_course_id, flag_id, close_action_id, reopens_on)
  values (v_course, p_flag_id, v_action.id, p_reopens_on)
  returning id into v_id;
  return v_id;
end;
$$;

comment on function private.link_park_course_alert_closure(bigint, date) is
  'Ties the course''s newest closure to the alert it was made for, in the same transaction as the closure, so '
  'settle_park_alert_closures can reopen it. Null, and no link, when the course was already closed '
  '(decisions § 3207).';

revoke execute on function private.link_park_course_alert_closure(bigint, date) from public, anon, authenticated;

create or replace function private.park_alert_closure_open(p_closure_id bigint)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1 from public.park_course_alert_closures c
     where c.id = p_closure_id
       and c.reopen_action_id is null
       and not exists (select 1 from public.park_course_status_actions s
                        where s.park_course_id = c.park_course_id and s.id > c.close_action_id));
$$;

comment on function private.park_alert_closure_open(bigint) is
  'Whether a closure made for an alert is still the last thing that happened to its course (decisions § 3207).';

revoke execute on function private.park_alert_closure_open(bigint) from public, anon, authenticated;

-- A trigger, so every writer of the alert's text is covered.
create or replace function private.drop_stale_alert_reopening_day()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  update public.park_course_alert_closures c
     set reopens_on = null
   where c.flag_id = new.id and c.reopen_action_id is null and c.reopens_on is not null;
  return null;
end;
$$;

revoke execute on function private.drop_stale_alert_reopening_day() from public, anon, authenticated;

create trigger park_course_nps_alerts_text_changed
  after update of title, description, category on public.park_course_nps_alerts
  for each row
  when ((old.title, old.description, old.category) is distinct from (new.title, new.description, new.category))
  execute function private.drop_stale_alert_reopening_day();

drop function public.admin_review_park_nps_alert(bigint, text, text);

create function public.admin_review_park_nps_alert(
  p_id bigint,
  p_action text,
  p_note text default null,
  p_reopens_on date default null
)
returns integer
language plpgsql
security definer
set search_path = public, private, pg_temp
as $$
declare
  v_admin uuid := auth.uid();
  v_course uuid;
  v_today date;
  v_count integer;
begin
  if not private.is_admin(v_admin) then
    raise exception 'admin_review_park_nps_alert: not authorized' using errcode = '42501';
  end if;
  if p_action is null or p_action not in ('close', 'reviewed', 'dismissed') then
    raise exception 'admin_review_park_nps_alert: invalid action' using errcode = '22023';
  end if;
  if p_reopens_on is not null and p_action = 'dismissed' then
    raise exception 'admin_review_park_nps_alert: a dismissed alert takes no reopening day' using errcode = '22023';
  end if;

  select a.park_course_id into v_course from park_course_nps_alerts a where a.id = p_id for update;
  if not found then
    raise exception 'admin_review_park_nps_alert: alert not found' using errcode = '02000';
  end if;

  select (now() at time zone p.timezone)::date into v_today
    from park_courses pc join parks p on p.id = pc.park_id
   where pc.id = v_course;
  if p_reopens_on <= v_today then
    raise exception 'admin_review_park_nps_alert: the reopening day must be after today in the park'
      using errcode = '22023';
  end if;

  if p_action = 'close' then
    perform public.admin_set_park_course_status(v_course, 'closed', p_note);
    perform private.link_park_course_alert_closure(p_id, p_reopens_on);
    update park_course_nps_alerts a
       set review_status = 'reviewed', reviewed_by = v_admin, reviewed_at = now()
     where a.park_course_id = v_course and (a.review_status = 'pending' or a.id = p_id);
  else
    if p_action = 'reviewed' then
      -- What the admin gives now, a day or none, is what the alert says now.
      update park_course_alert_closures c
         set reopens_on = p_reopens_on
       where c.flag_id = p_id and private.park_alert_closure_open(c.id);
      if not found and p_reopens_on is not null then
        raise exception 'admin_review_park_nps_alert: the course is not closed for this alert'
          using errcode = '22023';
      end if;
    end if;
    update park_course_nps_alerts a
       set review_status = p_action, reviewed_by = v_admin, reviewed_at = now()
     where a.id = p_id;
  end if;
  get diagnostics v_count = row_count;
  return v_count;
end;
$$;

revoke execute on function public.admin_review_park_nps_alert(bigint, text, text, date) from public, anon;
grant execute on function public.admin_review_park_nps_alert(bigint, text, text, date) to authenticated;

create or replace function public.admin_park_alert_open_closures()
returns table (flag_id bigint, reopens_on date)
language plpgsql
stable
security definer
set search_path = public, private, pg_temp
as $$
begin
  if not private.is_admin(auth.uid()) then
    raise exception 'admin_park_alert_open_closures: not authorized' using errcode = '42501';
  end if;
  return query
    select c.flag_id, c.reopens_on
      from park_course_alert_closures c
     where private.park_alert_closure_open(c.id)
     order by c.flag_id;
end;
$$;

comment on function public.admin_park_alert_open_closures() is
  'For app admins (42501 otherwise): the alert flags whose closure still stands, with the recorded reopening day '
  '(decisions § 3207).';

revoke execute on function public.admin_park_alert_open_closures() from public, anon;
grant execute on function public.admin_park_alert_open_closures() to authenticated;

-- ── The sweep's two calls ───────────────────────────────────────────────────

create or replace function public.park_alert_watch_targets()
returns table (park_id uuid, nps_park_code text, courses jsonb)
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  select pk.id, pk.nps_park_code,
         jsonb_agg(jsonb_build_object(
           'id', pc.id, 'name', gs.name,
           -- Read through the row so this holds whether or not the column of
           -- trail names (decisions § 3191) is there yet.
           'trail_names', coalesce(to_jsonb(pc) -> 'trail_names', '[]'::jsonb)) order by pc.slug)
    from parks pk
    join park_courses pc on pc.park_id = pk.id and pc.status = 'closed'
    join global_segments gs on gs.id = pc.global_segment_id
   where pk.is_active and pk.agency = 'nps' and pk.nps_park_code is not null
     and exists (
       select 1 from park_course_alert_closures c
        where c.park_course_id = pc.id and private.park_alert_closure_open(c.id)
     )
   group by pk.id, pk.nps_park_code
   order by pk.nps_park_code;
$$;

comment on function public.park_alert_watch_targets() is
  'The courses closed for an NPS alert that nobody has acted on since, by park, in the shape of '
  'park_nps_sweep_targets (which lists only courses that are not closed) (decisions § 3207).';

revoke execute on function public.park_alert_watch_targets() from public, anon, authenticated;
grant execute on function public.park_alert_watch_targets() to service_role;

create or replace function private.park_alert_ended(p_missing_since timestamptz, p_missing_reads integer)
returns boolean
language sql
stable
set search_path = ''
as $$
  -- Three days: longer than a weekend, when an alert taken down by mistake
  -- has nobody at the park to put it back. An hour is given back because the
  -- daily sweep never starts at the same second. Three reads, so three days
  -- of failed reads around one good one prove nothing.
  select p_missing_since is not null
     and p_missing_since <= now() - interval '71 hours'
     and p_missing_reads >= 3;
$$;

comment on function private.park_alert_ended(timestamptz, integer) is
  'Whether an alert has been off the feed long enough to call it over: three days and three complete reads '
  '(decisions § 3207).';

revoke execute on function private.park_alert_ended(timestamptz, integer) from public, anon, authenticated;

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
  select (now() at time zone p.timezone)::date into v_today
    from parks p where p.id = p_park_id and p.agency = 'nps' and p.is_active;
  if not found then
    raise exception 'settle_park_alert_closures: % is not an active National Park Service park', p_park_id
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
           case v_reason
             when 'alert_ended' then 'NPS alert ended: '
             else 'NPS alert''s end date passed: '
           end || a.title,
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
  'actor. With the park_course_alert_reopen flag off it only records ready_at (decisions § 3207).';

revoke execute on function public.settle_park_alert_closures(uuid, text[], boolean, jsonb) from public, anon, authenticated;
grant execute on function public.settle_park_alert_closures(uuid, text[], boolean, jsonb) to service_role;

-- ── What the jobs did ───────────────────────────────────────────────────────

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
       where c.reopen_action_id is null and c.ready_at >= v_since)
  );
end;
$$;

comment on function public.admin_park_alert_activity(integer) is
  'For app admins (42501 otherwise): over the last p_days, the status changes made with no actor (changes), the '
  'reopenings recorded while park_course_alert_reopen was off (held), and how the alert flags first seen in the '
  'period stand now (outcomes; one flag per course an alert may affect) (decisions § 3207).';

revoke execute on function public.admin_park_alert_activity(integer) from public, anon;
grant execute on function public.admin_park_alert_activity(integer) to authenticated;
