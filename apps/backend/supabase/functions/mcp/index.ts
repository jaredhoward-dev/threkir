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

import { createClient } from 'npm:@supabase/supabase-js@2.121.0';
import type { Database, Json } from '../_shared/database.ts';
import { publishableKey } from '../_shared/api_keys.ts';
import { reportSafeFailure, withSentry } from '../_shared/sentry.ts';
import { parseAgeState } from './age_gate.ts';
import { makeMcpHandler, type SessionCheck } from './handler.ts';
import type { RunMotion } from './run_tools.ts';
import { EXCLUDED_RUN_SOURCES, parseAllowedOrigins, resourceUrl, type RunRow, sessionCheckFromStatus } from './lib.ts';
import type { MarkedDoneRow, PersonalRecordRow, PlanRow, PlanWorkoutRow } from './training.ts';
import { type Adherence, planAuthor, type SessionPlanDetailRow, type SessionPlanListRow, type SessionWorkoutRow } from './sessions.ts';
import type { NutritionTargetsRow } from './nutrition_targets.ts';
import { parseToolFlags } from './tool_flags.ts';
import { restorableOf } from './trash.ts';
import { parseConsentPage } from './consent_page.ts';
import { type PlanCreateResult, type PlanDeleteResult, planWriteFailure, type PlanWriteResult } from './session_writes.ts';
import { foodWriteFailure, shownFoodRow } from './food_writes.ts';
import type { GoalChangeReply, GoalsRow } from './goal_tools.ts';
import type { RouteLinkReply, RouteRenameReply, SavedRoutesRow } from './saved_route_tools.ts';
import { type SavedMealFoodsRow, type SavedMealsRow } from './saved_meal_tools.ts';
import type { BadgesRow, ChallengesRow, TrainingLoadRow } from './progress_tools.ts';
import type { GearAddReply, GearRetireReply, GearRow, GearTagReply } from './gear_tools.ts';
import { refusalWords } from './failures.ts';
import { type ManualRunResult, runVisibility, TrainingWriteError, trainingWriteFailure } from './training_writes.ts';
import type { DraftReply, SaveReply, UndoReply } from './plan_change_tools.ts';
import type { RaceSearchReply } from './race_tools.ts';
import { type GymRoutineRow, type GymWorkoutRow, gymWriteFailure } from './gym_tools.ts';
import type { WholePlanDraftReply } from './plan_tools.ts';
import type { AskedChange, WaitingChange } from './own_data_tools.ts';
import type { RunNotesRow } from './run_notes_tools.ts';
import type { SettingsRow } from './settings_tools.ts';
import type { MarkedWorkout, RenamedPlan, ResumedPlan, UpkeptPlan } from './plan_upkeep_tools.ts';
import type { AddedWater, CorrectedWater } from './water_tools.ts';
import type { BodyWeightSaved, NutritionPlanRead, NutritionPlanSaved } from './nutrition_plan_tools.ts';

const DEFAULT_ALLOWED_ORIGINS = ['https://claude.ai', 'https://claude.com'];

/// Claude's own discovery and token calls time out at 10 s; leave room.
const AUTH_CHECK_TIMEOUT_MS = 5_000;

