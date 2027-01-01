-- With 2,000 runners at 1,080 pings each the second page took 42 seconds, the
-- first 40 ms.
create or replace function public.latest_race_pings(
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
         -- Not coalesce, and not `p_after is null or ...`: under the row policy
         -- neither may bound the index scan, and a second page then checks the
         -- policy on every ping of the runners before it.
         and p.user_id > case when p_after is null
                              then '00000000-0000-0000-0000-000000000000'::uuid
                              else p_after end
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
