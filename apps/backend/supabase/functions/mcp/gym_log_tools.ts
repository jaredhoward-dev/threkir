/// The connector's gym log writes (issue #1684 P2.1, P2.2; decisions § 3201):
/// log_gym_workout and undo_gym_workout, each one SECURITY DEFINER function
/// behind the `mcp_gym_log_write` flag (migration 20280422105000). The
/// functions check the session, the flag, ownership and every payload rule;
/// this file shapes what goes in and words what comes back.

import type { McpServer } from 'npm:@modelcontextprotocol/server@2.6.0';
import { GymWriteError, SET_TYPES } from './gym_tools.ts';
import { isUuid, UUID_PATTERN } from './sessions.ts';
import { strictInput } from './strict_input.ts';
import { isTimestampWithOffset, REQUEST_ID_SCHEMA, TIMESTAMP_WITH_OFFSET_PATTERN } from './training_writes.ts';
import { RESTORE_NOTICE, type Restorable, restoreText } from './trash.ts';

export const GYM_LOG_MAX_EXERCISES = 30;
export const GYM_LOG_MAX_SETS = 20;
export const GYM_LOG_MAX_DURATION_S = 86_400;
export const GYM_LOGS_A_DAY = 30;

export type GymLogSet = {
  set_type?: (typeof SET_TYPES)[number];
  reps?: number;
  load?: number;
  rpe?: number;
  duration_s?: number;
};

export type GymLogPayload = {
  request_id: string;
  started_at: string;
  duration_s: number;
  unit: 'kg' | 'lb';
  routine_id?: string;
  exercises: Array<{ name: string; sets: GymLogSet[] }>;
};

export type GymLogResult = {
  workout_id: string;
  started_at: string;
  set_count: number;
  volume_kg: number;
  /// True when an earlier call with the same request_id logged this workout.
  repeated: boolean;
};

export interface GymLogDeps {
  /// Each throws a GymWriteError for a refusal its function raised.
  logWorkout: (token: string, payload: GymLogPayload) => Promise<GymLogResult>;
  undoWorkout: (token: string, workoutId: string) => Promise<{ workout_id: string; started_at: string } & Restorable>;
  /// Those of `workoutIds` this app logged and undoWorkout would take back now.
  undoableWorkouts: (token: string, workoutIds: string[]) => Promise<Set<string>>;
}

export function gymLogErrorText(err: unknown): string | null {
  if (!(err instanceof GymWriteError)) return null;
  return err.code === 'MCPV1' ? `The workout was not logged: ${err.message}` : err.message;
}

const WRITE = { readOnlyHint: false, idempotentHint: true, openWorldHint: false } as const;

/// Every exercise in order with its sets, for logging a workout and for asking
/// to edit one: private.mcp_gym_payload_sets checks both.
export const gymLogExercisesSchema = {
  type: 'array',
  minItems: 1,
  maxItems: GYM_LOG_MAX_EXERCISES,
  items: {
    type: 'object',
    properties: {
      name: {
        type: 'string',
        minLength: 1,
        maxLength: 120,
        description: 'The exercise alone, such as "Back squat". Use the name list_gym_workouts shows for it, so its records stay together.',
      },
      sets: {
        type: 'array',
        minItems: 1,
        maxItems: GYM_LOG_MAX_SETS,
        items: {
          type: 'object',
          properties: {
            set_type: { type: 'string', enum: [...SET_TYPES], description: 'Default working.' },
            reps: { type: 'integer', minimum: 1, maximum: 1000, description: 'Reps done. Needed unless duration_s is given.' },
            load: {
              type: 'number',
              minimum: 0,
              description: 'The weight used, in the workout\'s unit. Leave out for bodyweight.',
            },
            rpe: { type: 'number', minimum: 1, maximum: 10, description: 'Effort from 1 to 10, only if the runner gave it.' },
            duration_s: { type: 'integer', minimum: 1, maximum: 14400, description: 'Seconds, for a timed set such as a plank.' },
          },
          additionalProperties: false,
        },
      },
    },
    required: ['name', 'sets'],
    additionalProperties: false,
  },
} as const;

function refusal(text: string) {
  return { content: [{ type: 'text' as const, text }], isError: true };
}

async function answer<B extends Record<string, unknown>>(write: () => Promise<B>, text: (body: B) => string) {
  try {
    const body = await write();
    return { content: [{ type: 'text' as const, text: text(body) }], structuredContent: body };
  } catch (err) {
    const refused = gymLogErrorText(err);
    if (refused === null) throw err;
    return refusal(refused);
  }
}

