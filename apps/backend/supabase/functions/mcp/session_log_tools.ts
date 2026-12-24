/// The connector's follow-along session log (issue #1684 P4.6, decisions
/// § 3273): log_session, one SECURITY DEFINER function (migration
/// 20280604100000) behind the gym log's `mcp_gym_log_write` flag, because a
/// finished session is a gym workout. The function checks the session, the
/// flag, the plan's owner and every count, and works out adherence; this file
/// shapes what goes in and words what comes back. undo_gym_workout takes a
/// logged session back.

import type { McpServer } from 'npm:@modelcontextprotocol/server@2.5.0';
import { GYM_LOG_MAX_DURATION_S, GYM_LOGS_A_DAY } from './gym_log_tools.ts';
import { GymWriteError } from './gym_tools.ts';
import { type Adherence, isUuid, MAX_ITEM_REPEATS, PLAN_MAX_ITEMS, UUID_PATTERN } from './sessions.ts';
import { strictInput } from './strict_input.ts';
import { isTimestampWithOffset, REQUEST_ID_SCHEMA, TIMESTAMP_WITH_OFFSET_PATTERN } from './training_writes.ts';

/// The most steps one item can make: 10 block rounds, its repeats, two sides.
export const SESSION_LOG_MAX_ITEM_STEPS = 10 * MAX_ITEM_REPEATS * 2;

export type SessionLogStep = { item_id: string; completed: number; skipped?: number };

export type SessionLogPayload = {
  request_id: string;
  plan_id: string;
  started_at: string;
  duration_s: number;
  steps: SessionLogStep[];
};

export type SessionLogResult = {
  workout_id: string;
  started_at: string;
  adherence: Adherence;
  completed_steps: number;
  /// null for a repeat: the plan may have changed since the session was logged.
  total_steps: number | null;
  set_count: number;
  /// True when an earlier call with the same request_id logged this session.
  repeated: boolean;
};

export interface SessionLogDeps {
  /// Throws a GymWriteError for a refusal the function raised.
  logSession: (token: string, payload: SessionLogPayload) => Promise<SessionLogResult>;
}

export function sessionLogErrorText(err: unknown): string | null {
  if (!(err instanceof GymWriteError)) return null;
  return err.code === 'MCPV1' ? `The session was not logged: ${err.message}` : err.message;
}

function refusal(text: string) {
  return { content: [{ type: 'text' as const, text }], isError: true };
}

export function registerSessionLogTools(server: McpServer, deps: SessionLogDeps, tokenOf: (authInfo: unknown) => string): void {
  server.registerTool(
    'log_session',
    {
      title: 'Log a finished follow-along session',
      description:
        `Adds one finished follow-along session (a yoga, pilates, mobility or circuit routine the runner did from one of their own session plans) to their Threkir history, where it shows like a session followed in the app. Only log a session the runner told you they did: ask when it started, how long it took and what they skipped, and never guess. Call get_session_plan first for the plan's item_id values and list_workout_sessions so you do not log one that is already there. "steps" has one entry for each item of the plan the runner reached: "completed" is how many of that item's steps they did and "skipped" how many they passed over. An item makes one step for every round of its block, every repeat and each side, so a per-side hold with repeats 3 in a block of 2 rounds is 12 steps. Leave an item out only if the runner stopped before reaching it; a rest is never listed. Threkir works out from the counts whether the session reads as completed (at least 80 % of the plan's steps done) or partial, the same way the app does, and the reply says which. Before calling, show the runner what you will log (the plan, date and start time, length, and anything skipped) and log it only after they say yes in this conversation. It is saved private, whole or not at all. A session that overlaps a workout or session already logged is refused: tell the runner, and do not change the time to get past it. Send a fresh request_id with every session, so that retrying a call whose reply was lost returns the first one instead of logging it twice. If something was logged wrong, undo_gym_workout removes it (pass the workout_id from the reply) and you can log it again with a new request_id. Sessions followed on a club's plan are logged in Threkir. Connected apps can log at most ${GYM_LOGS_A_DAY} gym workouts and sessions a day.`,
      inputSchema: strictInput<SessionLogPayload>({
        type: 'object',
        properties: {
          request_id: REQUEST_ID_SCHEMA,
          plan_id: { type: 'string', pattern: UUID_PATTERN, description: 'The runner\'s own plan they followed, from list_session_plans.' },
          started_at: {
            type: 'string',
            pattern: TIMESTAMP_WITH_OFFSET_PATTERN,
            description: 'When it started, as an ISO 8601 date and time with its offset, e.g. 2026-12-18T07:30:00-05:00.',
          },
          duration_s: {
            type: 'integer',
            minimum: 1,
            maximum: GYM_LOG_MAX_DURATION_S,
            description: 'Length of the whole session in seconds, rests included.',
          },
          steps: {
            type: 'array',
            minItems: 1,
            maxItems: PLAN_MAX_ITEMS,
            items: {
              type: 'object',
              properties: {
                item_id: { type: 'string', pattern: UUID_PATTERN, description: 'The item_id get_session_plan returned. Each item once.' },
                completed: {
                  type: 'integer',
                  minimum: 0,
                  maximum: SESSION_LOG_MAX_ITEM_STEPS,
                  description: 'How many of the item\'s steps the runner did.',
                },
                skipped: {
                  type: 'integer',
                  minimum: 0,
                  maximum: SESSION_LOG_MAX_ITEM_STEPS,
                  description: 'How many of the item\'s steps the runner reached and passed over. Default 0.',
                },
              },
              required: ['item_id', 'completed'],
              additionalProperties: false,
            },
          },
        },
        required: ['request_id', 'plan_id', 'started_at', 'duration_s', 'steps'],
        additionalProperties: false,
      }),
      annotations: { readOnlyHint: false, idempotentHint: true, openWorldHint: false, destructiveHint: false },
    },
    async (args, ctx) => {
      if (!isUuid(args.plan_id)) return refusal('"plan_id" is not a plan id.');
      if (!isTimestampWithOffset(args.started_at)) {
        return refusal('"started_at" must be an ISO 8601 date and time with its offset, e.g. 2026-12-18T07:30:00-05:00.');
      }
      try {
        const r = await deps.logSession(tokenOf(ctx.http?.authInfo), args);
        const text = r.repeated
          ? `An earlier call with this request_id already logged session ${r.workout_id}; nothing new was added.`
          : `Logged session ${r.workout_id}: ${r.completed_steps} of ${r.total_steps} step(s) done, which Threkir reads as ${r.adherence}. Only the runner can see it.`;
        return { content: [{ type: 'text' as const, text }], structuredContent: r };
      } catch (err) {
        const refused = sessionLogErrorText(err);
        if (refused === null) throw err;
        return refusal(refused);
      }
    },
  );
}
