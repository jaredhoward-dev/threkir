-- A club row is either a club or the hidden host of one posted group run
-- (issue #1623, decisions § 2982, docs/features/clubless_group_runs.md).
--
-- `clubs.kind` is 'club' for every club there is and 'host' for the club the
-- post_group_run RPC creates around a single public run. A host club is never
-- listed, searched, counted or joined as a club; its one event is what the
-- discovery readers show. Nothing a client sends writes the column: it joins
-- the moderation and derived columns in freeze_club_managed_columns(), so a
-- client insert is always a 'club' and a client update keeps the old kind.
-- The only writer of 'host' is post_group_run (SECURITY DEFINER, so the
-- trigger's anon / authenticated branch does not run for it).
--
-- A host club's own columns do not change through a client write either: a
-- client UPDATE of a host club keeps the whole old row (name, slug,
-- is_public, join_policy, location, description, avatar, links). The host
-- edits their run through the event, and the host club's point and label
-- follow the event's meeting point by a trigger on events (20280214100003),
-- which runs as its owner and so passes this one.
--
-- The trigger body is re-emitted in full from 20270819001953 with the one
-- column added, because `create or replace` replaces the whole definition.
--
-- ── Locks (docs/backend/migration_locks.md) ──
-- `clubs` is small and bounded and not in the guarded set. ADD COLUMN with a
-- constant default is a catalog change (no rewrite). The CHECK is added NOT
-- VALID, an instant catalog change; 20280214100001 validates it in its own
-- transaction. The function statements lock no table.

set search_path = public, extensions;

alter table clubs add column kind text not null default 'club';

alter table clubs
  add constraint clubs_kind_check
  check (kind in ('club', 'host'))
  not valid;

comment on column clubs.kind is
  '''club'' for a club; ''host'' for the hidden club post_group_run creates '
  'around one posted public run (issue #1623, decisions § 2982). Host clubs '
  'are left out of every club list, search, count and join path. Frozen for '
  'client roles by freeze_club_managed_columns().';

-- `clubs` SELECT is column-granted (20260801_001 lockdown), so a new column
-- is deny-by-default. Whether a row is a host club is what the clients need
-- to send a host club's page to its run, and it says nothing private.
grant select (kind) on clubs to authenticated, anon;

create or replace function freeze_club_managed_columns()
returns trigger
language plpgsql
set search_path = public
as $$
begin
  if current_user not in ('anon', 'authenticated') then
    return new;
  end if;
  if tg_op = 'INSERT' then
    new.shadow_hidden  := false;
    new.is_verified    := false;
    new.member_count   := 0;
    new.strava_club_id := null;
    new.kind           := 'club';
  else
    if old.kind = 'host' then
      return old;
    end if;
    new.shadow_hidden  := old.shadow_hidden;
    new.is_verified    := old.is_verified;
    new.member_count   := old.member_count;
    new.strava_club_id := old.strava_club_id;
    new.kind           := old.kind;
  end if;
  return new;
end;
$$;

-- `search_clubs` returns `setof clubs` through an explicit column list, so the
-- new column would make every call fail with "final statement returns too
-- few columns" until the list grows with it; it is replaced in this same
-- transaction so no moment exists where it is broken. Body from
-- 20270819001953 with `kind` appended and host clubs left out (a host club
-- is never a search result). Same signature: the grant carries over and is
-- restated as the source migration stated it.
create or replace function search_clubs(
  p_query text default null,
  p_center_lng double precision default null,
  p_center_lat double precision default null,
  p_radius_m double precision default 80000,
  p_limit int default 60
) returns setof clubs language sql stable security invoker
  set search_path = public, extensions as $$
  with center as (
    select case
      when p_center_lng is not null and p_center_lat is not null
      then ST_SetSRID(ST_MakePoint(p_center_lng, p_center_lat), 4326)::geography
    end as pt
  )
  select
    c.id,
    c.owner_id,
    c.name,
    c.slug,
    c.description,
    c.avatar_url,
    c.location_label,
    c.is_public,
    c.created_at,
    c.updated_at,
    c.join_policy,
    null::text,
    c.location_point,
    c.member_count,
    c.is_verified,
    c.requires_activity_waiver,
    c.website_url,
    c.instagram_url,
    c.strava_url,
    c.facebook_url,
    c.shadow_hidden,
    c.strava_club_id,
    c.kind
  from clubs c, center
  where c.is_public = true
    and c.shadow_hidden = false
    and c.kind = 'club'
    and (
      p_query is null
      or c.name ilike '%' || private.like_escape(p_query) || '%'
      or c.location_label ilike '%' || private.like_escape(p_query) || '%'
      or (
        center.pt is not null
        and c.location_point is not null
        and ST_DWithin(c.location_point, center.pt, p_radius_m)
      )
    )
  order by
    case when center.pt is not null and c.location_point is not null
      then ST_Distance(c.location_point, center.pt)
      else null
    end asc nulls last,
    c.member_count desc,
    c.created_at desc
  limit p_limit;
$$;

grant execute on function search_clubs(
  text, double precision, double precision, double precision, int
) to authenticated, anon;