const SESSION_PLAN_COLUMNS =
  'id, title, discipline, equipment, est_duration_min, is_public, club_id, from_club_template, created_at, updated_at';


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
  allowedOrigins: parseAllowedOrigins(Deno.env.get('MCP_ALLOWED_ORIGINS'), DEFAULT_ALLOWED_ORIGINS),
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
  // Both plan reads are RPCs, not table reads: the connector's role holds no
  // grant on a workout's free text or step bag, and the functions withhold
  // heart rate and any run from an excluded source before a row reaches here
  // (decisions § 3105). They answer only for the token's own user.
  listPlans: async (token) => {
    const { data, error } = await userClient(token).rpc('mcp_training_plans');
    if (error) throw new Error(error.code ?? 'plans_read_failed');
    return (data ?? []) as PlanRow[];
  },
  listPlanWorkouts: async (token, _userId, { planIds, fromIso, toIso, raceOnly }) => {
    const { data, error } = await userClient(token).rpc('mcp_plan_workouts', {
      p_plan_ids: planIds,
      p_from: fromIso,
      p_to: toIso,
      p_race_only: raceOnly,
    });
    if (error) throw new Error(error.code ?? 'plan_workouts_read_failed');
    return (data ?? []) as PlanWorkoutRow[];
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
  runMotion: async (token, runIds) => {
    const { data, error } = await userClient(token).rpc('mcp_run_motion', { p_run_ids: runIds });
    if (error) throw new Error(error.code ?? 'run_motion_read_failed');
    return new Map((data ?? []).map((r): [string, RunMotion] => [r.run_id, r]));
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
      .select('id, title, club_id, from_club_template')
      .eq('author_id', userId)
      .in('id', planIds);
    if (error) throw new Error(error.code ?? 'session_plans_read_failed');
    return new Map((data ?? []).map((p) => [p.id, { title: p.title, written_by: planAuthor(p) }]));
  },
  // The RPC because the role cannot read gym_workouts.metadata, which names
  // the plan a session followed.
  listSessionPlans: async (token, userId, { limit }) => {
    const client = userClient(token);
    const [plans, usage] = await Promise.all([
      client
        .from('session_plans')
        .select(SESSION_PLAN_COLUMNS)
        .eq('author_id', userId)
        .order('updated_at', { ascending: false })
        .limit(limit),
      client.rpc('mcp_session_plan_usage'),
    ]);
    if (plans.error) throw new Error(plans.error.code ?? 'session_plans_read_failed');
    if (usage.error) throw new Error(usage.error.code ?? 'gym_workouts_read_failed');
    const followed = new Map((usage.data ?? []).map((u) => [u.plan_id, u]));
    return (plans.data ?? []).map((p) => ({
      ...p,
      last_followed_at: followed.get(p.id)?.last_followed_at ?? null,
      times_followed: followed.get(p.id)?.times_followed ?? 0,
    })) satisfies SessionPlanListRow[];
  },
  getSessionPlan: async (token, userId, planId, { maxItems }) => {
    const { data, error } = await userClient(token)
      .from('session_plans')
      .select(
        `${SESSION_PLAN_COLUMNS}, wait_between_steps, blocks:session_plan_blocks(id, position, name, rounds, rest_between_s, rest_between_rounds_s), items:session_plan_items(id, block_id, position, movement_name, kind, duration_s, reps, per_side, tempo, cue, repeats, rest_s, side_order)`,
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
  reportFailure: (where, error) => reportSafeFailure('mcp', where, error),
  readAgeState: async (token) => {
    const { data, error } = await userClient(token).rpc('connector_age_state');
    if (error) throw new Error(error.code ?? 'age_state_read_failed');
    return parseAgeState(data);
  },
  readConsentPage: async (token) => {
    const { data, error } = await userClient(token).rpc('mcp_consent_page');
    if (error) throw new Error(error.code ?? 'consent_page_read_failed');
    return parseConsentPage(data);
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
    // The function holds back a name that mentions heart rate and reads as
    // the caller, newest first (decisions § 3338).
    listFoodLog: async (token, _userId, { fromIso, toExclusiveIso, limit }) => {
      const { data, error } = await userClient(token)
        .rpc('mcp_list_food_log', { p_from: fromIso, p_to: toExclusiveIso, p_limit: limit });
      if (error) throw new Error(error.code ?? 'food_log_read_failed');
      return ((data ?? []) as unknown[]).map(shownFoodRow);
    },
    // The database works the targets out and returns no body metric: the role
    // holds no grant on body_metrics, user_profiles or the settings bag.
    readNutritionTargets: async (token, day) => {
      const { data, error } = await userClient(token).rpc('mcp_nutrition_targets', { p_day: day });
      if (error) throw new Error(error.code ?? 'nutrition_targets_read_failed');
      return data as unknown as NutritionTargetsRow | null;
    },
    readWaterIntake: async (token, day) => {
      const { data, error } = await userClient(token).rpc('mcp_water_intake', { p_day: day });
      if (error) throw new Error(error.code ?? 'water_intake_read_failed');
      return data as { drunk_ml: number | null } | null;
    },
  },
  // Gym log and routines through two definer functions (decisions § 3118).
  gym: {
    readTrainingPrefs: async (token) => {
      const { data, error } = await userClient(token).rpc('mcp_training_prefs').maybeSingle();
      if (error) throw new Error(error.code ?? 'training_prefs_read_failed');
      return data;
    },
    listGymWorkouts: async (token, { fromIso, toExclusiveIso, limit }) => {
      const { data, error } = await userClient(token).rpc('mcp_gym_workouts', {
        p_from: fromIso,
        p_to: toExclusiveIso,
        p_limit: limit,
      });
      if (error) throw new Error(error.code ?? 'gym_workouts_read_failed');
      return (data ?? []) as unknown as GymWorkoutRow[];
    },
    listGymRoutines: async (token) => {
      const { data, error } = await userClient(token).rpc('mcp_gym_routines');
      if (error) throw new Error(error.code ?? 'gym_routines_read_failed');
      return (data ?? []) as unknown as GymRoutineRow[];
    },
  },
  // Off unless the `mcp_gym_write` feature flag is on (decisions § 3118).
  gymWrites: {
    createRoutine: async (token, payload) => {
      const { data, error } = await userClient(token)
        .rpc('mcp_create_gym_routine', { payload: payload as unknown as Json })
        .single();
      if (error) throw gymWriteFailure(error, 'gym_routine_create_failed');
      const row = data as { id: string; repeated: boolean };
      return { routine_id: row.id, repeated: row.repeated === true };
    },
    deleteRoutine: async (token, routineId) => {
      const { data, error } = await userClient(token).rpc('mcp_delete_gym_routine', { p_id: routineId }).single();
      if (error) throw gymWriteFailure(error, 'gym_routine_delete_failed');
      const row = data as { id: string; title: string; workouts_kept: number };
      return { routine_id: row.id, title: row.title, workouts_kept: row.workouts_kept, ...restorableOf(data) };
    },
  },
  // Off unless the `mcp_gym_log_write` feature flag is on (decisions § 3201).
  gymLog: {
    logWorkout: async (token, payload) => {
      const { data, error } = await userClient(token)
        .rpc('mcp_log_gym_workout', { payload: payload as unknown as Json })
        .single();
      if (error) throw gymWriteFailure(error, 'gym_workout_create_failed');
      const row = data as { id: string; started_at: string; set_count: number; volume_kg: number; repeated: boolean };
      return {
        workout_id: row.id,
        started_at: row.started_at,
        set_count: row.set_count,
        volume_kg: row.volume_kg,
        repeated: row.repeated === true,
      };
    },
    undoWorkout: async (token, workoutId) => {
      const { data, error } = await userClient(token).rpc('mcp_undo_gym_workout', { p_id: workoutId }).single();
      if (error) throw gymWriteFailure(error, 'gym_workout_undo_failed');
      const row = data as { id: string; started_at: string };
      return { workout_id: row.id, started_at: row.started_at, ...restorableOf(data) };
    },
    undoableWorkouts: async (token, workoutIds) => {
      const { data, error } = await userClient(token).rpc('mcp_undoable_gym_workouts', { p_workout_ids: workoutIds });
      if (error) throw new Error(error.code ?? 'undoable_gym_workouts_read_failed');
      return new Set((data ?? []).map((r) => r.workout_id));
    },
  },
  // Off unless the `mcp_gym_log_write` feature flag is on (decisions § 3283).
  sessionLog: {
    logSession: async (token, payload) => {
      const { data, error } = await userClient(token)
        .rpc('mcp_log_session', { payload: payload as unknown as Json })
        .single();
      if (error) throw gymWriteFailure(error, 'session_log_failed');
      const row = data as {
        id: string;
        started_at: string;
        adherence: Adherence;
        completed_steps: number;
        total_steps: number | null;
        set_count: number;
        repeated: boolean;
      };
      return {
        workout_id: row.id,
        started_at: row.started_at,
        adherence: row.adherence,
        completed_steps: row.completed_steps,
        total_steps: row.total_steps,
        set_count: row.set_count,
        repeated: row.repeated === true,
      };
    },
  },
  // Off unless the `mcp_own_data_write` feature flag is on (decisions § 3221).
  ownData: {
    requestWorkoutEdit: async (token, payload) => {
      const { data, error } = await userClient(token)
        .rpc('mcp_request_gym_workout_edit', { payload: payload as unknown as Json });
      if (error) throw gymWriteFailure(error, 'gym_workout_edit_request_failed');
      return data as unknown as AskedChange;
    },
    requestWorkoutDelete: async (token, workoutId, requestId) => {
      const { data, error } = await userClient(token)
        .rpc('mcp_request_gym_workout_delete', { p_workout_id: workoutId, p_request_id: requestId });
      if (error) throw gymWriteFailure(error, 'gym_workout_delete_request_failed');
      return data as unknown as AskedChange;
    },
    requestWaterTotal: async (token, payload) => {
      const { data, error } = await userClient(token).rpc('mcp_request_water_total', { payload });
      if (error) throw gymWriteFailure(error, 'water_total_request_failed');
      return data as unknown as AskedChange;
    },
    requestSavedMealEdit: async (token, payload) => {
      const { data, error } = await userClient(token)
        .rpc('mcp_request_saved_meal_edit', { payload: payload as unknown as Json });
      if (error) throw gymWriteFailure(error, 'saved_meal_edit_request_failed');
      return data as unknown as AskedChange;
    },
    requestSavedMealDelete: async (token, savedMealId, requestId) => {
      const { data, error } = await userClient(token)
        .rpc('mcp_request_saved_meal_delete', { p_saved_meal_id: savedMealId, p_request_id: requestId });
      if (error) throw gymWriteFailure(error, 'saved_meal_delete_request_failed');
      return data as unknown as AskedChange;
    },
    waitingChanges: async (token) => {
      const { data, error } = await userClient(token).rpc('mcp_waiting_changes');
      if (error) throw gymWriteFailure(error, 'waiting_changes_read_failed');
      return data as unknown as WaitingChange[];
    },
  },
  // Off unless the `mcp_own_data_write` feature flag is on (decisions § 3248).
  runEdits: {
    requestRunEdit: async (token, payload) => {
      const { data, error } = await userClient(token)
        .rpc('mcp_request_run_edit', { payload: payload as unknown as Json });
      if (error) throw gymWriteFailure(error, 'run_edit_request_failed');
      return data as unknown as AskedChange;
    },
  },
  // Off unless the `mcp_own_data_write` feature flag is on (decisions § 3281).
  runDeletes: {
    requestRunDelete: async (token, runId, requestId) => {
      const { data, error } = await userClient(token)
        .rpc('mcp_request_run_delete', { p_run_id: runId, p_request_id: requestId });
      if (error) throw gymWriteFailure(error, 'run_delete_request_failed');
      return data as unknown as AskedChange;
    },
  },
  // Off unless the `mcp_own_data_write` feature flag is on (decisions § 3282).
  routineEdits: {
    requestRoutineEdit: async (token, payload) => {
      const { data, error } = await userClient(token)
        .rpc('mcp_request_gym_routine_edit', { payload: payload as unknown as Json });
      if (error) throw gymWriteFailure(error, 'gym_routine_edit_request_failed');
      return data as unknown as AskedChange;
    },
    requestRoutineDelete: async (token, routineId, requestId) => {
      const { data, error } = await userClient(token)
        .rpc('mcp_request_gym_routine_delete', { p_routine_id: routineId, p_request_id: requestId });
      if (error) throw gymWriteFailure(error, 'gym_routine_delete_request_failed');
      return data as unknown as AskedChange;
    },
  },
  // Off unless the `mcp_own_data_write`, `mcp_food_write` and `mcp_food_log`
  // feature flags are on (decisions § 3284).
  foodEntryRequests: {
    requestFoodEntryEdit: async (token, payload) => {
      const { data, error } = await userClient(token)
        .rpc('mcp_request_food_entry_edit', { payload: payload as unknown as Json });
      if (error) throw gymWriteFailure(error, 'food_entry_edit_request_failed');
      return data as unknown as AskedChange;
    },
    requestFoodEntryDelete: async (token, entryId, requestId) => {
      const { data, error } = await userClient(token)
        .rpc('mcp_request_food_entry_delete', { p_entry_id: entryId, p_request_id: requestId });
      if (error) throw gymWriteFailure(error, 'food_entry_delete_request_failed');
      return data as unknown as AskedChange;
    },
  },
  // Off unless the function holds MCP_QUESTION_STATE_KEY and the
  // `mcp_chat_question` feature flag is on for the runner (decisions § 3563).
  chatQuestion: {
    changeQuestion: async (token, changeId) => {
      const { data, error } = await userClient(token).rpc('mcp_change_question', { p_id: changeId });
      if (error) throw gymWriteFailure(error, 'change_question_read_failed');
      return data;
    },
    answerChange: async (token, changeId, approve) => {
      const { data, error } = await userClient(token).rpc('mcp_answer_change_request', { p_id: changeId, p_approve: approve });
      if (error) throw gymWriteFailure(error, 'change_question_answer_failed');
      return data;
    },
    changeStatus: async (token, changeId) => {
      const { data, error } = await userClient(token).rpc('mcp_change_request_status', { p_id: changeId });
      if (error) throw gymWriteFailure(error, 'change_question_status_failed');
      return data;
    },
  },
  questionStateKey: Deno.env.get('MCP_QUESTION_STATE_KEY'),
  // Off unless the `mcp_plan_upkeep` feature flag is on (decisions § 3219).
  planUpkeep: {
    markWorkout: async (token, workoutId, done, confirmed) => {
      const { data, error } = await userClient(token).rpc('mcp_mark_planned_workout', {
        p_workout_id: workoutId,
        p_done: done,
        p_confirmed: confirmed,
      });
      if (error) throw trainingWriteFailure(error, 'planned_workout_mark_failed');
      return data as unknown as MarkedWorkout;
    },
    pause: async (token, planId) => {
      const { data, error } = await userClient(token).rpc('mcp_pause_training_plan', { p_plan_id: planId });
      if (error) throw trainingWriteFailure(error, 'training_plan_pause_failed');
      return data as unknown as UpkeptPlan;
    },
    resume: async (token, planId, newEndDate) => {
      const { data, error } = await userClient(token).rpc('mcp_resume_training_plan', {
        p_plan_id: planId,
        ...(newEndDate === null ? {} : { p_new_end_date: newEndDate }),
      });
      if (error) throw trainingWriteFailure(error, 'training_plan_resume_failed');
      return data as unknown as ResumedPlan;
    },
    rename: async (token, planId, currentName, newName) => {
      const { data, error } = await userClient(token).rpc('mcp_rename_training_plan', {
        p_plan_id: planId,
        p_current_name: currentName,
        p_new_name: newName,
      });
      if (error) throw trainingWriteFailure(error, 'training_plan_rename_failed');
      return data as unknown as RenamedPlan;
    },
  },
  // Off unless the `mcp_plan_upkeep` and `mcp_own_data_write` feature flags
  // are on (decisions § 3579).
  planEnd: {
    requestPlanEnd: async (token, planId, endAs, requestId) => {
      const { data, error } = await userClient(token)
        .rpc('mcp_request_plan_end', { p_plan_id: planId, p_end_as: endAs, p_request_id: requestId });
      if (error) throw gymWriteFailure(error, 'plan_end_request_failed');
      return data as unknown as AskedChange;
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
      const row = data as { id: string; updated_at: string; repeated: boolean };
      return { plan_id: row.id, updated_at: row.updated_at, repeated: row.repeated === true } satisfies PlanCreateResult;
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
      return { plan_id: row.id, title: row.title, sessions_kept: row.sessions_kept, ...restorableOf(data) } satisfies PlanDeleteResult;
    },
  },
  // Off unless both `mcp_food_write` and `mcp_food_log` are on (decisions
  // § 3044, § 3109). Each definer function checks the session, both flags,
  // health-data consent and the payload, and writes only the token user's rows.
  foodWrites: {
    logFood: async (token, payload) => {
      const { data, error } = await userClient(token).rpc('mcp_log_food', { payload });
      if (error) throw foodWriteFailure(error);
      const rows = data ?? [];
      return { logged: rows.map((r) => shownFoodRow(r.entry)), repeated: rows.length > 0 && rows[0].repeated === true };
    },
    updateFoodEntry: async (token, entryId, changes) => {
      const { data, error } = await userClient(token).rpc('mcp_update_food_entry', { p_id: entryId, changes });
      if (error) throw foodWriteFailure(error);
      const r = data as { entry: unknown; previous: unknown };
      return { entry: shownFoodRow(r.entry), previous: shownFoodRow(r.previous) };
    },
    deleteFoodEntry: async (token, entryId) => {
      const { data, error } = await userClient(token).rpc('mcp_delete_food_entry', { p_id: entryId });
      if (error) throw foodWriteFailure(error);
      return {
        deleted: shownFoodRow(data),
        repeated: (data as { repeated?: unknown } | null)?.repeated === true,
        ...restorableOf(data),
      };
    },
  },
  // Off unless the `mcp_training_write` feature flag is on (decisions § 3045):
  // the same pattern as the plan writes, through a definer function.
  trainingWrites: {
    logManualRun: async (token, payload) => {
      const { data, error } = await userClient(token).rpc('mcp_log_manual_run', { payload }).single();
      if (error) throw trainingWriteFailure(error, 'manual_run_create_failed');
      const row = data as {
        id: string;
        started_at: string;
        is_public: boolean;
        followers_only: boolean;
        repeated: boolean;
        refusal: string | null;
      };
      // The function answers a clash rather than raising it, so the day's
      // slot it spent is kept (decisions § 3114).
      if (row.refusal) throw new TrainingWriteError('MCPV1', refusalWords(row.refusal));
      return {
        run_id: row.id,
        started_at: row.started_at,
        visibility: runVisibility(row.is_public, row.followers_only),
        repeated: row.repeated === true,
      } satisfies ManualRunResult;
    },
    undoManualRun: async (token, runId) => {
      const { data, error } = await userClient(token).rpc('mcp_undo_manual_run', { p_id: runId }).single();
      if (error) throw trainingWriteFailure(error, 'manual_run_undo_failed');
      const row = data as { id: string; started_at: string; repeated: boolean };
      return { run_id: row.id, started_at: row.started_at, repeated: row.repeated === true, ...restorableOf(data) };
    },
    undoableRuns: async (token, runIds) => {
      const { data, error } = await userClient(token).rpc('mcp_undoable_runs', { p_run_ids: runIds });
      if (error) throw new Error(error.code ?? 'undoable_runs_read_failed');
      return new Set((data ?? []).map((r) => r.run_id));
    },
  },
  // While `mcp_training_load_read` is on (decisions § 3203).
  progress: {
    trainingLoad: async (token) => {
      const { data, error } = await userClient(token).rpc('mcp_training_load');
      if (error) throw trainingWriteFailure(error, 'training_load_read_failed');
      return data as unknown as TrainingLoadRow;
    },
    badges: async (token) => {
      const { data, error } = await userClient(token).rpc('mcp_badges_and_streaks');
      if (error) throw trainingWriteFailure(error, 'badges_read_failed');
      return data as unknown as BadgesRow;
    },
    challenges: async (token) => {
      const { data, error } = await userClient(token).rpc('mcp_challenges');
      if (error) throw trainingWriteFailure(error, 'challenges_read_failed');
      return data as unknown as ChallengesRow;
    },
  },
  // Off unless the `mcp_saved_routes` feature flag is on (decisions § 3218).
  savedRoutes: {
    list: async (token) => {
      const { data, error } = await userClient(token).rpc('mcp_list_saved_routes');
      if (error) throw trainingWriteFailure(error, 'saved_routes_read_failed');
      return data as unknown as SavedRoutesRow;
    },
    rename: async (token, change) => {
      const { data, error } = await userClient(token).rpc('mcp_rename_saved_route', { payload: change as unknown as Json });
      if (error) throw trainingWriteFailure(error, 'saved_route_rename_failed');
      return data as unknown as RouteRenameReply;
    },
    linkRun: async (token, change) => {
      const { data, error } = await userClient(token).rpc('mcp_link_run_to_route', { payload: change as unknown as Json });
      if (error) throw trainingWriteFailure(error, 'saved_route_link_failed');
      return data as unknown as RouteLinkReply;
    },
  },
  // Off unless the `mcp_settings` feature flag is on (decisions § 3269).
  settings: {
    list: async (token) => {
      const { data, error } = await userClient(token).rpc('mcp_list_settings');
      if (error) throw gymWriteFailure(error, 'settings_read_failed');
      return data as unknown as SettingsRow;
    },
    requestChange: async (token, payload) => {
      const { data, error } = await userClient(token).rpc('mcp_request_setting_change', { payload });
      if (error) throw gymWriteFailure(error, 'setting_change_request_failed');
      return data as unknown as AskedChange;
    },
  },
  // Off unless the `mcp_run_notes` feature flag is on and the runner said yes
  // for the calling app (decisions § 3550).
  runNotes: {
    list: async (token, limit, before) => {
      const { data, error } = await userClient(token).rpc('mcp_list_run_notes', { p_limit: limit, ...(before === null ? {} : { p_before: before }) });
      if (error) throw gymWriteFailure(error, 'run_notes_read_failed');
      return data as unknown as RunNotesRow;
    },
  },
  // Off unless the `mcp_saved_meals` feature flag is on (decisions § 3228).
  savedMeals: {
    list: async (token) => {
      const { data, error } = await userClient(token).rpc('mcp_list_saved_meals');
      if (error) throw foodWriteFailure(error);
      return data as unknown as SavedMealsRow;
    },
    get: async (token, savedMealId) => {
      const { data, error } = await userClient(token).rpc('mcp_get_saved_meal', { p_id: savedMealId });
      if (error) throw foodWriteFailure(error);
      return data as unknown as SavedMealFoodsRow;
    },
    log: async (token, payload) => {
      const { data, error } = await userClient(token).rpc('mcp_log_saved_meal', { payload });
      if (error) throw foodWriteFailure(error);
      const rows = data ?? [];
      return { logged: rows.map((r) => shownFoodRow(r.entry)), repeated: rows.length > 0 && rows[0].repeated === true };
    },
  },
  // Off unless the `mcp_water_write` feature flag is on (decisions § 3227).
  water: {
    add: async (token, water) => {
      const { data, error } = await userClient(token).rpc('mcp_add_water', { payload: water });
      if (error) throw trainingWriteFailure(error, 'water_add_failed');
      return data as unknown as AddedWater;
    },
    correct: async (token, change) => {
      const { data, error } = await userClient(token).rpc('mcp_correct_added_water', {
        p_addition_id: change.addition_id,
        p_amount: change.amount,
        p_unit: change.unit,
      });
      if (error) throw trainingWriteFailure(error, 'water_correct_failed');
      return data as unknown as CorrectedWater;
    },
  },
  // The read with `mcp_food_log` on, the writes with `mcp_food_write` on as
  // well (decisions § 3285). A failure is named by its code, never its message.
  nutritionPlan: {
    read: async (token) => {
      const { data, error } = await userClient(token).rpc('mcp_nutrition_plan');
      if (error) throw new Error(error.code ?? 'nutrition_plan_read_failed');
      return data as unknown as NutritionPlanRead | null;
    },
    set: async (token, plan) => {
      const { data, error } = await userClient(token).rpc('mcp_set_nutrition_plan', { payload: plan });
      if (error) throw trainingWriteFailure(error, 'nutrition_plan_set_failed');
      return data as unknown as NutritionPlanSaved;
    },
    logWeight: async (token, entry) => {
      const { data, error } = await userClient(token).rpc('mcp_log_body_weight', { payload: entry });
      if (error) throw trainingWriteFailure(error, 'body_weight_log_failed');
      return data as unknown as BodyWeightSaved;
    },
  },
  // get_goals always; set_goals only while `mcp_goal_write` is on (decisions
  // § 3119). Both read and write the settings bag only through these two.
  goals: {
    read: async (token) => {
      const { data, error } = await userClient(token).rpc('mcp_get_goals');
      if (error) throw trainingWriteFailure(error, 'goals_read_failed');
      return data as unknown as GoalsRow;
    },
    set: async (token, change) => {
      const { data, error } = await userClient(token).rpc('mcp_set_goals', { payload: change as unknown as Json });
      if (error) throw trainingWriteFailure(error, 'goals_write_failed');
      return data as unknown as GoalChangeReply;
    },
  },
  // list and add only while `mcp_gear` is on, retire and tag only with
  // `mcp_gear_edit` too (decisions § 3198). The connector role holds no grant
  // on `gear` or `run_gear`: these functions are the way in.
  gear: {
    list: async (token) => {
      const { data, error } = await userClient(token).rpc('mcp_list_gear');
      if (error) throw trainingWriteFailure(error, 'gear_list_failed');
      return data as unknown as GearRow[];
    },
    add: async (token, item) => {
      const { data, error } = await userClient(token).rpc('mcp_add_gear', { payload: item as unknown as Json });
      if (error) throw trainingWriteFailure(error, 'gear_add_failed');
      return data as unknown as GearAddReply;
    },
    retire: async (token, change) => {
      const { data, error } = await userClient(token).rpc('mcp_retire_gear', { payload: change as unknown as Json });
      if (error) throw trainingWriteFailure(error, 'gear_retire_failed');
      return data as unknown as GearRetireReply;
    },
    tagRun: async (token, change) => {
      const { data, error } = await userClient(token).rpc('mcp_tag_run_gear', { payload: change as unknown as Json });
      if (error) throw trainingWriteFailure(error, 'gear_tag_failed');
      return data as unknown as GearTagReply;
    },
  },
  // Same flag (decisions § 3113). The three functions answer jsonb, shaped
  // for the runner in plan_change_tools.ts.
  planChanges: {
    draft: async (token, operations, planId) => {
      const { data, error } = await userClient(token).rpc('mcp_draft_plan_change', {
        p_operations: operations as unknown as Json,
        ...(planId === null ? {} : { p_plan_id: planId }),
      });
      if (error) throw trainingWriteFailure(error, 'plan_change_draft_failed');
      return data as unknown as DraftReply;
    },
    save: async (token, draftId, { confirmed, applyWithoutCoach }) => {
      const { data, error } = await userClient(token).rpc('mcp_save_plan_change', {
        p_draft_id: draftId,
        p_confirmed: confirmed,
        p_apply_without_coach: applyWithoutCoach,
      });
      if (error) throw trainingWriteFailure(error, 'plan_change_save_failed');
      return data as unknown as SaveReply;
    },
    undo: async (token, changeId) => {
      const { data, error } = await userClient(token).rpc('mcp_undo_plan_change', { p_change_id: changeId });
      if (error) throw trainingWriteFailure(error, 'plan_change_undo_failed');
      return data as unknown as UndoReply;
    },
  },
  // Off unless the `mcp_race_write` feature flag is on (decisions § 3229).
  races: {
    search: async (token, search) => {
      const { data, error } = await userClient(token).rpc('mcp_search_races', {
        p_name: search.name,
        p_place: search.place,
        p_distance: search.distance,
        p_from: search.from,
        p_to: search.to,
        p_limit: search.limit,
      });
      if (error) throw trainingWriteFailure(error, 'race_search_failed');
      return data as unknown as RaceSearchReply;
    },
    draft: async (token, change, planId) => {
      const { data, error } = await userClient(token).rpc('mcp_draft_race_change', {
        p_change: change as unknown as Json,
        ...(planId === null ? {} : { p_plan_id: planId }),
      });
      if (error) throw trainingWriteFailure(error, 'race_change_draft_failed');
      return data as unknown as DraftReply;
    },
  },
  // Same flag (decisions § 3115): a whole plan is drafted here and started
  // only by the runner in the app.
  planDrafts: {
    draft: async (token, plan, weeks, overlap, requestId) => {
      const { data, error } = await userClient(token).rpc('mcp_draft_training_plan', {
        p_plan: plan as unknown as Json,
        p_weeks: weeks as unknown as Json,
        p_overlap: overlap,
        p_request_id: requestId,
      });
      if (error) throw trainingWriteFailure(error, 'training_plan_draft_failed');
      return data as unknown as WholePlanDraftReply;
    },
    discard: async (token, draftId) => {
      const { data, error } = await userClient(token).rpc('mcp_discard_training_plan_draft', { p_draft_id: draftId });
      if (error) throw trainingWriteFailure(error, 'training_plan_discard_failed');
      return data as unknown as { draft_id: string; status: string };
    },
  },
});

Deno.serve(withSentry('mcp', handler));
