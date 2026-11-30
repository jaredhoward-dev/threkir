-- The tuning aid for the log-only signal-quality findings (issue #1455,
-- "log first, tune on real data, then enforce"; decisions § 2650, building on
-- § 2640 and migration 20280111110000).
--
-- `private.run_signal_quality` is written by segment-match and read by no
-- client. To tune its untuned thresholds an operator needs to see, per
-- measured value, how real runs are spread around the threshold, and to open
-- the runs a flag fired on. These are two admin reads behind
-- /admin/signal-quality. Nothing here writes, and nothing changes an effort,
-- its state, a board or what the runner sees.
--
-- ── Who can read it ──────────────────────────────────────────────────────────
-- The `app_admins` allow-list, as every /admin read (20271201000001,
-- 20280108170100): SECURITY DEFINER because the table is service-role only,
-- each HARD-DENIES (42501) a caller for whom `private.is_admin(auth.uid())` is
-- false before reading anything, revoked from public + anon and granted to
-- `authenticated` only.
--
-- ── Which rows ───────────────────────────────────────────────────────────────
-- One detector version at a time: rows computed under different rules must
-- not be pooled (`SIGNAL_QUALITY_VERSION` is bumped with every threshold
-- change). A null `p_detector_version` means the newest version present.
--
-- ── What leaves ──────────────────────────────────────────────────────────────
-- The summary is aggregates only. The flagged list names the run (id, start,
-- activity type, distance, duration), its findings and flags, and the run's
-- catalogue effort ids so the operator can open the effort panel on
-- /admin/reports; it carries no user id or name. Tuning a threshold needs the
-- track's numbers, not the runner, and the effort panel already shows the
-- runner to an admin who decides to act.
--
-- The thresholds themselves are not stored here: they are constants in
-- segment-match/signal_quality.ts, and the page reads them from its own copy
-- pinned to that file by a web unit test, so SQL never holds a second copy.
--
-- ── Lock impact (docs/backend/migration_locks.md) ────────────────────────────
-- CREATE FUNCTION, REVOKE and GRANT only: catalogue rows, no lock on a table,
-- no scan, no rewrite. No index is added: the reads are an operator's, over
-- one row per scored run, and the flagged list's order (computed_at, run_id)
-- is a sort of at most the flagged rows of one version.

-- A finding's numeric value at a path, or null when it is absent, JSON null
-- or not a number (the writer stores numbers, but a cast must never throw in
-- an operator read).
create function private.signal_quality_num(p_findings jsonb, p_path text[])
returns numeric
language sql
immutable
set search_path = ''
as $$
  select case when pg_catalog.jsonb_typeof(p_findings #> p_path) = 'number'
              then (p_findings #>> p_path)::numeric
         end
$$;

revoke execute on function private.signal_quality_num(jsonb, text[]) from public, anon, authenticated;

-- The newest detector version present, or the one asked for.
create function private.signal_quality_version(p_detector_version integer)
returns integer
language sql
stable
set search_path = ''
as $$
  select coalesce(p_detector_version, (select max(q.detector_version)::integer from private.run_signal_quality q))
$$;

revoke execute on function private.signal_quality_version(integer) from public, anon, authenticated;

create function public.admin_signal_quality_summary(p_detector_version integer default null)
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
      (count(*) filter (where m.flag = any (x.flags)))::bigint,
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
  '(newest when null), one row per measured value: runs, runs with the value, runs carrying its flag, '
  'and the 10th/50th/90th/99th percentiles (nearest rank). Aggregates only. Raises 42501 for anyone '
  'else. decisions § 2650, issue #1455.';

revoke execute on function public.admin_signal_quality_summary(integer) from public, anon;
grant execute on function public.admin_signal_quality_summary(integer) to authenticated;

create function public.admin_signal_quality_flagged(
  p_flag              text        default null,
  p_detector_version  integer     default null,
  p_limit             integer     default 50,
  p_before_computed   timestamptz default null,
  p_before_run_id     uuid        default null
)
returns table (
  run_id           uuid,
  detector_version integer,
  flags            text[],
  findings         jsonb,
  computed_at      timestamptz,
  started_at       timestamptz,
  activity_type    text,
  distance_m       numeric,
  duration_s       numeric,
  effort_ids       uuid[]
)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_version integer;
  v_limit integer := least(greatest(coalesce(p_limit, 50), 1), 200);
begin
  if not private.is_admin(auth.uid()) then
    raise exception 'admin_signal_quality_flagged: not authorized'
      using errcode = '42501';
  end if;
  if (p_before_computed is null) <> (p_before_run_id is null) then
    raise exception 'admin_signal_quality_flagged: the cursor needs both p_before_computed and p_before_run_id'
      using errcode = '22023';
  end if;

  v_version := private.signal_quality_version(p_detector_version);
  if v_version is null then
    return;
  end if;

  return query
    select
      q.run_id,
      q.detector_version::integer,
      q.flags,
      q.findings,
      q.computed_at,
      r.started_at,
      r.activity_type::text,
      r.distance_m::numeric,
      r.duration_s::numeric,
      coalesce(
        (select pg_catalog.array_agg(e.id order by e.started_at, e.id)
           from public.global_segment_efforts e
          where e.run_id = q.run_id),
        '{}'::uuid[])
    from private.run_signal_quality q
    join public.runs r on r.id = q.run_id
    where q.detector_version = v_version
      and q.flags <> '{}'::text[]
      and (p_flag is null or p_flag = any (q.flags))
      and (p_before_computed is null
           or (q.computed_at, q.run_id) < (p_before_computed, p_before_run_id))
    order by q.computed_at desc, q.run_id desc
    limit v_limit;
end;
$$;

comment on function public.admin_signal_quality_flagged(text, integer, integer, timestamptz, uuid) is
  'Operator-only (app_admins): the runs one detector version (newest when null) flagged, optionally '
  'one flag, newest first, keyset-paged on (computed_at, run_id), at most 200 a page: the run''s '
  'findings and flags, start, activity type, distance, duration and catalogue effort ids. No user id. '
  'Raises 42501 for anyone else, 22023 for half a cursor. decisions § 2650, issue #1455.';

revoke execute on function public.admin_signal_quality_flagged(text, integer, integer, timestamptz, uuid) from public, anon;
grant execute on function public.admin_signal_quality_flagged(text, integer, integer, timestamptz, uuid) to authenticated;
