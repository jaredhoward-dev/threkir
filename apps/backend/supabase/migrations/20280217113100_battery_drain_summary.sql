-- Battery drain per hour by fix rate, from real recordings (issue #1446,
-- decisions § 3030).
--
-- The phone recorder writes `runs.metadata.battery` on every recording:
-- `start_pct`, `end_pct`, `wall_s` (seconds between the first and the last
-- battery reading, pauses included), `sparse_s` (seconds the satellite
-- receiver was asked for an interval longer than 1 s), `foreground_s`,
-- `charged` and, where the platform said, `power_save`. This is the query
-- that reads it: for recordings started at or after `p_since`, how fast the
-- battery fell, grouped by how the receiver was run.
--
-- A recording counts when its phone was never on outside power (`charged`
-- false) and its readings span at least 30 minutes: a phone reports whole
-- percents, so a shorter span is mostly rounding. `fix_mode` is `full` with
-- no sparse time, `sparse` when at least half the span was sparse, `mixed`
-- otherwise. `runs` has no column naming the phone's platform, so the second
-- grouping is the run's own `location_provider` key: `gps`, `fused` or
-- `mixed` on Android with a track, `none` for an iPhone or a run with no
-- track. Sparse fixes exist only on Android's receiver stream, so the
-- comparison that answers the question is `sparse` against `full` within
-- `gps`.
--
-- The bag is client-written, so every field is read through a type check and
-- a recording with a missing or mistyped one is left out, not an error.
--
-- For the operator and service code only. `private` is not exposed through
-- the API, and no client role may execute it.
create or replace function private.battery_drain_summary(p_since timestamptz)
returns table (
  fix_mode text,
  location_provider text,
  runs bigint,
  drain_pct_per_h_p25 numeric,
  drain_pct_per_h_p50 numeric,
  drain_pct_per_h_p75 numeric,
  foreground_share_p50 numeric
)
language sql
stable
set search_path = ''
as $$
  with bag as (
    select r.metadata -> 'battery' as b,
           r.metadata ->> 'location_provider' as provider
      from public.runs r
     where r.started_at >= p_since
       and jsonb_typeof(r.metadata -> 'battery') = 'object'
  ),
  parsed as (
    select provider,
           case when jsonb_typeof(b -> 'start_pct') = 'number'
                then (b ->> 'start_pct')::numeric end as start_pct,
           case when jsonb_typeof(b -> 'end_pct') = 'number'
                then (b ->> 'end_pct')::numeric end as end_pct,
           case when jsonb_typeof(b -> 'wall_s') = 'number'
                then (b ->> 'wall_s')::numeric end as wall_s,
           case when jsonb_typeof(b -> 'sparse_s') = 'number'
                then (b ->> 'sparse_s')::numeric end as sparse_s,
           case when jsonb_typeof(b -> 'foreground_s') = 'number'
                then (b ->> 'foreground_s')::numeric end as foreground_s,
           b -> 'charged' as charged
      from bag
  ),
  kept as (
    select coalesce(provider, 'none') as provider,
           case when sparse_s = 0 then 'full'
                when sparse_s * 2 >= wall_s then 'sparse'
                else 'mixed' end as fix_mode,
           (start_pct - end_pct) * 3600 / wall_s as drain_pct_per_h,
           foreground_s / wall_s as foreground_share
      from parsed
     where charged = 'false'::jsonb
       and wall_s >= 1800
       and start_pct is not null
       and end_pct is not null
       and sparse_s is not null
       and foreground_s is not null
  )
  select k.fix_mode,
         k.provider,
         count(*),
         round(percentile_cont(0.25) within group (order by k.drain_pct_per_h)::numeric, 2),
         round(percentile_cont(0.50) within group (order by k.drain_pct_per_h)::numeric, 2),
         round(percentile_cont(0.75) within group (order by k.drain_pct_per_h)::numeric, 2),
         round(percentile_cont(0.50) within group (order by k.foreground_share)::numeric, 3)
    from kept k
   group by k.fix_mode, k.provider
   order by k.fix_mode, k.provider;
$$;

revoke execute on function private.battery_drain_summary(timestamptz) from public, anon, authenticated;
grant execute on function private.battery_drain_summary(timestamptz) to service_role;
