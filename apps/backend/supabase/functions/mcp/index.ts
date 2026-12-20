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
import type { MarkedDoneRow, PersonalRecordRow, PlanRow, PlanWorkoutRow } from './training.ts';
import type { SessionPlanDetailRow, SessionPlanRow, SessionWorkoutRow } from './sessions.ts';
import type { FoodLogRow } from './nutrition.ts';
import { parseToolFlags } from './tool_flags.ts';
import { type PlanDeleteResult, planWriteFailure, type PlanWriteResult } from './session_writes.ts';
import { foodWriteFailure, loggedFood } from './food_writes.ts';
import { type ManualRunResult, type MoveWorkoutResult, runVisibility, trainingWriteFailure } from './training_writes.ts';

const DEFAULT_ALLOWED_ORIGINS = ['https://claude.ai', 'https://claude.com'];

/// Claude's own discovery and token calls time out at 10 s; leave room.
const AUTH_CHECK_TIMEOUT_MS = 5_000;

const SESSION_PLAN_COLUMNS = 'id, title, discipline, equipment, est_duration_min, is_public, club_id, updated_at';

/// No extended nutrients, `is_public` or `external_id`: the tool reports the
/// day's calories and macros and what was eaten, nothing more.
const FOOD_LOG_COLUMNS = 'id, started_at, item_name, meal_slot, calories, protein_g, carbs_g, fat_g';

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
  // An RPC, not a `user_settings` read: the connector's role holds no grant on
  // the settings bag, which also carries health values (decisions § 3036). The
  // function reads only the token's own row.
  readTrainingPrefs: async (token) => {
    const { data, error } = await userClient(token).rpc('mcp_training_prefs').maybeSingle();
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
  // The connector's other run facts come through definer functions, each
  // answering one question about the token's own user: they need columns and
  // `runs.metadata` the role is never granted (decisions § 3106).
  listPersonalRecords: async (token) => {
    const { data, error } = await userClient(token).rpc('mcp_personal_records');
    if (error) throw new Error(error.code ?? 'personal_records_read_failed');
    return (data ?? []) as PersonalRecordRow[];
  },
  hiddenRunCounts: async (token, { fromDay, toDay }) => {
    const { data, error } = await userClient(token).rpc('mcp_hidden_run_counts', { p_from: fromDay, p_to: toDay });
    if (error) throw new Error(error.code ?? 'hidden_run_counts_read_failed');
    return data ?? [];
  },
  markedDoneWorkouts: async (token, { fromDay, toDay }) => {
    const { data, error } = await userClient(token).rpc('mcp_marked_done_workouts', { p_from: fromDay, p_to: toDay });
    if (error) throw new Error(error.code ?? 'marked_done_read_failed');
    return (data ?? []) as MarkedDoneRow[];
  },
  handEnteredRuns: async (token, runIds) => {
    const { data, error } = await userClient(token).rpc('mcp_hand_entered_runs', { p_run_ids: runIds });
    if (error) throw new Error(error.code ?? 'hand_entered_runs_read_failed');
    return new Set((data ?? []).map((r) => r.run_id));
  },
  getRun: async (token, userId, runId) => {
    const { data, error } = await userClient(token)
      .from('runs')
      .select('id, started_at, activity_type, distance_m, duration_s, elevation_gain_m, is_dnf, source')
      .eq('user_id', userId)
      .eq('id', runId)
      .not('source', 'in', `(${EXCLUDED_RUN_SOURCES.join(',')})`)
      .maybeSingle();
    if (error) throw new Error(error.code ?? 'run_read_failed');
    return data as RunRow | null;
  },
  getRunLaps: async (token, runId) => {
    const { data, error } = await userClient(token).rpc('mcp_run_laps', { p_run_id: runId });
    if (error) throw new Error(error.code ?? 'run_laps_read_failed');
    return (data ?? []).map((r) => r.lap);
  },
  // An RPC, not a `gym_workouts` read: the connector's role holds no grant on
  // `metadata`, which also carries the gym runner's step results and drafts.
  // mcp_session_workouts() returns only the token's own session-linked
  // workouts and only the four session keys, the check-in only while the
  // runner's health-data consent stands (decisions § 3036).
  listWorkoutSessions: async (token, _userId, { fromIso, toExclusiveIso, planId, limit }) => {
    const { data, error } = await userClient(token).rpc('mcp_session_workouts', {
      p_from: fromIso,
      p_to: toExclusiveIso,
      ...(planId === null ? {} : { p_plan_id: planId }),
      p_limit: limit,
    });
    if (error) throw new Error(error.code ?? 'gym_workouts_read_failed');
    return (data ?? []) as SessionWorkoutRow[];
  },
  getWorkoutSession: async (token, _userId, workoutId) => {
    const { data, error } = await userClient(token)
      .rpc('mcp_session_workouts', { p_workout_id: workoutId })
      .maybeSingle();
    if (error) throw new Error(error.code ?? 'gym_workouts_read_failed');
    return data as SessionWorkoutRow | null;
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
        `${SESSION_PLAN_COLUMNS}, blocks:session_plan_blocks(id, position, name, rounds, rest_between_s, rest_between_rounds_s), items:session_plan_items(id, block_id, position, movement_name, kind, duration_s, reps, per_side, tempo, cue)`,
      )
      .eq('author_id', userId)
      .eq('id', planId)
      .order('position', { referencedTable: 'session_plan_items' })
      .limit(maxItems, { referencedTable: 'session_plan_items' })
      .maybeSingle();
    if (error) throw new Error(error.code ?? 'session_plans_read_failed');
    return data as SessionPlanDetailRow | null;
  },
  // Every gated tool group's flag in one call per request (decisions § 3046).
  // The food_log policy and the plan write functions read the same rows.
  readToolFlags: async (token) => {
    const { data, error } = await userClient(token).rpc('mcp_tool_flags');
    if (error) throw new Error(error.code ?? 'tool_flags_read_failed');
    return parseToolFlags(data);
  },
  // As the token's user: public.mcp_spend_tool_call() keys the ceiling on
  // auth.uid() and refuses a token whose grant session is gone.
  spendToolCall: async (token) => {
    const { data, error } = await userClient(token).rpc('mcp_spend_tool_call').single();
    if (error) throw new Error(error.code ?? 'rate_limit_failed');
    return data.allowed ? { allowed: true } : { allowed: false, retryAfterSeconds: data.retry_after_seconds };
  },
  // Argument names only, never values (audit.ts); the function takes the
  // user and the OAuth client from the token.
  recordToolCall: async (token, call) => {
    const { error } = await userClient(token).rpc('mcp_record_tool_call', {
      p_tool: call.tool,
      p_arg_keys: call.argKeys,
      p_outcome: call.outcome,
    });
    if (error) throw new Error(error.code ?? 'audit_write_failed');
  },
  nutrition: {
    // A narrow boolean for the token's own user (migration
    // 20280219100000): the connector role is never granted get_my_profile(),
    // which would hand it the whole profile row.
    readHealthConsent: async (token) => {
      const { data, error } = await userClient(token).rpc('has_health_data_consent');
      if (error) throw new Error(error.code ?? 'health_consent_read_failed');
      return data === true;
    },
    listFoodLog: async (token, userId, { fromIso, toExclusiveIso, limit }) => {
      const { data, error } = await userClient(token)
        .from('food_log')
        .select(FOOD_LOG_COLUMNS)
        .eq('user_id', userId)
        .gte('started_at', fromIso)
        .lt('started_at', toExclusiveIso)
        .order('started_at', { ascending: false })
        .order('id', { ascending: false })
        .limit(limit);
      if (error) throw new Error(error.code ?? 'food_log_read_failed');
      return (data ?? []) as FoodLogRow[];
    },
  },
  // Off unless the `mcp_plan_write` feature flag is on (decisions § 3042).
  // The role holds no table write privilege: each write is one SECURITY
  // DEFINER function that checks the session, the same flag, ownership and
  // the payload, so a refusal comes back as its own SQLSTATE.
  planWrites: {
    createPlan: async (token, payload) => {
      const { data, error } = await userClient(token).rpc('mcp_create_session_plan', { payload }).single();
      if (error) throw planWriteFailure(error, 'session_plan_create_failed');
      const row = data as { id: string; updated_at: string };
      return { plan_id: row.id, updated_at: row.updated_at } satisfies PlanWriteResult;
    },
    updatePlan: async (token, planId, expectedUpdatedAt, payload) => {
      const { data, error } = await userClient(token)
        .rpc('mcp_update_session_plan', { p_id: planId, p_expected_updated_at: expectedUpdatedAt, payload })
        .single();
      if (error) throw planWriteFailure(error, 'session_plan_update_failed');
      const row = data as { id: string; updated_at: string };
      return { plan_id: row.id, updated_at: row.updated_at } satisfies PlanWriteResult;
    },
    deletePlan: async (token, planId) => {
      const { data, error } = await userClient(token).rpc('mcp_delete_session_plan', { p_id: planId }).single();
      if (error) throw planWriteFailure(error, 'session_plan_delete_failed');
      const row = data as { id: string; title: string; sessions_kept: number };
      return { plan_id: row.id, title: row.title, sessions_kept: row.sessions_kept } satisfies PlanDeleteResult;
    },
  },
  // Off unless both `mcp_food_write` and `mcp_food_log` are on (decisions
  // § 3044). public.mcp_log_food checks the session, both flags, health-data
  // consent and the payload, and writes only the token user's rows.
  foodWrites: {
    logFood: async (token, payload) => {
      const { data, error } = await userClient(token).rpc('mcp_log_food', { payload });
      if (error) throw foodWriteFailure(error);
      const rows = (data ?? []) as Record<string, unknown>[];
      return { logged: rows.map(loggedFood), repeated: rows.length > 0 && rows[0].repeated === true };
    },
  },
  // Off unless the `mcp_training_write` feature flag is on (decisions § 3045):
  // the same pattern as the plan writes, through two definer functions.
  trainingWrites: {
    logManualRun: async (token, payload) => {
      const { data, error } = await userClient(token).rpc('mcp_log_manual_run', { payload }).single();
      if (error) throw trainingWriteFailure(error, 'manual_run_create_failed');
      const row = data as { id: string; started_at: string; is_public: boolean; followers_only: boolean; repeated: boolean };
      return {
        run_id: row.id,
        started_at: row.started_at,
        visibility: runVisibility(row.is_public, row.followers_only),
        repeated: row.repeated === true,
      } satisfies ManualRunResult;
    },
    movePlannedWorkout: async (token, workoutId, newDate) => {
      const { data, error } = await userClient(token)
        .rpc('mcp_move_planned_workout', { p_workout_id: workoutId, p_new_date: newDate })
        .single();
      if (error) throw trainingWriteFailure(error, 'planned_workout_move_failed');
      const row = data as { workout_id: string; from_date: string; to_date: string; swapped_workout_id: string | null };
      return {
        workout_id: row.workout_id,
        from_date: row.from_date,
        to_date: row.to_date,
        swapped_workout_id: row.swapped_workout_id,
      } satisfies MoveWorkoutResult;
    },
  },
});

Deno.serve(withSentry('mcp', handler));
