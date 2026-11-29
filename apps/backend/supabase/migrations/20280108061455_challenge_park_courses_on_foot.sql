-- A park_courses challenge counts only on-foot runs (issue #1455, decisions
-- § 2617; follow-up to 20280108051455).
--
-- challenge_leaderboard and recompute_challenge_completion count a
-- participant's park courses with `(v_activity_type is null or
-- r.activity_type = v_activity_type)`, so a park_courses challenge with no
-- activity type ranked rides and awarded its challenge badge for them. The
-- park_courses branch of each now also asks private.run_counts_on_boards, the
-- one on-foot rule the boards use. A challenge that names an activity type is
-- unchanged unless that type is `cycle`, which now counts no park course;
-- every other metric (distance, duration, vert, activity_count, streak_days)
-- is untouched, since a cycling distance challenge is a real thing.
--
-- Both are recreated with their complete live bodies (20271123002404, the
-- latest definition of each) plus the one predicate. A badge already awarded
-- is not revoked.
--
-- ── Online safety (docs/backend/migration_locks.md) ──
-- Function DDL only: no table lock, no scan. Signatures are unchanged, so
-- `create or replace` keeps every grant.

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
               and private.run_counts_on_boards(e.run_id)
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
               and private.run_counts_on_boards(e.run_id)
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
     and private.run_counts_on_boards(e.run_id)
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

