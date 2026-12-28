-- The runners of a race with a ping received since a reader last asked
-- (decisions § 3544).
--
-- latest_race_pings answers the whole field each time. Between two reads some
-- seconds apart, a runner who has finished, stopped or lost signal has nothing
-- new to say.
--
-- as_of is the start of this read on the server's clock: the reader gives it
-- back, less an overlap, as the next p_since. The overlap is the reader's,
-- because a ping is stamped before it commits and so can appear after a read
-- that began later. Taken from the server so that no viewer's clock matters.
--
-- pings is null, not empty, when there is no p_since or it is over two minutes
-- old: the reader must then read the whole board. It keeps a tab that slept,
-- and anyone who sends an old time, from walking the whole race.
--
-- One row per runner, the newest by `at` of those received in the window. A
-- late ping can be older than one the reader holds, so the reader keeps the
-- newest `at` of the two.
--
-- json and not a set of rows: one as_of for the answer instead of a time on
-- every row, which would cost what the read saves, and no cut at
-- db.max_rows. The columns are those the board draws, so no heart rate.
--
-- SECURITY INVOKER: race_pings_visible_when_race_is decides, as for
-- latest_race_pings. Lock: none on a table.

create or replace function public.race_board_changes(
  p_event_id uuid,
  p_instance_start timestamptz,
  p_since timestamptz default null
) returns json
language sql
stable
set search_path = public
as $$
  select json_build_object(
    'as_of', now(),
    'pings', case when p_since >= now() - interval '2 minutes' then (
      select coalesce(json_agg(c), '[]'::json)
        from (
          select distinct on (p.user_id)
                 p.user_id, p.at, p.lat, p.lng, p.distance_m, p.elapsed_s,
                 p.coarse, p.since_start_line_s
            from public.race_pings p
           where p.event_id = p_event_id
             and p.instance_start = p_instance_start
             and p.received_at >= p_since
           order by p.user_id, p.at desc, p.id desc
        ) c
    ) end
  );
$$;

comment on function public.race_board_changes(uuid, timestamptz, timestamptz) is
  'The runners of a race with a ping received since p_since, one row each, and '
  'as_of for the next call. pings is null when p_since is null or over two '
  'minutes old: read latest_race_pings instead (20280726700200).';

revoke execute on function public.race_board_changes(uuid, timestamptz, timestamptz) from public;
grant execute on function public.race_board_changes(uuid, timestamptz, timestamptz)
  to anon, authenticated, service_role;
