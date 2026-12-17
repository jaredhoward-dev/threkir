-- Routes store only the line's points: each `routes.waypoints` entry is
-- `{lat, lng}` plus an optional `ele`, whichever client or import wrote it.
--
--   * private.route_line_points(jsonb): an array of points reduced to that
--     shape. Values are kept as written, so a line already in the shape comes
--     back equal and the catalogue loaders' `is distinct from` comparison
--     still reads an unchanged course as unchanged.
--   * routes_canonical_waypoints: applies it to every insert, and to every
--     update that sets `waypoints`. BEFORE triggers fire in name order, so it
--     runs ahead of routes_geom_trigger and routes_start_point_trigger, which
--     derive from the line it leaves.
--   * clip_route_for_viewer: live body 20270802000003, returning the same shape
--     to a non-owner. clip_track_for_user is unchanged: run tracks share it.
--   * routes_flag_linked_race_course: live body 20271114002381, now skipped when
--     only the stored shape changed, so a linked race does not show its course
--     as updated when the line did not move.
--
-- Rows already stored are brought to the shape by 20280215110100.
--
-- ── Locks (docs/backend/migration_locks.md) ──
-- CREATE TRIGGER takes SHARE ROW EXCLUSIVE on `routes`, catalogue-only; readers
-- proceed. Everything else is function DDL.

create function private.route_line_points(p_waypoints jsonb)
returns jsonb
language sql
immutable
parallel safe
set search_path = ''
as $$
  select case when jsonb_typeof(p_waypoints) = 'array' then (
    select coalesce(jsonb_agg(
             case when jsonb_typeof(p.value -> 'ele') in ('number', 'null')
               then jsonb_build_object('lat', p.value -> 'lat', 'lng', p.value -> 'lng', 'ele', p.value -> 'ele')
               else jsonb_build_object('lat', p.value -> 'lat', 'lng', p.value -> 'lng')
             end
             order by p.ord), '[]'::jsonb)
      from jsonb_array_elements(p_waypoints) with ordinality p(value, ord)
     where jsonb_typeof(p.value -> 'lat') in ('number', 'string')
       and jsonb_typeof(p.value -> 'lng') in ('number', 'string')
       and p.value -> 'offTrack' is distinct from 'true'::jsonb
  ) else p_waypoints end;
$$;

comment on function private.route_line_points(jsonb) is
  'A route line as routes.waypoints stores it: {lat, lng} plus an optional ele per point, in order. A point without a position, or flagged offTrack, is not on the line. A value that is not an array is returned as is, for the caller to refuse.';

revoke execute on function private.route_line_points(jsonb) from public, anon, authenticated;

-- Definer so every role that may write a route can reach the helper without a
-- grant on it.
create function private.routes_canonical_waypoints()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  new.waypoints := private.route_line_points(new.waypoints);
  return new;
end;
$$;

revoke execute on function private.routes_canonical_waypoints() from public, anon, authenticated;

create trigger routes_canonical_waypoints
  before insert or update of waypoints on public.routes
  for each row execute function private.routes_canonical_waypoints();

create or replace function clip_route_for_viewer(p_route_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = public, extensions, private, pg_temp
as $$
declare
  v_caller uuid := auth.uid();
  v_owner uuid;
  v_is_public boolean;
  v_shadow_hidden boolean;
  v_followers_only boolean;
  v_club_id uuid;
  v_waypoints jsonb;
  v_visible boolean;
begin
  select user_id, is_public, shadow_hidden, followers_only, club_id, waypoints
    into v_owner, v_is_public, v_shadow_hidden, v_followers_only, v_club_id, v_waypoints
    from routes where id = p_route_id;

  if v_owner is null then
    raise exception 'route not found' using errcode = 'P0002';
  end if;

  -- Visibility gate, mirroring private.is_route_visible_to:
  --   - users own their routes (auth.uid() = user_id), hidden or not
  --   - public routes are readable by anyone UNLESS shadow-hidden
  --   - active club members read club routes, hidden or not
  --   - a follower of a followers_only route, or a named recipient of a
  --     route_shares grant, unless shadow-hidden (audience sharing gate)
  v_visible := (v_caller is not null and v_caller = v_owner)
            or (v_is_public = true and v_shadow_hidden = false);
  if not v_visible and v_club_id is not null and v_caller is not null then
    if private.is_club_member(v_club_id) then
      v_visible := true;
    end if;
  end if;
  if not v_visible and v_caller is not null and v_shadow_hidden = false then
    if private.route_audience_admits(p_route_id, v_owner, v_followers_only, v_caller) then
      v_visible := true;
    end if;
  end if;

  if not v_visible then
    raise exception 'route not visible' using errcode = '42501';
  end if;

  -- Owner gets unclipped waypoints.
  if v_caller is not null and v_caller = v_owner then
    return coalesce(v_waypoints, '[]'::jsonb);
  end if;

  -- Non-owner: delegate the zone walk to clip_track_for_user so the
  -- runs and routes paths share one implementation. clip_track_for_user
  -- handles the empty / non-array / oversize cases internally. Run tracks use
  -- that function too, so the route's point shape is applied here, after it.
  return private.route_line_points(
    clip_track_for_user(v_owner, coalesce(v_waypoints, '[]'::jsonb))
  );
end;
$$;

grant execute on function clip_route_for_viewer(uuid) to anon, authenticated;

create or replace function routes_flag_linked_race_course()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  if private.route_line_points(old.waypoints) is not distinct from new.waypoints then
    return null;
  end if;
  update race_listings
     set course_updated_at = now()
   where route_id = new.id;
  return null;
end;
$$;

revoke execute on function routes_flag_linked_race_course() from public, anon, authenticated;
