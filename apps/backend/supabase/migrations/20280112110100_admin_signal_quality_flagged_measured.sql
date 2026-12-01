-- admin_signal_quality_summary: count a flag only on the runs that row
-- measured (issue #1455, decisions § 2650).
--
-- 20280112110000 counted `flagged` over every run of the version while the
-- /admin/signal-quality page divides it by the row's `measured`. A flag is a
-- run-level fact, and two of them are read from more than one value:
-- weak_gnss is used_median OR C/N0, walking_cadence_at_speed is cadence AND
-- speed. So a run flagged on its satellite count with no C/N0 recorded was
-- counted on the C/N0 row it was never measured on, and that row's share
-- could pass 100 %. Now `flagged` is the runs that have this row's value AND
-- carry its flag: never more than `measured`, and flagged / measured is the
-- share of the runs this row measured that carry the flag (the flag may
-- have been raised by a sibling value; the page says so).
--
-- Same signature and result type, so `create or replace` keeps the grants;
-- they are restated below anyway.

create or replace function public.admin_signal_quality_summary(p_detector_version integer default null)
returns table (
  detector_version integer,
  metric           text,
  flag             text,
  runs             bigint,
  measured         bigint,
  flagged          bigint,
  p10              numeric,
  p50              numeric,
  p90              numeric,
  p99              numeric
)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_version integer;
begin
  if not private.is_admin(auth.uid()) then
    raise exception 'admin_signal_quality_summary: not authorized'
      using errcode = '42501';
  end if;

  v_version := private.signal_quality_version(p_detector_version);
  if v_version is null then
    return;
  end if;

  return query
    with src as (
      select q.findings, q.flags
      from private.run_signal_quality q
      where q.detector_version = v_version
    ),
    metrics (ord, metric, flag) as (
      values
        (1, 'accuracy_p90_m',        'poor_accuracy'),
        (2, 'gnss_used_median',      'weak_gnss'),
        (3, 'gnss_cn0_median_dbhz',  'weak_gnss'),
        (4, 'cadence_spm',           'walking_cadence_at_speed'),
        (5, 'cadence_speed_mps',     'walking_cadence_at_speed'),
        (6, 'timing_mode_share',     'fabricated_shape'),
        (7, 'timing_hop_speed_cv',   'fabricated_shape'),
        (8, 'line_straight_share',   'over_smooth_line')
    ),
    measured as (
      select m.ord, r.flags,
        case m.metric
          when 'accuracy_p90_m'       then private.signal_quality_num(r.findings, '{accuracy,p90_m}')
          when 'gnss_used_median'     then private.signal_quality_num(r.findings, '{gnss,used_median}')
          when 'gnss_cn0_median_dbhz' then private.signal_quality_num(r.findings, '{gnss,cn0_median_dbhz}')
          -- Only a run the cadence detector checked (a cadence and a speed, not a
          -- ride). The flag also needs the speed cut, so the speed is its own row.
          when 'cadence_spm'          then case when r.findings #> '{cadence,checked}' = 'true'::jsonb
                                                then private.signal_quality_num(r.findings, '{cadence,spm}') end
          when 'cadence_speed_mps'    then case when r.findings #> '{cadence,checked}' = 'true'::jsonb
                                                then private.signal_quality_num(r.findings, '{cadence,speed_mps}') end
          when 'timing_mode_share'    then private.signal_quality_num(r.findings, '{timing,mode_share}')
          when 'timing_hop_speed_cv'  then private.signal_quality_num(r.findings, '{timing,hop_speed_cv}')
          when 'line_straight_share'  then private.signal_quality_num(r.findings, '{line,straight_share}')
        end as value
      from metrics m
      cross join src r
    )
    select
      v_version,
      m.metric,
      m.flag,
      count(x.ord)::bigint,
      count(x.value)::bigint,
      -- Flagged AND measured: only a run whose own value this row read. A
      -- flag is a run-level fact (weak_gnss is used_median OR C/N0, the
      -- cadence flag needs the cadence AND the speed), so counting it over
      -- every run let `flagged` exceed `measured` on the C/N0 row (a run
      -- flagged on its satellite count with no C/N0 at all).
      (count(*) filter (where x.value is not null and m.flag = any (x.flags)))::bigint,
      percentile_disc(0.10) within group (order by x.value),
      percentile_disc(0.50) within group (order by x.value),
      percentile_disc(0.90) within group (order by x.value),
      percentile_disc(0.99) within group (order by x.value)
    from metrics m
    left join measured x on x.ord = m.ord
    group by m.ord, m.metric, m.flag
    order by m.ord;
end;
$$;

comment on function public.admin_signal_quality_summary(integer) is
  'Operator-only (app_admins): for one detector version of the log-only signal-quality findings '
  '(newest when null), one row per measured value: runs, runs with the value, runs with the value '
  'that carry its flag (so flagged <= measured, and flagged/measured is a share of this row), '
  'and the 10th/50th/90th/99th percentiles (nearest rank). Aggregates only. Raises 42501 for anyone '
  'else. decisions § 2650, issue #1455; flagged counts measured runs only since 20280112110100.';

revoke execute on function public.admin_signal_quality_summary(integer) from public, anon;
grant execute on function public.admin_signal_quality_summary(integer) to authenticated;
