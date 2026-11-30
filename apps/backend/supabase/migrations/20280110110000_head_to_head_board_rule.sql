-- head_to_head's catalogue branch follows the board rule (issue #1494,
-- decisions § 2637).
--
-- The catalogue branch compared every `ok` effort on a public run of the
-- requested type, so a park time on a run the boards keep off (a `manual`,
-- `trainer` or `flagged` import provenance, decisions § 2623) still showed on
-- the head-to-head card. For an on-foot type it now asks the one rule every
-- board reader asks, private.effort_counts_on_boards(run_id, state): the
-- run-level rule (on foot, provenance recorded or absent) and state = 'ok'.
-- The explicit `cycle` mode (and any other type that is not on foot) keeps
-- its 20280108154723 filter, `state = 'ok'`: rides count on no board, and
-- folding them into the board rule would empty that mode rather than apply
-- provenance to it. The route and route-segment branches are unchanged.
-- Otherwise 20280108154723's body unchanged.
--
-- ── Online safety (docs/backend/migration_locks.md) ──
-- Function DDL only: no table lock, no scan. The signature is unchanged, so
-- `create or replace` keeps every grant; they are restated as written in
-- 20271104000003.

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
       and case
             when private.is_on_foot_activity(p_activity_type)
               then private.effort_counts_on_boards(ge.run_id, ge.state)
             else ge.state = 'ok'
           end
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

revoke execute on function public.head_to_head(text, uuid, uuid, text) from public, anon;
grant execute on function public.head_to_head(text, uuid, uuid, text) to authenticated;
