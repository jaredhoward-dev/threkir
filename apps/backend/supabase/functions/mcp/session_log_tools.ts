/// The connector's follow-along session log (issue #1684 P4.6, decisions
/// § 3283): log_session, one SECURITY DEFINER function (migration
/// 20280604100000) behind the gym log's `mcp_gym_log_write` flag, because a
/// finished session is a gym workout. The function checks the session, the
/// flag, the plan's owner and every count, and works out adherence; this file
/// shapes what goes in and words what comes back. undo_gym_workout takes a
/// logged session back.
///
/// request_session_edit and request_session_delete ask the runner to approve a
/// change to any finished session of theirs, through the gym workout's own
/// request functions (migration 20280604100100) behind `mcp_own_data_write`.
/// The runner answers in Threkir, or on Threkir's own question in the chat
/// (change_question.ts), where a yes applies the request within the same call,
/// so both carry `destructiveHint: true` and one description true with the
/// question on or off (decisions § 3568).

import type { McpServer } from 'npm:@modelcontextprotocol/server@2.6.0';
import { askOrWait, type ChatQuestion, type QuestionTool } from './change_question.ts';
import { ANSWERED_BY_THE_RUNNER } from './food_entry_requests.ts';
import { GYM_LOG_MAX_DURATION_S, GYM_LOGS_A_DAY } from './gym_log_tools.ts';
import { GymWriteError } from './gym_tools.ts';
import {
  type AskedChange,
  askedText,
  OWN_CHANGES_WAITING,
  OWN_DELETES_A_DAY,
  OWN_EDITS_A_DAY,
  type OwnDataDeps,
  ownDataErrorText,
  WHERE_TO_ANSWER,
} from './own_data_tools.ts';
import { type Adherence, isUuid, MAX_ITEM_REPEATS, PLAN_MAX_ITEMS, UUID_PATTERN } from './sessions.ts';
import { strictInput } from './strict_input.ts';
import { isTimestampWithOffset, REQUEST_ID_PATTERN, REQUEST_ID_SCHEMA, TIMESTAMP_WITH_OFFSET_PATTERN } from './training_writes.ts';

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

export type SessionEditRequest = {
  request_id: string;
  workout_id: string;
  title?: string | null;
  notes?: string | null;
  started_at?: string;
  duration_s?: number;
};

export type SessionChangeDeps = Pick<OwnDataDeps, 'requestWorkoutEdit' | 'requestWorkoutDelete'>;

const ASKS = { readOnlyHint: false, destructiveHint: true, idempotentHint: true, openWorldHint: false } as const;
const ASK_REQUEST_ID = {
  type: 'string',
  pattern: REQUEST_ID_PATTERN,
  description:
    'A new UUID you make up for this one request. Send the same request_id again only to retry the same call (after a timeout or a lost reply): a repeat answers how the first one stands and asks nothing new.',
} as const;
const SESSION_ID = { type: 'string', pattern: UUID_PATTERN, description: 'workout_id from list_workout_sessions.' } as const;
const HOW_IT_WORKS =
  `${ANSWERED_BY_THE_RUNNER} Threkir stores the request, and the runner answers it ${WHERE_TO_ANSWER}. Where the app they are using can show it, Threkir may also put its own question to the runner in this chat while you call this, and their yes on it applies the request at once, within this call. A yes the runner types to you does not count, and you cannot answer Threkir's question for them. So read the reply: say it is done only when the reply says it is; otherwise say that it is waiting for them there, for 24 hours. If the session changes before they answer, the request is closed and nothing is overwritten. A new request about the same session replaces your earlier one still waiting. At most ${OWN_CHANGES_WAITING} requests can wait at a time. A session you logged yourself by mistake is taken back with undo_gym_workout, if that tool is offered.`;

