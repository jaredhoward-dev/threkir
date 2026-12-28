-- Put what the private schema holds about a person in their data export
-- (decisions § 3518).
--
-- The export workers read through the API, which does not serve `private`, so a
-- table there reaches the archive only through a function like
-- export_held_strava_activities (20280224100200). These nine do the same for the
-- other tables that say something about the person. Every other private table is
-- named with the reason it stays out in privateTableDecisions
-- (apps/job_worker/internal/private_export_guard_test.go), which fails on one
-- nobody has decided.
--
-- Read one page at a time: `order`, `limit` and `offset` on a GET. Each worker
-- orders by a key that is unique within one person's rows.
--
-- Service role only. Locks: new functions.

create or replace function public.export_withheld_run_hr(p_user_id uuid)
returns table (
  run_id uuid,
  hr jsonb,
  hr_series_url text,
  withheld_at timestamptz
)
language sql
stable
security definer
set search_path = ''
as $$
  select w.run_id, w.hr, w.hr_series_url, w.withheld_at
    from private.withheld_run_hr w
   where w.user_id = p_user_id;
$$;

revoke execute on function public.export_withheld_run_hr(uuid) from public, anon, authenticated;
grant execute on function public.export_withheld_run_hr(uuid) to service_role;

create or replace function public.export_followed_strava_activities(p_user_id uuid)
returns table (
  activity_id bigint,
  imported_at text,
  name text,
  activity_type text,
  started_at timestamptz,
  distance_m numeric,
  duration_s numeric,
  deleted_on_strava_at timestamptz,
  erase_after timestamptz,
  kept_at timestamptz
)
language sql
stable
security definer
set search_path = ''
as $$
  select a.activity_id, a.imported_at, a.name, a.activity_type, a.started_at,
         a.distance_m, a.duration_s, a.deleted_on_strava_at, a.erase_after, a.kept_at
    from private.followed_strava_activities a
   where a.user_id = p_user_id;
$$;

revoke execute on function public.export_followed_strava_activities(uuid) from public, anon, authenticated;
grant execute on function public.export_followed_strava_activities(uuid) to service_role;

-- What a connected app wrote into the account. One row per item: a retry under a
-- new request id can name the same one. The request ids and content hashes that
-- guard a retry stay out.
create or replace function public.export_connected_app_entries(p_user_id uuid)
returns table (
  kind text,
  item_id uuid,
  client_id text,
  created_at timestamptz,
  removed_at timestamptz,
  restored_at timestamptz
)
language sql
stable
security definer
set search_path = ''
as $$
  select 'run'::text, l.run_id, l.client_id, l.created_at, l.removed_at, l.restored_at
    from private.mcp_logged_runs l
   where l.user_id = p_user_id
  union all
  (select distinct on (q.workout_id)
          'gym_workout'::text, q.workout_id, q.client_id, q.created_at, null::timestamptz, q.restored_at
     from private.mcp_gym_workout_requests q
    where q.user_id = p_user_id and q.workout_id is not null
    order by q.workout_id, q.created_at, q.request_id)
  union all
  (select distinct on (q.routine_id)
          'gym_routine'::text, q.routine_id, null::text, q.created_at, null::timestamptz, null::timestamptz
     from private.mcp_gym_routine_requests q
    where q.user_id = p_user_id and q.routine_id is not null
    order by q.routine_id, q.created_at, q.request_id)
  union all
  (select distinct on (q.plan_id)
          'session_plan'::text, q.plan_id, null::text, q.created_at, null::timestamptz, null::timestamptz
     from private.mcp_session_plan_requests q
    where q.user_id = p_user_id and q.plan_id is not null
    order by q.plan_id, q.created_at, q.request_id)
  union all
  (select distinct on (q.body_metric_id)
          'body_weight'::text, q.body_metric_id, q.client_id, q.created_at, null::timestamptz, null::timestamptz
     from private.mcp_body_weight_requests q
    where q.user_id = p_user_id and q.body_metric_id is not null
    order by q.body_metric_id, q.created_at, q.client_id, q.request_id)
  union all
  select 'training_plan'::text, d.plan_id, null::text, d.created_at, null::timestamptz, null::timestamptz
    from private.app_drafted_plans d
    join public.training_plans t on t.id = d.plan_id
   where t.user_id = p_user_id;
