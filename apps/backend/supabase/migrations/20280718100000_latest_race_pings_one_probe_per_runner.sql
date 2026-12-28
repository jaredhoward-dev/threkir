-- latest_race_pings reads one ping per runner, not every ping of the race
-- (decisions § 3489).
--
-- `select distinct on (user_id) * ... order by user_id, at desc` walks the whole
-- (event_id, instance_start) range of race_pings_by_race_user and the row policy
-- is checked on each ping, to return one row per runner. At a ping every 10
-- seconds that is about 2.2 million rows for 2,000 runners three hours in, on
-- every refresh of every viewer.
--
-- The index already holds each runner's newest ping first within that runner, so
-- the first entry past the last runner read is the next runner's newest ping.
-- The recursive walk below asks for exactly that, once per runner: the cost
-- follows the size of the field and not the length of the race.
--
-- Still SECURITY INVOKER: every probe is an ordinary read of race_pings, so the
-- race_pings_visible_when_race_is policy filters it, before the LIMIT, as it
-- filtered the DISTINCT ON. Nothing is copied, so a ping that a privacy zone
-- coarsens or replaces, or that a consent withdrawal or the retention sweep
-- changes, is read as it is now.
--
-- PostgREST cuts an answer at db.max_rows (1,000) and says nothing, so a larger
-- field is read a page at a time: p_after is the last runner of the page before.
-- Both new arguments have defaults, so a page loaded before this release, which
-- names the first two, still gets the first 1,000 runners as it did.
--
-- Lock: none on a table. The signature changes, so the function is dropped and
-- created in this one transaction, and its grants are stated again.

set local lock_timeout = '5s';

drop function public.latest_race_pings(uuid, timestamptz);

create function public.latest_race_pings(
  p_event_id uuid,
  p_instance_start timestamptz,
  p_after uuid default null,
  p_limit integer default 1000
) returns setof public.race_pings
language sql
stable
set search_path = public
as $$
  with recursive board as (
    (
      select p as ping, 1 as n
        from public.race_pings p
       where p.event_id = p_event_id
         and p.instance_start = p_instance_start
         -- Not `p_after is null or ...`: that could not bound the index scan.
         and p.user_id > coalesce(p_after, '00000000-0000-0000-0000-000000000000'::uuid)
       order by p.user_id, p.at desc
       limit 1
    )
    union all
    select nxt.ping, b.n + 1
      from board b
     cross join lateral (
       select q as ping
         from public.race_pings q
        where q.event_id = p_event_id
          and q.instance_start = p_instance_start
          and q.user_id > (b.ping).user_id
        order by q.user_id, q.at desc
        limit 1
     ) nxt
     where b.n < least(coalesce(p_limit, 1000), 1000)
  )
  select (b.ping).* from board b order by b.n;
$$;

comment on function public.latest_race_pings(uuid, timestamptz, uuid, integer) is
  'The newest ping of each runner of a race the caller may see, by user id, at '
  'most 1,000 runners after p_after. One index probe per runner (20280718100000).';

revoke execute on function public.latest_race_pings(uuid, timestamptz, uuid, integer) from public;
grant execute on function public.latest_race_pings(uuid, timestamptz, uuid, integer)
  to anon, authenticated, service_role;
