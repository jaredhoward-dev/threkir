-- An effort state for catalogue efforts (issue #1455 Phase 2, decisions
-- § 2626).
--
-- global_segment_efforts gains:
--   state             'ok' | 'excluded' | 'under_review', not null, default
--                     'ok'. Every existing row is `ok` through the default
--                     (no backfill).
--   state_reason      the one plain sentence the runner is shown; required
--                     when state is not `ok`, at most 500 characters.
-- A restore to `ok` may keep the reason of the restore itself.
--
-- Who decided, and when, is NOT on this table: the runner reads their own
-- row, and the owner decided they should not see the decider. Every state
-- change is written by a trigger to private.segment_effort_state_log
-- (effort, old and new state, reason, decided_by, decided_at), which no
-- client role can read. decided_by is auth.uid() of the writing session: an
-- admin path that runs under the admin's JWT records them, a service-role or
-- system write records null.
--
-- Who sees what:
--   * Boards, records, badges, month notices and challenges. Every
--     BOARD_READER now calls private.effort_counts_on_boards(run_id, state):
--     the run-level rule (private.run_counts_on_boards: on foot, provenance
--     recorded or absent) AND state = 'ok'. One call, so
--     scripts/check_shared_constants.mjs can keep requiring a single rule of
--     every reader. head_to_head's catalogue branch reads only `ok` too.
--   * The base table. The select policy shows a non-ok effort only to its
--     owner, so a direct PostgREST read (and the invoker-rights ranks
--     function) never shows anyone else an excluded or held time.
--   * The owner. run_park_course_times (owner-only already) now returns
--     state and state_reason, with no season or month place for a non-ok
--     effort, because the leaderboards it reads leave it out.
--
-- Writes: the owner's insert policy accepts only a plain `ok` row with no
-- reason, so the web fallback writer cannot pre-exclude its own effort. The owner's delete policy now covers only `ok` efforts, so an
-- excluded or held effort cannot be deleted and re-inserted as `ok`; the
-- fallback's re-match then leaves it in place (its delete removes nothing and
-- its upsert ignores the duplicate). There is still no update policy: only
-- the service role changes a state. record_segment_match upserts on
-- (global_segment_id, run_id) and its update sets only the timing columns,
-- so a re-score keeps the state.
--
-- Exclude, never delete: a non-ok effort stays in the owner's history.
-- A mocked fix (decisions § 2624) still refuses the effort in the matcher and
-- writes no row; see § 2626 for why it does not become `excluded`.
--
-- ── Online safety (docs/backend/migration_locks.md) ──
-- ADD COLUMN with a constant default or nullable is catalogue-only. The log
-- table is new and empty; its foreign key takes SHARE ROW EXCLUSIVE on
-- global_segment_efforts for an instant and scans only the empty log. The two
-- CREATE TRIGGERs take the same lock, no scan. Both
-- CHECKs land NOT VALID and are validated by 20280108154724 in its own
-- transaction. Policy and function DDL take no scan. The readers keep their
-- signatures, so `create or replace` keeps every grant; run_park_course_times
-- changes its row type, so it is dropped, recreated and re-granted.

alter table public.global_segment_efforts
  add column state text not null default 'ok';

alter table public.global_segment_efforts
  add column state_reason text;

alter table public.global_segment_efforts
  add constraint global_segment_efforts_state_check
    check (state in ('ok', 'excluded', 'under_review')) not valid;

alter table public.global_segment_efforts
  add constraint global_segment_efforts_state_decision_check
    check (
      (state_reason is null or length(btrim(state_reason)) between 1 and 500)
      and (state = 'ok' or state_reason is not null)
    ) not valid;

comment on column public.global_segment_efforts.state is
  'ok | excluded | under_review. Boards, records, badges, notices and challenges count only ok (private.effort_counts_on_boards); a non-ok effort is visible to its owner only. Decisions § 2626.';
comment on column public.global_segment_efforts.state_reason is
  'The plain sentence the runner is shown for a non-ok state. Required unless state is ok.';

-- ─── the decision log ─────────────────────────────────────────────────────

create table private.segment_effort_state_log (
  id          bigint generated always as identity primary key,
  effort_id   uuid not null references public.global_segment_efforts(id) on delete cascade,
  old_state   text,
  new_state   text not null,
  reason      text,
  decided_by  uuid,
  decided_at  timestamptz not null default now()
);

create index segment_effort_state_log_effort_id
  on private.segment_effort_state_log (effort_id);

revoke all on private.segment_effort_state_log from public, anon, authenticated;
grant select, insert on private.segment_effort_state_log to service_role;

comment on table private.segment_effort_state_log is
  'Every global_segment_efforts state change: old and new state, reason, decided_by (auth.uid() of the writer; null = service role or system) and when. Not readable by anon or authenticated, so the runner never sees the decider. Rows go with the effort (erasure). Decisions § 2626.';

create or replace function private.log_segment_effort_state()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  insert into private.segment_effort_state_log (effort_id, old_state, new_state, reason, decided_by)
  values (
    new.id,
    case when tg_op = 'UPDATE' then old.state end,
    new.state,
    new.state_reason,
    (select auth.uid())
  );
  return null;
