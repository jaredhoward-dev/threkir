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
/// so RLS applies, and every query also filters on the token's user: RLS
/// alone would hand over a coach's athletes' runs or a club's session plans.
/// This function never holds the secret key: handler.test.ts fails if it ever
/// imports it.

import { createClient } from 'npm:@supabase/supabase-js@2.120.0';
import type { Database } from '../_shared/database.ts';
import { publishableKey } from '../_shared/api_keys.ts';
import { withSentry } from '../_shared/sentry.ts';
import { makeMcpHandler, type SessionCheck } from './handler.ts';
import { EXCLUDED_RUN_SOURCES, resourceUrl, type RunRow, sessionCheckFromStatus } from './lib.ts';
import type { SessionPlanDetailRow, SessionPlanRow, SessionWorkoutRow } from './sessions.ts';

const DEFAULT_ALLOWED_ORIGINS = ['https://claude.ai', 'https://claude.com'];

/// Claude's own discovery and token calls time out at 10 s; leave room.
const AUTH_CHECK_TIMEOUT_MS = 5_000;

/// Metadata keys by path, never the whole bag: an in-flight runner draft or a
/// key added later stays in the database.
const SESSION_WORKOUT_COLUMNS =
  'id, started_at, title, duration_s, plan_id:metadata->>session_plan_id, adherence:metadata->session_adherence, step_results:metadata->session_step_results';
const SESSION_PLAN_COLUMNS = 'id, title, discipline, equipment, est_duration_min, is_public, club_id, updated_at';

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
  listWorkoutSessions: async (token, userId, { fromIso, toExclusiveIso, planId, limit }) => {
    let q = userClient(token)
      .from('gym_workouts')
      .select(SESSION_WORKOUT_COLUMNS)
      .eq('user_id', userId)
      .not('metadata->>session_plan_id', 'is', null)
      .gte('started_at', fromIso)
      .lt('started_at', toExclusiveIso);
    if (planId !== null) q = q.eq('metadata->>session_plan_id', planId);
    const { data, error } = await q.order('started_at', { ascending: false }).limit(limit);
    if (error) throw new Error(error.code ?? 'gym_workouts_read_failed');
    return (data ?? []) as unknown as SessionWorkoutRow[];
  },
  getWorkoutSession: async (token, userId, workoutId) => {
    const { data, error } = await userClient(token)
      .from('gym_workouts')
      .select(SESSION_WORKOUT_COLUMNS)
      .eq('user_id', userId)
      .eq('id', workoutId)
      .not('metadata->>session_plan_id', 'is', null)
      .maybeSingle();
    if (error) throw new Error(error.code ?? 'gym_workouts_read_failed');
    return data as unknown as SessionWorkoutRow | null;
  },
  ownSessionPlanTitles: async (token, userId, planIds) => {
    const { data, error } = await userClient(token)
      .from('session_plans')
      .select('id, title')
      .eq('author_id', userId)
      .in('id', planIds);
    if (error) throw new Error(error.code ?? 'session_plans_read_failed');
    return new Map((data ?? []).map((p) => [p.id, p.title]));
  },
  listSessionPlans: async (token, userId, { limit }) => {
    const { data, error } = await userClient(token)
      .from('session_plans')
      .select(SESSION_PLAN_COLUMNS)
      .eq('author_id', userId)
      .order('updated_at', { ascending: false })
      .limit(limit);
    if (error) throw new Error(error.code ?? 'session_plans_read_failed');
    return (data ?? []) as SessionPlanRow[];
  },
  getSessionPlan: async (token, userId, planId, { maxItems }) => {
    const { data, error } = await userClient(token)
      .from('session_plans')
      .select(
        `${SESSION_PLAN_COLUMNS}, blocks:session_plan_blocks(id, position, name), items:session_plan_items(id, block_id, position, movement_name, kind, duration_s, reps, per_side, tempo, cue)`,
      )
      .eq('author_id', userId)
      .eq('id', planId)
      .order('position', { referencedTable: 'session_plan_items' })
      .limit(maxItems, { referencedTable: 'session_plan_items' })
      .maybeSingle();
    if (error) throw new Error(error.code ?? 'session_plans_read_failed');
    return data as SessionPlanDetailRow | null;
  },
});

Deno.serve(withSentry('mcp', handler));