async function ask(question: ChatQuestion | undefined, ctx: unknown, token: string, tool: QuestionTool, request: () => Promise<AskedChange>) {
  try {
    return await askOrWait(question, ctx, token, tool, request, (body) => ({
      content: [{ type: 'text' as const, text: askedText(body) }],
      structuredContent: body,
    }));
  } catch (err) {
    const refused = ownDataErrorText(err);
    if (refused === null) throw err;
    return refusal(refused);
  }
}

export function registerSessionChangeTools(
  server: McpServer,
  deps: SessionChangeDeps,
  tokenOf: (authInfo: unknown) => string,
  question?: ChatQuestion,
): void {
  server.registerTool(
    'request_session_edit',
    {
      title: 'Ask the runner to approve an edit to a finished session',
      description:
        `Asks the runner to approve a correction to one finished follow-along session in their history: its title, notes, start or length. Use it when the runner says one of those is wrong, and read the session with list_workout_sessions first. Send only what should change; a field you leave out stays as it is. The steps of a session, what was skipped and how it reads (completed or partial) come from its plan and cannot be changed: if those are wrong, the runner can delete the session and it can be logged again. ${HOW_IT_WORKS} Connected apps can ask for at most ${OWN_EDITS_A_DAY} edits a day.`,
      inputSchema: strictInput<SessionEditRequest>({
        type: 'object',
        properties: {
          request_id: ASK_REQUEST_ID,
          workout_id: SESSION_ID,
          title: { type: ['string', 'null'], maxLength: 120, description: 'The new title; null clears it. Heart rate is refused.' },
          notes: { type: ['string', 'null'], maxLength: 1000, description: 'The new notes, whole; null clears them. Heart rate is refused.' },
          started_at: {
            type: 'string',
            pattern: TIMESTAMP_WITH_OFFSET_PATTERN,
            description: 'When it started, as an ISO 8601 date and time with its offset, e.g. 2026-12-18T07:30:00-05:00.',
          },
          duration_s: { type: 'integer', minimum: 1, maximum: GYM_LOG_MAX_DURATION_S, description: 'Length of the whole session in seconds, rests included.' },
        },
        required: ['request_id', 'workout_id'],
        additionalProperties: false,
      }),
      annotations: ASKS,
    },
    async (args, ctx) => {
      if (!isUuid(args.workout_id)) return refusal('"workout_id" is not a session id.');
      if (args.started_at !== undefined && !isTimestampWithOffset(args.started_at)) {
        return refusal('"started_at" must be an ISO 8601 date and time with its offset, e.g. 2026-12-18T07:30:00-05:00.');
      }
      const token = tokenOf(ctx.http?.authInfo);
      return await ask(question, ctx, token, 'request_session_edit', () => deps.requestWorkoutEdit(token, args));
    },
  );

  server.registerTool(
    'request_session_delete',
    {
      title: 'Ask the runner to approve deleting a finished session',
      description:
        `Asks the runner to approve deleting one finished follow-along session from their history. Use it only when the runner says they want that session gone, and tell them which one you are asking about (its plan and date). Its plan is not touched. ${HOW_IT_WORKS} Once approved, the session goes to Recently deleted, where the runner can restore it for 28 days; if Recently deleted is not on for them, the request is refused and they can delete the session in Threkir. Connected apps can ask for at most ${OWN_DELETES_A_DAY} deletes a day.`,
      inputSchema: strictInput<{ request_id: string; workout_id: string }>({
        type: 'object',
        properties: { request_id: ASK_REQUEST_ID, workout_id: SESSION_ID },
        required: ['request_id', 'workout_id'],
        additionalProperties: false,
      }),
      annotations: ASKS,
    },
    async (args, ctx) => {
      if (!isUuid(args.workout_id)) return refusal('"workout_id" is not a session id.');
      const token = tokenOf(ctx.http?.authInfo);
      return await ask(question, ctx, token, 'request_session_delete', () => deps.requestWorkoutDelete(token, args.workout_id, args.request_id));
    },
  );
}