end;
$$;

create trigger global_segment_efforts_log_state_insert
  after insert on public.global_segment_efforts
  for each row
  when (new.state <> 'ok')
  execute function private.log_segment_effort_state();

create trigger global_segment_efforts_log_state_update
  after update of state, state_reason on public.global_segment_efforts
  for each row
  when (old.state is distinct from new.state or old.state_reason is distinct from new.state_reason)
  execute function private.log_segment_effort_state();

-- ─── the one rule every board reader asks ─────────────────────────────────

create or replace function private.effort_counts_on_boards(p_run_id uuid, p_state text)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(p_state = 'ok', false) and private.run_counts_on_boards(p_run_id);
$$;

revoke execute on function private.effort_counts_on_boards(uuid, text) from public;
grant execute on function private.effort_counts_on_boards(uuid, text) to anon, authenticated, service_role;

-- ─── policies ─────────────────────────────────────────────────────────────

alter policy "efforts readable when segment active and run visible" on public.global_segment_efforts
  using (
    exists (
      select 1 from public.global_segments gs
       where gs.id = global_segment_efforts.global_segment_id
         and gs.is_active = true
    )
    and private.is_run_visible_to(run_id, (select auth.uid()))
    and (state = 'ok' or user_id = (select auth.uid()))
  );

alter policy "run owner inserts catalogue efforts on their runs" on public.global_segment_efforts
  with check (
    (select auth.uid()) = user_id
    and exists (
      select 1 from public.runs
       where runs.id = global_segment_efforts.run_id
         and runs.user_id = (select auth.uid())
    )
    and exists (
      select 1 from public.global_segments gs
       where gs.id = global_segment_efforts.global_segment_id
         and gs.is_active = true
    )
    and not private.global_segment_course_closed(global_segment_efforts.global_segment_id)
    and state = 'ok'
    and state_reason is null
  );

alter policy "catalogue effort owner deletes" on public.global_segment_efforts
  using ((select auth.uid()) = user_id and state = 'ok');

-- ─── readers, each with its complete live body ────────────────────────────
-- Each `private.run_counts_on_boards(x.run_id)` becomes
-- `private.effort_counts_on_boards(x.run_id, x.state)`; nothing else changes.

-- global_segment_leaderboard: 20280108051455_boards_on_foot_only.sql, 1 call(s) switched.
create or replace function public.global_segment_leaderboard(
  p_segment_id uuid,
  p_gender text default null,
  p_age_band text default null,
  p_limit integer default 50,
  p_club_id uuid default null,
  p_season integer default null,
  p_month integer default null
)
returns table (
  effort_id uuid,
  user_id uuid,
  run_id uuid,
  time_seconds integer,
  started_at timestamptz,
  display_name text,
  avatar_url text,
  gender text,
  age integer
)
language plpgsql
stable
security definer
set search_path = public, private
as $$
declare
  age_min integer := null;
  age_max integer := null;
  caller uuid := auth.uid();
  v_tz text;