$$;

revoke execute on function public.export_connected_app_entries(uuid) from public, anon, authenticated;
grant execute on function public.export_connected_app_entries(uuid) to service_role;

create or replace function public.export_connected_app_food_deletions(p_user_id uuid)
returns table (
  entry_id uuid,
  entry jsonb,
  product_ref text,
  deleted_at timestamptz
)
language sql
stable
security definer
set search_path = ''
as $$
  select f.entry_id, f.entry, f.product_ref, f.deleted_at
    from private.mcp_food_deletions f
   where f.user_id = p_user_id;
$$;

revoke execute on function public.export_connected_app_food_deletions(uuid) from public, anon, authenticated;
grant execute on function public.export_connected_app_food_deletions(uuid) to service_role;

create or replace function public.export_signup_source(p_user_id uuid)
returns table (
  source text,
  medium text,
  campaign text,
  referrer_host text,
  created_at timestamptz
)
language sql
stable
security definer
set search_path = ''
as $$
  select s.source, s.medium, s.campaign, s.referrer_host, s.created_at
    from private.signup_sources s
   where s.user_id = p_user_id;
$$;

revoke execute on function public.export_signup_source(uuid) from public, anon, authenticated;
grant execute on function public.export_signup_source(uuid) to service_role;

create or replace function public.export_share_link_code(p_user_id uuid)
returns table (
  code text,
  created_at timestamptz
)
language sql
stable
security definer
set search_path = ''
as $$
  select c.code, c.created_at
    from private.share_ref_codes c
   where c.user_id = p_user_id;
$$;

revoke execute on function public.export_share_link_code(uuid) from public, anon, authenticated;
grant execute on function public.export_share_link_code(uuid) to service_role;

create or replace function public.export_share_link_visits(p_user_id uuid)
returns table (
  kind text,
  entity_id uuid,
  day date,
  visits integer,
  ref_visits integer,
  bot_visits integer,
  signups integer
)
language sql
stable
security definer
set search_path = ''
as $$
  select d.kind, d.entity_id, d.day, d.visits, d.ref_visits, d.bot_visits, d.signups
    from private.share_link_daily d
   where d.owner_id = p_user_id;
$$;

revoke execute on function public.export_share_link_visits(uuid) from public, anon, authenticated;
grant execute on function public.export_share_link_visits(uuid) to service_role;

-- What the subject did after following somebody's share link. No row holds whose
-- link it was, and none is added here.
create or replace function public.export_share_link_arrivals(p_user_id uuid)
returns table (
  kind text,
  item_id uuid,
  created_at timestamptz
)
language sql
stable
security definer
set search_path = ''
as $$
  select 'sign_up'::text, s.user_id, s.counted_at
    from private.signup_share_counted s
   where s.user_id = p_user_id
  union all
  select 'challenge'::text, j.challenge_id, j.created_at
    from private.challenge_share_joins j
   where j.user_id = p_user_id
  union all
  select 'plan'::text, p.plan_id, p.created_at
    from private.plan_share_starts p
    join public.training_plans t on t.id = p.plan_id
   where t.user_id = p_user_id;
$$;

revoke execute on function public.export_share_link_arrivals(uuid) from public, anon, authenticated;
grant execute on function public.export_share_link_arrivals(uuid) to service_role;

-- Without the token: it opens the subject's live position to whoever holds it.
create or replace function public.export_live_overlay_settings(p_user_id uuid)
returns table (
  delay_s integer,
  show_map boolean,
  show_heart_rate boolean,
  created_at timestamptz,
  updated_at timestamptz
)
language sql
stable
security definer
set search_path = ''
as $$
  select o.delay_s, o.show_map, o.show_heart_rate, o.created_at, o.updated_at
    from private.live_overlay_tokens o
   where o.user_id = p_user_id;
$$;

revoke execute on function public.export_live_overlay_settings(uuid) from public, anon, authenticated;
grant execute on function public.export_live_overlay_settings(uuid) to service_role;
