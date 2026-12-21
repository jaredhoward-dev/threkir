-- run_motion: a run's moving time and its per-km and per-mile splits, as the
-- run page works them out from the stored track (issue #1672 B7, decisions
-- § 3123).
--
-- A summary row rather than columns on runs: only the job worker writes it,
-- from the track's bytes, so no client's upsert can send a stale or empty
-- figure over it and runs takes no new column. track_url and track_version
-- name the bytes the figures came from; a reader takes them only while they
-- are still the run's (mcp_run_motion), so a track uploaded again is never
-- described by its old figures.
--
-- axis_distance_m is the runs.distance_m the split axis was scaled to (a
-- recorder's run, source app or watch: splitAxisTotalMetres), null for an
-- import, whose axis is the device's own. The server distance recompute and a
-- hand edit change distance_m without touching the track, so a row is current
-- only while this still equals the run's, and such a change queues the job.
--
-- moving_time_s is null when the track cannot time a hop (no timestamps),
-- never 0. A split list is empty when the track is shorter than one split's
-- tail floor. Each split: n, distance_m, pace_s_per_km (elapsed clock time
-- over the split, stops included, per km even in the mile list), elevation_m
-- (net, null when no altitude). No heart rate.
--
-- Locks (docs/backend/migration_locks.md): a new table; the foreign key takes
-- SHARE ROW EXCLUSIVE on runs for an instant and scans nothing, the new table
-- being empty.

create table if not exists public.run_motion (
  run_id        uuid primary key references public.runs (id) on delete cascade,
  user_id       uuid not null,
  track_url     text not null,
  track_version text not null constraint run_motion_track_version_len_chk check (char_length(track_version) <= 200),
  axis_distance_m numeric(10, 2),
  moving_time_s integer check (moving_time_s is null or moving_time_s >= 0),
  splits_km     jsonb not null default '[]'::jsonb check (jsonb_typeof(splits_km) = 'array'),
  splits_mi     jsonb not null default '[]'::jsonb check (jsonb_typeof(splits_mi) = 'array'),
  computed_at   timestamptz not null default now()
);

alter table public.run_motion enable row level security;

revoke all on public.run_motion from public, anon, authenticated;
grant select on public.run_motion to authenticated;
grant all on public.run_motion to service_role;

create policy run_motion_owner_select on public.run_motion
  for select to authenticated
  using (user_id = (select auth.uid()));

comment on table public.run_motion is
  'Moving time and per-km / per-mile splits of a run, computed from its stored '
  'track by the run_motion job with the run page''s rule. Current only while '
  'track_url and track_version are the run''s. Written by the worker only. '
  'decisions 3123.';