begin
  if caller is null then
    raise exception 'global_segment_leaderboard requires an authenticated caller'
      using errcode = '42501';
  end if;

  if p_age_band is not null then
    if p_age_band = '75+' then
      age_min := 75;
      age_max := 200;
    elsif p_age_band ~ '^[0-9]+-[0-9]+$' then
      age_min := split_part(p_age_band, '-', 1)::integer;
      age_max := split_part(p_age_band, '-', 2)::integer;
    else
      raise exception 'global_segment_leaderboard: invalid p_age_band %', p_age_band
        using errcode = '22023';
    end if;
  end if;

  if p_season is not null and p_season not between 2000 and 2200 then
    raise exception 'global_segment_leaderboard: invalid p_season %', p_season
      using errcode = '22023';
  end if;

  -- A month names one month of one year: alone it would mean "every
  -- November", which no board shows.
  if p_month is not null and (p_season is null or p_month not between 1 and 12) then
    raise exception 'global_segment_leaderboard: invalid p_month % (needs p_season and 1-12)', p_month
      using errcode = '22023';
  end if;

  -- A club filter only applies when the caller is a member of that club;
  -- otherwise it collapses to empty rather than leaking membership.
  if p_club_id is not null and not is_club_member(p_club_id) then
    return;
  end if;

  select p.timezone into v_tz
  from public.park_courses pc
  join public.parks p on p.id = pc.park_id
  where pc.global_segment_id = p_segment_id;
  v_tz := coalesce(v_tz, 'UTC');

  return query
  with best_per_athlete as (
    -- Each athlete's fastest effort the caller is allowed to see. All
    -- gender/age/club/visibility/block/season/month filters live HERE so the
    -- reduction ranks over the visible set — a hidden faster effort can't
    -- suppress a slower visible one for the same athlete.
    select distinct on (se.user_id)
      se.id           as effort_id,
      se.user_id      as user_id,
      se.run_id       as run_id,
      se.time_seconds as time_seconds,
      se.started_at   as started_at
    from public.global_segment_efforts se
    join public.global_segments      gs on gs.id = se.global_segment_id
    join public.user_profiles        up on up.id = se.user_id
    where se.global_segment_id = p_segment_id
      and gs.is_active = true
      and private.is_run_visible_to(se.run_id, caller)
      -- Boards count only on-foot activities (issue #1455): one rule, here.
      and private.effort_counts_on_boards(se.run_id, se.state)
      -- Block-aware: hide efforts by users the caller has blocked (or who
      -- have blocked the caller). Own effort survives (block of self is false).
      and not is_blocked_either_way(caller, se.user_id)
      and (
        p_season is null
        or extract(year from (se.started_at at time zone v_tz))::integer = p_season
      )
      and (
        p_month is null
        or extract(month from (se.started_at at time zone v_tz))::integer = p_month
      )
      and (p_gender is null or up.gender = p_gender)
      and (
        p_age_band is null
        or (
          up.date_of_birth is not null
          and up.health_data_consent_at is not null
          and extract(year from age(up.date_of_birth))::integer between age_min and age_max
        )
      )
      and (
        p_club_id is null
        or exists (
          select 1 from public.club_members cm
          where cm.club_id = p_club_id
            and cm.user_id = se.user_id
            and cm.status = 'active'
        )
      )
    order by se.user_id, se.time_seconds asc, se.started_at asc
  )
  select
    b.effort_id,
    b.user_id,
    b.run_id,
    b.time_seconds::integer                                    as time_seconds,
    b.started_at,
    case when up.shadow_hidden = false or up.id = caller
      then up.display_name end                                 as display_name,
    case when up.shadow_hidden = false or up.id = caller
      then up.avatar_url end                                   as avatar_url,
    case when b.user_id = caller then up.gender else null end  as gender,
    case
      when b.user_id = caller
       and up.date_of_birth is not null
       and up.health_data_consent_at is not null
        then extract(year from age(up.date_of_birth))::integer
      else null
    end                                                        as age
  from best_per_athlete b
  join public.user_profiles up on up.id = b.user_id
  order by b.time_seconds asc, b.started_at asc
  limit p_limit;
end;
$$;

-- global_segment_completions: 20280108051455_boards_on_foot_only.sql, 1 call(s) switched.
create or replace function public.global_segment_completions(
  p_segment_id uuid,
  p_season integer default null,
  p_limit integer default 50,
  p_month integer default null
)
returns table (
  user_id uuid,
  completions integer,
  last_completed_at timestamptz,
  display_name text,
  avatar_url text
)
language plpgsql
stable
security definer
set search_path = public, private
as $$
declare
  caller uuid := auth.uid();
  v_tz text;
begin
  if caller is null then
    raise exception 'global_segment_completions requires an authenticated caller'
      using errcode = '42501';
  end if;

  if p_season is not null and p_season not between 2000 and 2200 then
    raise exception 'global_segment_completions: invalid p_season %', p_season
      using errcode = '22023';
  end if;

  if p_month is not null and (p_season is null or p_month not between 1 and 12) then
    raise exception 'global_segment_completions: invalid p_month % (needs p_season and 1-12)', p_month
      using errcode = '22023';
  end if;

  select p.timezone into v_tz
  from public.park_courses pc
  join public.parks p on p.id = pc.park_id
  where pc.global_segment_id = p_segment_id;
  v_tz := coalesce(v_tz, 'UTC');

  return query
  with per_athlete as (
    select
      se.user_id,
      count(distinct (se.started_at at time zone v_tz)::date)::integer as completions,
      max(se.started_at)                                              as last_completed_at
    from public.global_segment_efforts se
    join public.global_segments gs on gs.id = se.global_segment_id
    where se.global_segment_id = p_segment_id
      and gs.is_active = true
      and private.is_run_visible_to(se.run_id, caller)
      -- Boards count only on-foot activities (issue #1455): one rule, here.
      and private.effort_counts_on_boards(se.run_id, se.state)
      and not is_blocked_either_way(caller, se.user_id)
      and (
        p_season is null
        or extract(year from (se.started_at at time zone v_tz))::integer = p_season
      )
      and (
        p_month is null
        or extract(month from (se.started_at at time zone v_tz))::integer = p_month
      )
    group by se.user_id
  )
  select
    a.user_id,
    a.completions,
    a.last_completed_at,
    case when up.shadow_hidden = false or up.id = caller
      then up.display_name end as display_name,
    case when up.shadow_hidden = false or up.id = caller
      then up.avatar_url end   as avatar_url
  from per_athlete a
  join public.user_profiles up on up.id = a.user_id
  order by a.completions desc, a.last_completed_at asc
  limit greatest(1, least(coalesce(p_limit, 50), 200));
end;
$$;

-- park_course_month_runners: 20280108051455_boards_on_foot_only.sql, 1 call(s) switched.
create or replace function public.park_course_month_runners(p_park_id uuid)
returns table (
  course_id uuid,
  runners integer
)
language plpgsql
stable
security definer
set search_path = public, private
as $$
declare
  caller uuid := auth.uid();
  v_tz text;
  v_month_start timestamp;
begin
  if caller is null then
    raise exception 'park_course_month_runners requires an authenticated caller'
      using errcode = '42501';
  end if;

  select p.timezone into v_tz
  from public.parks p
  where p.id = p_park_id
    and p.is_active;
  if v_tz is null then
    return;
  end if;

  v_month_start := date_trunc('month', now() at time zone v_tz);

  return query
  select pc.id, count(distinct se.user_id)::integer
  from public.park_courses pc
  join public.global_segments gs on gs.id = pc.global_segment_id and gs.is_active
  join public.global_segment_efforts se on se.global_segment_id = pc.global_segment_id
  where pc.park_id = p_park_id
    and se.started_at >= (v_month_start at time zone v_tz)
    and se.started_at < ((v_month_start + interval '1 month') at time zone v_tz)
    and private.is_run_visible_to(se.run_id, caller)
    and private.effort_counts_on_boards(se.run_id, se.state)
    and not is_blocked_either_way(caller, se.user_id)
  group by pc.id;
end;
$$;

-- enqueue_park_course_month_notices: 20280108051455_boards_on_foot_only.sql, 1 call(s) switched.
create or replace function public.enqueue_park_course_month_notices(p_now timestamptz default now())
returns integer
language plpgsql
security definer
set search_path = public
as $$
declare
  v_count integer;
begin
  if not coalesce(
    (select f.enabled from private.feature_flags f where f.name = 'park_course_month_notices'),
    false
  ) then
    return 0;
  end if;

  -- A ledger row can suppress nothing once its month is past every zone's
  -- three-day window, which 70 days after its 1st always is.
  delete from private.park_course_month_notices
   where month < (p_now at time zone 'UTC')::date - 70;

  with courses as (
    select pc.id as course_id,
           pc.global_segment_id,
           p.timezone,
           date_trunc('month', p_now at time zone p.timezone) as this_month,
           (p_now at time zone p.timezone) as local_now
      from park_courses pc
      join parks p on p.id = pc.park_id and p.is_active
      join global_segments gs on gs.id = pc.global_segment_id and gs.is_active
  ),
  closing as (
    select c.course_id,
           c.global_segment_id,
           c.timezone,
           (c.this_month - interval '1 month')::date as month,
           -- The instants of local midnight on the two 1sts, padded a day so
           -- the range only narrows the read; the month test below is exact.
           ((c.this_month - interval '1 month') at time zone c.timezone) - interval '1 day' as read_from,
           (c.this_month at time zone c.timezone) + interval '1 day' as read_to
      from courses c
     where c.local_now < c.this_month + interval '3 days'
  ),
  best as (
    select cl.course_id,
           cl.month,
           e.user_id,
           greatest(1, round(min(e.time_seconds)))::integer as time_s
      from closing cl
      join global_segment_efforts e
        on e.global_segment_id = cl.global_segment_id
       and e.started_at >= cl.read_from
       and e.started_at < cl.read_to
       and date_trunc('month', e.started_at at time zone cl.timezone)::date = cl.month
       and private.effort_counts_on_boards(e.run_id, e.state)
      left join user_settings us on us.user_id = e.user_id
     where (us.prefs ->> 'notify_park_course_month') is distinct from 'off'
     group by cl.course_id, cl.month, e.user_id
  ),
  claimed as (
    insert into private.park_course_month_notices (park_course_id, month, user_id)
    select course_id, month, user_id from best
    on conflict (park_course_id, month, user_id) do nothing
    returning park_course_id, month, user_id
  )
  insert into notifications (user_id, kind, park_course_id, park_course_month, park_course_time_s)
  select b.user_id, 'park_course_month_closed', b.course_id, b.month, b.time_s
    from best b
    join claimed c
      on c.park_course_id = b.course_id
     and c.month = b.month
     and c.user_id = b.user_id;

  get diagnostics v_count = row_count;
  return v_count;
end;
$$;

-- global_segment_effort_ranks: 20280108051455_boards_on_foot_only.sql, 2 call(s) switched.
create or replace function global_segment_effort_ranks(p_run_id uuid)
returns table (
  effort_id uuid,
  rank integer
)
language sql
stable
security invoker
set search_path = public
as $$
  select
    e.id as effort_id,
    (
      1 + (
        select count(*)
        from (
          select distinct f.user_id
          from public.global_segment_efforts f
          where f.global_segment_id = e.global_segment_id
            and f.time_seconds < e.time_seconds
            and f.user_id <> e.user_id
            and private.effort_counts_on_boards(f.run_id, f.state)
        ) rival
        where not private.viewer_blocks(rival.user_id)
      )
    )::integer as rank
  from public.global_segment_efforts e
  where e.run_id = p_run_id
    and private.effort_counts_on_boards(e.run_id, e.state);
$$;

-- achievement_tiers_met: 20280108141455_boards_import_provenance.sql, 2 call(s) switched.
create or replace function achievement_tiers_met(p_user uuid)
returns table (
  badge_key   text,
  tier        text,
  source_kind text,
  source_id   uuid,
  value_num   double precision,
  rank        integer
)
language sql
stable
security invoker
set search_path = public
as $$
  with eligible as (
    select id, distance_m, activity_type, started_at
    from runs
    where user_id = p_user
      and source in ('app', 'watch', 'strava', 'garmin', 'healthkit', 'healthconnect', 'parkrun', 'race')
      and is_dnf = false
  ),
  dist as (
    select
      coalesce(max(distance_m) filter (where activity_type <> 'cycle'), 0)::double precision as longest_m,
      coalesce(sum(distance_m), 0)::double precision as lifetime_m
    from eligible
    where distance_m is not null
  ),
  longest_run as (
    select id
    from eligible
    where activity_type <> 'cycle'
      and distance_m is not null
    order by distance_m desc, started_at asc
    limit 1
  ),
  run_days as (
    select distinct (started_at at time zone 'UTC')::date as d
    from eligible
  ),
  grouped as (
    select d - (row_number() over (order by d))::int as grp
    from run_days
  ),
  streak as (
    select coalesce(max(cnt), 0)::double precision as best
    from (select count(*) as cnt from grouped group by grp) s
  ),
  prs as (
    select count(*)::double precision as n
    from personal_records
    where user_id = p_user
  ),
  plans as (
    select count(*)::double precision as n
    from training_plans
    where user_id = p_user and status = 'completed' and is_template = false
  ),
  done_courses as (
    select distinct pc.id as course_id, pc.park_id, pc.status
    from global_segment_efforts e
    join eligible r on r.id = e.run_id and private.effort_counts_on_boards(e.run_id, e.state)
    join park_courses pc on pc.global_segment_id = e.global_segment_id
    join parks pk on pk.id = pc.park_id and pk.is_active
    where e.user_id = p_user
  ),
  park_totals as (
    select pc.park_id, pk.region_code, count(*) as open_courses
    from park_courses pc
    join parks pk on pk.id = pc.park_id and pk.is_active
    where pc.status <> 'closed'
    group by pc.park_id, pk.region_code
  ),
  park_done as (
    select t.park_id, t.region_code, t.open_courses,
           count(d.course_id) filter (where d.status <> 'closed') as done_open
    from park_totals t
    left join done_courses d on d.park_id = t.park_id
    group by t.park_id, t.region_code, t.open_courses
  ),
  region_done as (
    select region_code
    from park_done
    group by region_code
    having count(*) >= 3 and bool_and(done_open > 0)
  ),
  parks_agg as (
    select
      (select count(*) from done_courses)::double precision as courses,
      (select count(*) from park_done where open_courses >= 2 and done_open = open_courses)::double precision as complete_parks,
      (select count(*) from region_done)::double precision as regions
  ),
  park_months as (
    select count(distinct date_trunc('month', e.started_at at time zone pk.timezone))::double precision as n
    from global_segment_efforts e
    join eligible r on r.id = e.run_id and private.effort_counts_on_boards(e.run_id, e.state)
    join park_courses pc on pc.global_segment_id = e.global_segment_id
    join parks pk on pk.id = pc.park_id and pk.is_active
    where e.user_id = p_user
  )
  select 'distance_single'::text, t.tier, 'distance'::text,
         (select id from longest_run), d.longest_m, t.rank
  from dist d, (values ('bronze',5000,1),('silver',21097,2),('gold',42195,3),('platinum',50000,4)) as t(tier,thr,rank)
  where d.longest_m >= t.thr
  union all
  select 'distance_lifetime', t.tier, 'distance', null::uuid, d.lifetime_m, t.rank
  from dist d, (values ('bronze',100000,1),('silver',500000,2),('gold',1000000,3),('platinum',5000000,4)) as t(tier,thr,rank)
  where d.lifetime_m >= t.thr
  union all
  select 'streak', t.tier, 'streak', null::uuid, s.best, t.rank
  from streak s, (values ('bronze',7,1),('silver',30,2),('gold',100,3),('platinum',365,4)) as t(tier,thr,rank)
  where s.best >= t.thr
  union all
  select 'pr', t.tier, 'pr', null::uuid, p.n, t.rank
  from prs p, (values ('bronze',1,1),('silver',3,2),('gold',5,3)) as t(tier,thr,rank)
  where p.n >= t.thr
  union all
  select 'plan_finisher', t.tier, 'plan', null::uuid, p.n, t.rank
  from plans p, (values ('bronze',1,1),('silver',3,2),('gold',10,3)) as t(tier,thr,rank)
  where p.n >= t.thr
  union all
  select 'park_courses', t.tier, 'segment', null::uuid, a.courses, t.rank
  from parks_agg a, (values ('bronze',1,1),('silver',5,2),('gold',10,3),('platinum',25,4)) as t(tier,thr,rank)
  where a.courses >= t.thr
  union all
  select 'park_complete', t.tier, 'segment', null::uuid, a.complete_parks, t.rank
  from parks_agg a, (values ('bronze',1,1),('silver',3,2),('gold',10,3)) as t(tier,thr,rank)
  where a.complete_parks >= t.thr
  union all
  select 'park_passport', t.tier, 'segment', null::uuid, a.regions, t.rank
  from parks_agg a, (values ('bronze',1,1),('silver',3,2),('gold',10,3)) as t(tier,thr,rank)
  where a.regions >= t.thr
  union all
  select 'park_months', t.tier, 'segment', null::uuid, m.n, t.rank
  from park_months m, (values ('bronze',3,1),('silver',6,2),('gold',12,3),('platinum',24,4)) as t(tier,thr,rank)
  where m.n >= t.thr
$$;

-- challenge_leaderboard: 20280108061455_challenge_park_courses_on_foot.sql, 2 call(s) switched.
create or replace function challenge_leaderboard(
  p_challenge_id uuid,
  p_by_team boolean default false
)
returns table (
  user_id uuid,
  display_name text,
  team_club_id uuid,
  value numeric,
  rank bigint
)
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_metric        text;
  v_activity_type text;
  v_starts        timestamptz;
  v_ends          timestamptz;
  v_region        text;
begin
  if not is_challenge_visible(p_challenge_id) then
    return;
  end if;

  select c.metric, c.activity_type, c.starts_at, c.ends_at, c.park_region_code
    into v_metric, v_activity_type, v_starts, v_ends, v_region
  from challenges c
  where c.id = p_challenge_id;

  if v_metric is null then
    return;
  end if;

  if p_by_team then
    return query
    with per_team as (
      select
        pp.team_club_id,
        coalesce(
          case v_metric
            when 'distance' then sum(r.distance_m)
            when 'duration' then sum(r.duration_s) filter (where private.run_duration_in_bound(r.duration_s))::numeric
            when 'vert' then sum(coalesce(r.elevation_gain_m, 0))
            when 'activity_count' then count(r.id)::numeric
            when 'streak_days' then count(distinct (r.started_at at time zone 'UTC')::date)::numeric
            when 'park_courses' then (
              select count(distinct pc.id)::numeric
              from challenge_participants tp
              join global_segment_efforts e on e.user_id = tp.user_id
              join runs er
                on er.id = e.run_id
               and er.started_at >= v_starts
               and er.started_at < v_ends
               and er.is_dnf = false
               and (v_activity_type is null or er.activity_type = v_activity_type)
               and private.effort_counts_on_boards(e.run_id, e.state)
              join park_courses pc on pc.global_segment_id = e.global_segment_id and pc.status <> 'closed'
              join parks pk
                on pk.id = pc.park_id
               and pk.is_active
               and (v_region is null or pk.region_code = v_region)
              where tp.challenge_id = p_challenge_id
                and tp.team_club_id is not distinct from pp.team_club_id
            )
          end,
          0
        ) as value
      from challenge_participants pp
      left join runs r
        on r.user_id = pp.user_id
       and r.started_at >= v_starts
       and r.started_at < v_ends
       and r.is_dnf = false
       and (v_activity_type is null or r.activity_type = v_activity_type)
      where pp.challenge_id = p_challenge_id
      group by pp.team_club_id
    )
    select
      null::uuid as user_id,
      null::text as display_name,
      pt.team_club_id,
      pt.value,
      rank() over (order by pt.value desc) as rank
    from per_team pt
    order by rank, pt.team_club_id nulls last;
  else
    return query
    with per_user as (
      select
        pp.user_id,
        pp.team_club_id,
        coalesce(
          case v_metric
            when 'distance' then sum(r.distance_m)
            when 'duration' then sum(r.duration_s) filter (where private.run_duration_in_bound(r.duration_s))::numeric
            when 'vert' then sum(coalesce(r.elevation_gain_m, 0))
            when 'activity_count' then count(r.id)::numeric
            when 'streak_days' then count(distinct (r.started_at at time zone 'UTC')::date)::numeric
            when 'park_courses' then (
              select count(distinct pc.id)::numeric
              from global_segment_efforts e
              join runs er
                on er.id = e.run_id
               and er.started_at >= v_starts
               and er.started_at < v_ends
               and er.is_dnf = false
               and (v_activity_type is null or er.activity_type = v_activity_type)
               and private.effort_counts_on_boards(e.run_id, e.state)
              join park_courses pc on pc.global_segment_id = e.global_segment_id and pc.status <> 'closed'
              join parks pk
                on pk.id = pc.park_id
               and pk.is_active
               and (v_region is null or pk.region_code = v_region)
              where e.user_id = pp.user_id
            )
          end,
          0
        ) as value
      from challenge_participants pp
      left join runs r
        on r.user_id = pp.user_id
       and r.started_at >= v_starts
       and r.started_at < v_ends
       and r.is_dnf = false
       and (v_activity_type is null or r.activity_type = v_activity_type)
      where pp.challenge_id = p_challenge_id
      group by pp.user_id, pp.team_club_id
    )
    select
      pu.user_id,
      case when p.id = auth.uid()
             or (p.shadow_hidden = false
                 and private.profile_visible_to(p.id, auth.uid()))
        then p.display_name end as display_name,
      pu.team_club_id,
      pu.value,
      rank() over (order by pu.value desc) as rank
    from per_user pu
    left join user_profiles p on p.id = pu.user_id
    order by rank, pu.user_id nulls last;
  end if;
end;
$$;

-- recompute_challenge_completion: 20280108061455_challenge_park_courses_on_foot.sql, 1 call(s) switched.
create or replace function recompute_challenge_completion(p_challenge_id uuid, p_user_id uuid)
returns void
language plpgsql
security definer
set search_path to 'public'
as $$
declare
  v_metric        text;
  v_activity_type text;
  v_goal          numeric;
  v_starts        timestamptz;
  v_ends          timestamptz;
  v_region        text;
  v_value         numeric;
begin
  -- auth.uid() is null for the cron sweep / service-role path. For an
  -- authenticated caller it must match the user whose completion is recomputed
  -- — no driving another user's badge / completed_at / notification.
  if auth.uid() is not null and auth.uid() <> p_user_id then
    raise exception
      'recompute_challenge_completion: caller cannot recompute another user'
      using errcode = '42501';
  end if;

  select c.metric, c.activity_type, c.goal_value, c.starts_at, c.ends_at, c.park_region_code
    into v_metric, v_activity_type, v_goal, v_starts, v_ends, v_region
  from challenges c
  where c.id = p_challenge_id;

  if v_metric is null or v_goal is null then
    return;
  end if;

  if not exists (
    select 1 from challenge_participants pp
    where pp.challenge_id = p_challenge_id and pp.user_id = p_user_id
  ) then
    return;
  end if;

  -- Cheap pre-check: skips the aggregate for the already-awarded common case.
  -- NOT the dedupe — the badge insert below is.
  if exists (
    select 1 from challenge_badges b
    where b.challenge_id = p_challenge_id and b.user_id = p_user_id
  ) then
    return;
  end if;

  if v_metric = 'park_courses' then
    select count(distinct pc.id)::numeric
      into v_value
    from global_segment_efforts e
    join runs r
      on r.id = e.run_id
     and r.started_at >= v_starts
     and r.started_at < v_ends
     and r.is_dnf = false
     and (v_activity_type is null or r.activity_type = v_activity_type)
     and private.effort_counts_on_boards(e.run_id, e.state)
    join park_courses pc on pc.global_segment_id = e.global_segment_id and pc.status <> 'closed'
    join parks pk
      on pk.id = pc.park_id
     and pk.is_active
     and (v_region is null or pk.region_code = v_region)
    where e.user_id = p_user_id;
  else
    select coalesce(
      case v_metric
        when 'distance' then sum(r.distance_m)
        when 'duration' then sum(r.duration_s) filter (where private.run_duration_in_bound(r.duration_s))::numeric
        when 'vert' then sum(coalesce(r.elevation_gain_m, 0))
        when 'activity_count' then count(r.id)::numeric
        when 'streak_days' then count(distinct (r.started_at at time zone 'UTC')::date)::numeric
      end,
      0
    )
    into v_value
    from runs r
    where r.user_id = p_user_id
      and r.started_at >= v_starts
      and r.started_at < v_ends
      and r.is_dnf = false
      and (v_activity_type is null or r.activity_type = v_activity_type);
  end if;

  if v_value >= v_goal then
    insert into challenge_badges (user_id, challenge_id, metric, final_value)
    values (p_user_id, p_challenge_id, v_metric, v_value)
    on conflict (user_id, challenge_id) do nothing;

    -- The badge insert is the serialization point. On conflict it inserts no
    -- row and FOUND is false, so the caller that lost the race stops here
    -- rather than emitting a second `challenge_complete` for the same award.
    if not found then
      return;
    end if;

    update challenge_participants
    set completed_at = now()
    where challenge_id = p_challenge_id
      and user_id = p_user_id
      and completed_at is null;

    insert into notifications (user_id, kind, challenge_id)
    values (p_user_id, 'challenge_complete', p_challenge_id);
  end if;
end;
$$;

-- head_to_head: 20271104000003, the catalogue branch reads only `ok` efforts.
create or replace function public.head_to_head(
  p_kind text,
  p_target_id uuid,
  p_friend_id uuid default null,
  p_activity_type text default 'run'
)
returns table (
  friend_id uuid,
  friend_display_name text,
  friend_handle text,
  friend_avatar_url text,
  target_name text,
  my_run_id uuid,
  my_seconds integer,
  my_started_at timestamptz,
  friend_run_id uuid,
  friend_seconds integer,
  friend_started_at timestamptz
)
language plpgsql
stable
security definer
set search_path = public, private
as $$
declare
  v_caller uuid := auth.uid();
  v_name text;
  v_route uuid;
begin
  if v_caller is null then
    raise exception 'head_to_head requires an authenticated caller'
      using errcode = '42501';
  end if;
  if p_kind is null or p_kind not in ('route', 'segment', 'global_segment') then
    raise exception 'head_to_head: invalid p_kind %', p_kind
      using errcode = '22023';
  end if;
  if p_target_id is null or p_friend_id = v_caller then
    return;
  end if;

  if p_kind = 'route' then
    select r.name, r.id into v_name, v_route from public.routes r where r.id = p_target_id;
  elsif p_kind = 'segment' then
    select s.name, s.route_id into v_name, v_route from public.segments s where s.id = p_target_id;
  else
    select gs.name into v_name
      from public.global_segments gs
     where gs.id = p_target_id and gs.is_active = true;
  end if;

  if v_name is null then
    return;
  end if;
  if p_kind <> 'global_segment'
     and (v_route is null or not private.is_route_visible_to(v_route, v_caller)) then
    return;
  end if;

  return query
  with attempts as (
    select r.user_id, r.id as run_id, r.duration_s::integer as seconds, r.started_at
      from public.runs r
     where p_kind = 'route' and r.route_id = p_target_id
       and r.is_public = true and r.followers_only = false and r.is_dnf = false
       and r.distance_m > 100 and r.activity_type = p_activity_type
    union all
    select se.user_id, se.run_id, se.time_seconds::integer, se.started_at
      from public.segment_efforts se
      join public.runs r on r.id = se.run_id
     where p_kind = 'segment' and se.segment_id = p_target_id
       and r.is_public = true and r.followers_only = false and r.is_dnf = false
       and r.activity_type = p_activity_type
    union all
    select ge.user_id, ge.run_id, ge.time_seconds::integer, ge.started_at
      from public.global_segment_efforts ge
      join public.runs r on r.id = ge.run_id
     where p_kind = 'global_segment' and ge.global_segment_id = p_target_id
       and ge.state = 'ok'
       and r.is_public = true and r.followers_only = false and r.is_dnf = false
       and r.activity_type = p_activity_type
  ),
  best as (
    select distinct on (a.user_id) a.user_id, a.run_id, a.seconds, a.started_at
      from attempts a
     where a.seconds > 0
     order by a.user_id, a.seconds asc, a.started_at asc
  ),
  mine as (
    select * from best where best.user_id = v_caller
  ),
  friends as (
    select up.id, up.display_name, up.handle, up.avatar_url
      from public.user_profiles up
     where (p_friend_id is null or up.id = p_friend_id)
       and up.id <> v_caller
       and up.profile_private = false
       and up.shadow_hidden = false
       and exists (select 1 from public.user_follows f
                    where f.follower_id = v_caller and f.followee_id = up.id)
       and exists (select 1 from public.user_follows f
                    where f.follower_id = up.id and f.followee_id = v_caller)
       and not exists (select 1 from public.user_blocks b
                        where (b.blocker_id = v_caller and b.blocked_id = up.id)
                           or (b.blocker_id = up.id and b.blocked_id = v_caller))
  )
  select fr.id, fr.display_name, fr.handle, fr.avatar_url, v_name,
         mine.run_id, mine.seconds, mine.started_at,
         fb.run_id, fb.seconds, fb.started_at
    from mine
    cross join friends fr
    join best fb on fb.user_id = fr.id
   order by lower(coalesce(fr.handle, fr.display_name, '')), fr.id
   limit 100;
end;
$$;

-- ─── run_park_course_times: the owner sees the state and its reason ───────
-- 20271226001343's body plus the two trailing columns.

drop function public.run_park_course_times(uuid);

create function public.run_park_course_times(p_run_id uuid)
returns table (
  effort_id uuid,
  global_segment_id uuid,
  course_name text,
  course_slug text,
  park_name text,
  park_slug text,
  region_code text,
  time_seconds integer,
  started_at timestamptz,
  season integer,
  season_rank integer,
  month integer,
  month_rank integer,
  state text,
  state_reason text
)
language sql
stable
security invoker
set search_path = public
as $$
  select
    e.id,
    e.global_segment_id,
    gs.name,
    pc.slug,
    pk.name,
    pk.slug,
    pk.region_code,
    round(e.time_seconds)::integer,
    e.started_at,
    s.season,
    (
      select l.ord::integer
      from public.global_segment_leaderboard(e.global_segment_id, null, null, 100, null, s.season)
        with ordinality as l(effort_id, user_id, run_id, time_seconds, started_at, display_name, avatar_url, gender, age, ord)
      where l.effort_id = e.id
    ),
    s.month,
    (
      select l.ord::integer
      from public.global_segment_leaderboard(e.global_segment_id, null, null, 100, null, s.season, s.month)
        with ordinality as l(effort_id, user_id, run_id, time_seconds, started_at, display_name, avatar_url, gender, age, ord)
      where l.effort_id = e.id
    ),
    e.state,
    e.state_reason
  from public.global_segment_efforts e
  join public.park_courses pc on pc.global_segment_id = e.global_segment_id
  join public.parks pk on pk.id = pc.park_id
  join public.global_segments gs on gs.id = e.global_segment_id
  cross join lateral (
    select
      extract(year from (e.started_at at time zone pk.timezone))::integer as season,
      extract(month from (e.started_at at time zone pk.timezone))::integer as month
  ) s
  where e.run_id = p_run_id
    and e.user_id = (select auth.uid())
  order by e.started_at, gs.name;
$$;
revoke execute on function public.run_park_course_times(uuid) from public, anon;
grant execute on function public.run_park_course_times(uuid) to authenticated, service_role;
