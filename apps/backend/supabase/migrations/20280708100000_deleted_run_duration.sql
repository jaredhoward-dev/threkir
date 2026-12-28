-- list_deleted_items also says how long a deleted run lasted (issue #1638,
-- decisions § 3469).
--
-- With the start and distance alone, an import took a short lap for the deleted
-- one before it and never added it. With the duration it can tell that the two
-- were not under way at the same moment. Null for every other kind.
--
-- The body is the one from 20280702100000 with the column added at the end. A
-- client that does not know the column ignores it. A new return type needs a
-- drop, so the grants are given again.
--
-- Locks (docs/backend/migration_locks.md): a function only.

drop function public.list_deleted_items(timestamptz, integer);
create function public.list_deleted_items(p_before timestamptz default null, p_limit integer default 100)
returns table (
  item_kind text,
  item_id uuid,
  name text,
  item_date timestamptz,
  deleted_at timestamptz,
  expires_at timestamptz,
  gone_on_strava boolean,
  distance_m double precision,
  duration_s integer
)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
begin
  perform private.require_recently_deleted();
  return query
  select d.item_kind, d.item_id, d.name, d.item_date, d.deleted_at,
         least(d.deleted_at + private.deleted_item_lifetime(), s.erase_after), s.erase_after is not null,
         case when d.item_kind = 'run' then (d.content -> 'runs' -> 0 ->> 'distance_m')::double precision end,
         case when d.item_kind = 'run' then (d.content -> 'runs' -> 0 ->> 'duration_s')::integer end
    from public.deleted_items d
    left join private.followed_strava_activities s
      on s.user_id = v_uid and d.item_kind = 'run' and s.kept_at is null
     and d.links ->> 'external_id' = 'strava:' || s.activity_id
   where d.user_id = v_uid
     and d.deleted_at > now() - private.deleted_item_lifetime()
     and (p_before is null or d.deleted_at < p_before)
   order by d.deleted_at desc, d.item_id
   limit least(greatest(coalesce(p_limit, 100), 1), 200);
end;
$$;

revoke execute on function public.list_deleted_items(timestamptz, integer) from public, anon;
grant execute on function public.list_deleted_items(timestamptz, integer) to authenticated;
