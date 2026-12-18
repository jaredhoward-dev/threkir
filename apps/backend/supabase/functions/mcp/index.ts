/// Claude connector: a remote MCP server over Streamable HTTP (issue #1650).
///   POST /functions/v1/mcp                                       MCP requests
///   GET  /functions/v1/mcp/.well-known/oauth-protected-resource  RFC 9728
///
/// Supabase Auth's OAuth 2.1 server is the authorization server; Claude signs
/// the user in there and calls this function with the access token it gets.
/// `verify_jwt = false` in config.toml because Claude's first call carries no
/// token and must get the 401 + `WWW-Authenticate` that starts sign-in, which
/// the platform gate would answer without the header. handler.ts is the gate.
///
/// Reads run as the user, through a supabase-js client carrying their token,
/// so RLS applies. This function never holds the secret key: handler.test.ts
/// fails if it ever imports it.

import { createClient } from 'npm:@supabase/supabase-js@2.120.0';
import type { Database } from '../_shared/database.ts';
import { publishableKey } from '../_shared/api_keys.ts';
import { withSentry } from '../_shared/sentry.ts';
import { makeMcpHandler, type SessionCheck } from './handler.ts';
import { EXCLUDED_RUN_SOURCES, resourceUrl, type RunRow, sessionCheckFromStatus } from './lib.ts';
import type { PersonalRecordRow, PlanRow, PlanWorkoutRow } from './training.ts';

const DEFAULT_ALLOWED_ORIGINS = ['https://claude.ai', 'https://claude.com'];

/// Claude's own discovery and token calls time out at 10 s; leave room.
const AUTH_CHECK_TIMEOUT_MS = 5_000;

const supabaseUrl = Deno.env.get('SUPABASE_URL')!;

function userClient(token: string) {
  return createClient<Database>(supabaseUrl, publishableKey(), {
    global: { headers: { Authorization: `Bearer ${token}` } },
    auth: { persistSession: false, autoRefreshToken: false },
  });
}

const handler = makeMcpHandler({
  enabled: Deno.env.get('MCP_CONNECTOR_ENABLED') === 'true',
  resource: resourceUrl(Deno.env.get('API_EXTERNAL_URL') ?? supabaseUrl),
  allowedOrigins: (Deno.env.get('MCP_ALLOWED_ORIGINS') ?? DEFAULT_ALLOWED_ORIGINS.join(','))
    .split(',')
    .map((o) => o.trim())
    .filter(Boolean),
  // A raw call, not supabase-js `auth.getUser`: that one reports Auth's 403
  // `session_not_found` (a revoked grant) as a 400 AuthSessionMissingError,
  // indistinguishable from a malformed request.
  checkSession: async (token): Promise<SessionCheck> => {
    const res = await fetch(`${supabaseUrl}/auth/v1/user`, {
      headers: { apikey: publishableKey(), Authorization: `Bearer ${token}` },
      signal: AbortSignal.timeout(AUTH_CHECK_TIMEOUT_MS),
    });
    await res.body?.cancel();
    return sessionCheckFromStatus(res.status);
  },
  listRecentRuns: async (token, userId, { sinceIso, limit }) => {
    const { data, error } = await userClient(token)
      .from('runs')
      .select('id, started_at, activity_type, distance_m, duration_s, elevation_gain_m, is_dnf, source')
      .eq('user_id', userId)
      .gte('started_at', sinceIso)
      .not('source', 'in', `(${EXCLUDED_RUN_SOURCES.join(',')})`)
      .order('started_at', { ascending: false })
      .limit(limit);
    if (error) throw new Error(error.code ?? 'runs_read_failed');
    return (data ?? []) as RunRow[];
  },
  readTrainingPrefs: async (token, userId) => {
    const { data, error } = await userClient(token)
      .from('user_settings')
      .select('week_start_day:prefs->>week_start_day, time_zone:prefs->>time_zone')
      .eq('user_id', userId)
      .maybeSingle();
    if (error) throw new Error(error.code ?? 'settings_read_failed');
    return data;
  },
  listActivePlans: async (token, userId) => {
    const { data, error } = await userClient(token)
      .from('training_plans')
      .select('id, name, goal_event, goal_distance_m, goal_time_seconds, start_date, end_date, days_per_week, trimmed_at')
      .eq('user_id', userId)
      .eq('status', 'active')
      .eq('is_template', false)
      .order('start_date', { ascending: true });
    if (error) throw new Error(error.code ?? 'plans_read_failed');
    return (data ?? []) as PlanRow[];
  },
  listPlanWorkouts: async (token, userId, { planIds, fromIso, toIso, raceOnly }) => {
    let q = userClient(token)
      .from('plan_workouts')
      .select(
        'id, scheduled_date, kind, target_distance_m, target_duration_seconds, target_pace_sec_per_km, pace_zone, race_name, race_priority, completed_at, skipped_at, plan_weeks!inner(plan_id, week_index, phase, training_plans!inner(user_id))',
      )
      .in('plan_weeks.plan_id', planIds)
      .eq('plan_weeks.training_plans.user_id', userId)
      .gte('scheduled_date', fromIso)
      .lte('scheduled_date', toIso)
      .order('scheduled_date', { ascending: true })
      .limit(1000);
    if (raceOnly) q = q.eq('kind', 'race');
    const { data, error } = await q;
    if (error) throw new Error(error.code ?? 'plan_workouts_read_failed');
    return (data ?? []).map(({ plan_weeks: wk, ...w }) => ({
      ...w,
      plan_id: wk.plan_id,
      week_index: wk.week_index,
      phase: wk.phase,
    })) as PlanWorkoutRow[];
  },
  // The inner join on runs drops a record whose run came from a health
  // platform (or was deleted), so no health-platform figure leaves here.
  listPersonalRecords: async (token, userId) => {
    const { data, error } = await userClient(token)
      .from('personal_records')
      .select('distance, best_time_s, achieved_at, runs!inner(source)')
      .eq('user_id', userId)
      .not('runs.source', 'in', `(${EXCLUDED_RUN_SOURCES.join(',')})`);
    if (error) throw new Error(error.code ?? 'personal_records_read_failed');
    return (data ?? []).map(({ distance, best_time_s, achieved_at }) => ({ distance, best_time_s, achieved_at })) as PersonalRecordRow[];
  },
});

Deno.serve(withSentry('mcp', handler));