export function registerGymLogTools(server: McpServer, deps: GymLogDeps, tokenOf: (authInfo: unknown) => string): void {
  server.registerTool(
    'log_gym_workout',
    {
      title: 'Log a gym workout',
      description:
        `Adds one finished gym workout to the runner's Threkir gym log: when it started, how long it took, and each exercise in order with the sets they did (reps, load, effort as RPE, or seconds for a timed set). Only log a workout the runner told you they did, with the figures they gave: ask for anything missing, never guess a load or a set, and leave out what they do not know. Call list_gym_workouts first so you do not log one that is already there. Before calling, show the runner what you will log (date and start time, length, every exercise with its sets, and the unit) and log it only after they say yes in this conversation. Put each load in its set's "load" field in the workout's "unit" ("kg" or "lb", the unit the runner uses; it is stored in kg); a load written into an exercise name is refused. Give every set its own entry: three sets of five is three entries. If they followed one of their own routines, send its routine_id from list_gym_routines. It is saved private, whole or not at all, and counts toward their gym totals, lift records and training load like a workout they log themselves. A workout that overlaps one already logged is refused: tell the runner, and do not change the time to get past it. Runs, rides and walks do not belong here, nor do yoga or pilates sessions followed in Threkir. Send a fresh request_id with every workout, so that retrying a call whose reply was lost returns the first workout instead of logging it twice; the same request_id with other content is refused. If something was logged wrong, undo_gym_workout removes it and you can log it again with a new request_id. Connected apps can log at most ${GYM_LOGS_A_DAY} gym workouts a day.`,
      inputSchema: strictInput<GymLogPayload>({
        type: 'object',
        properties: {
          request_id: REQUEST_ID_SCHEMA,
          started_at: {
            type: 'string',
            pattern: TIMESTAMP_WITH_OFFSET_PATTERN,
            description: 'When it started, as an ISO 8601 date and time with its offset, e.g. 2026-12-18T07:30:00-05:00.',
          },
          duration_s: {
            type: 'integer',
            minimum: 1,
            maximum: GYM_LOG_MAX_DURATION_S,
            description: 'Length of the whole workout in seconds, rests included.',
          },
          unit: { type: 'string', enum: ['kg', 'lb'], description: 'The unit every load in this workout is given in.' },
          routine_id: {
            type: 'string',
            pattern: UUID_PATTERN,
            description: 'The runner\'s own routine they followed, from list_gym_routines. Leave out when there was none.',
          },
          exercises: gymLogExercisesSchema,
        },
        required: ['request_id', 'started_at', 'duration_s', 'unit', 'exercises'],
        additionalProperties: false,
      }),
      annotations: { ...WRITE, destructiveHint: false },
    },
    async (args, ctx) => {
      if (!isTimestampWithOffset(args.started_at)) {
        return refusal('"started_at" must be an ISO 8601 date and time with its offset, e.g. 2026-12-18T07:30:00-05:00.');
      }
      return await answer(
        () => deps.logWorkout(tokenOf(ctx.http?.authInfo), args),
        (r) =>
          r.repeated
            ? `An earlier call with this request_id already logged workout ${r.workout_id}; nothing new was added.`
            : `Logged workout ${r.workout_id}: ${r.set_count} set(s), ${r.volume_kg} kg in total. Only the runner can see it.`,
      );
    },
  );

  server.registerTool(
    'undo_gym_workout',
    {
      title: 'Undo a gym workout this app logged',
      description:
        'Removes a gym workout that this same app logged with log_gym_workout, or a follow-along session it logged with log_session, when the runner says it was wrong or did not happen. Tell the runner which one (its date and exercises) and remove it only after they say yes in this conversation. Its sets leave their gym totals, lift records and training load. A workout the runner or another connected app logged, or one the runner has edited, shared or restored from Recently deleted since, cannot be removed here; they can delete it in Threkir. ' +
        RESTORE_NOTICE,
      inputSchema: strictInput<{ workout_id: string }>({
        type: 'object',
        properties: { workout_id: { type: 'string', pattern: UUID_PATTERN, description: 'From log_gym_workout or log_session, or from list_gym_workouts or list_workout_sessions where can_undo is true.' } },
        required: ['workout_id'],
        additionalProperties: false,
      }),
      annotations: { ...WRITE, destructiveHint: true },
    },
    async (args, ctx) => {
      if (!isUuid(args.workout_id)) return refusal('"workout_id" is not a workout id.');
      return await answer(
        () => deps.undoWorkout(tokenOf(ctx.http?.authInfo), args.workout_id),
        (r) => `Removed workout ${r.workout_id}, which started at ${r.started_at}. ${restoreText(r)}`,
      );
    },
  );
}
