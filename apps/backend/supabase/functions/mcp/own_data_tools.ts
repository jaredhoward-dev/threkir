/// Asking to change what the runner entered (issue #1684 P3.3, P4.4; decisions
/// § 3221). request_gym_workout_edit and request_gym_workout_delete store a
/// request and change nothing; only the runner's own answer in Threkir applies
/// one, and no argument here can stand in for it. Each tool is one SECURITY
/// DEFINER function behind the `mcp_own_data_write` flag (migration
/// 20280430100000), which checks the session, the consent page, the runner's
/// level for the app, ownership and every value.

import type { McpServer } from 'npm:@modelcontextprotocol/server@2.5.0';
import { GYM_LOG_MAX_DURATION_S, type GymLogPayload, gymLogExercisesSchema } from './gym_log_tools.ts';
import { GymWriteError } from './gym_tools.ts';
import { isUuid, UUID_PATTERN } from './sessions.ts';
import { strictInput } from './strict_input.ts';
import { isTimestampWithOffset, REQUEST_ID_PATTERN, TIMESTAMP_WITH_OFFSET_PATTERN } from './training_writes.ts';

export const OWN_EDITS_A_DAY = 50;
export const OWN_DELETES_A_DAY = 20;
export const OWN_CHANGES_WAITING = 5;

export type GymWorkoutEditPayload = {
  request_id: string;
  workout_id: string;
  title?: string | null;
  notes?: string | null;
  started_at?: string;
  duration_s?: number;
  unit?: 'kg' | 'lb';
  exercises?: GymLogPayload['exercises'];
};

export type WaitingChange = {
  change_id: string;
  workout_id: string;
  /// When the workout started, as it is now. Null once the request is closed.
  started_at: string | null;
  action: 'edit' | 'delete';
  /// The fields an edit would change, never what they hold; null for a delete.
  fields: string[] | null;
  status: 'waiting' | 'expired' | 'applied' | 'refused' | 'stale' | 'undone';
  expires_at: string;
};
export type AskedChange = WaitingChange & {
  /// True when an earlier call with the same request_id asked for this.
  repeated: boolean;
};

export interface OwnDataDeps {
  /// Each throws a GymWriteError for a refusal its function raised.
  requestWorkoutEdit: (token: string, payload: GymWorkoutEditPayload) => Promise<AskedChange>;
  requestWorkoutDelete: (token: string, workoutId: string, requestId: string) => Promise<AskedChange>;
  waitingChanges: (token: string) => Promise<WaitingChange[]>;
}

export const WHERE_TO_ANSWER = 'in Threkir, under Waiting for you';

export function ownDataErrorText(err: unknown): string | null {
  if (!(err instanceof GymWriteError)) return null;
  return `Nothing was changed and nothing was asked: ${err.message}`;
}

export function askedText(r: AskedChange): string {
  const what = r.action === 'edit' ? 'this edit' : 'this delete';
  switch (r.status) {
    case 'waiting':
      return `Nothing has changed yet. Threkir is asking the runner about ${what}: they approve or refuse it ${WHERE_TO_ANSWER}, until ${r.expires_at}. A yes in this chat does not do it. Tell them that.`;
    case 'applied':
      return `The runner already approved ${what} in Threkir, and it is done.`;
    case 'expired':
      return `Nothing was changed: the runner did not answer ${what} in time. Ask again with a new request_id only if they still want it.`;
    case 'refused':
      return `Nothing was changed: the runner refused ${what} in Threkir. Do not ask again unless they tell you to.`;
    case 'stale':
      return `Nothing was changed: the workout had changed by the time the runner answered ${what}. Read it again and ask with a new request_id if they still want it.`;
    case 'undone':
      return `The runner approved ${what} in Threkir and then undid it.`;
  }
}

const ASKS = { readOnlyHint: false, destructiveHint: false, idempotentHint: true, openWorldHint: false } as const;
const REQUEST_ID = {
  type: 'string',
  pattern: REQUEST_ID_PATTERN,
  description:
    'A new UUID you make up for this one request. Send the same request_id again only to retry the same call (after a timeout or a lost reply): a repeat answers how the first one stands and asks nothing new.',
} as const;
const WORKOUT_ID = { type: 'string', pattern: UUID_PATTERN, description: 'workout_id from list_gym_workouts.' } as const;

const HOW_IT_WORKS =
  `This only asks. Nothing changes when you call it: Threkir shows the runner the request, and only their own answer ${WHERE_TO_ANSWER}, applies it. A yes in this chat does not count, so never say it is done: say that it is waiting for them there, for 24 hours. A new request about the same workout replaces your earlier one still waiting. At most ${OWN_CHANGES_WAITING} requests can wait at a time. A workout you logged yourself by mistake is taken back with undo_gym_workout, if that tool is offered. A follow-along session cannot be changed here.`;

function refusal(text: string) {
  return { content: [{ type: 'text' as const, text }], isError: true };
}

async function ask(request: () => Promise<AskedChange>) {
  try {
    const body = await request();
    return { content: [{ type: 'text' as const, text: askedText(body) }], structuredContent: body };
  } catch (err) {
    const refused = ownDataErrorText(err);
    if (refused === null) throw err;
    return refusal(refused);
  }
}

export function registerOwnDataTools(server: McpServer, deps: OwnDataDeps, tokenOf: (authInfo: unknown) => string): void {
  server.registerTool(
    'request_gym_workout_edit',
    {
      title: 'Ask the runner to approve an edit to a gym workout',
      description:
        `Asks the runner to approve a correction to one gym workout in their log: its title, notes, start, length or sets. Use it when the runner says something in it is wrong, and read the workout with list_gym_workouts first. Send only what should change; a field you leave out stays as it is. "exercises" replaces every set, so send the whole workout as it should be, with "unit" for its loads, and not only the set that was wrong. When list_gym_workouts withheld the title or notes, tell the runner you cannot see what you would replace. Visibility, routine links and anything else cannot be changed here. ${HOW_IT_WORKS} Connected apps can ask for at most ${OWN_EDITS_A_DAY} edits a day.`,
      inputSchema: strictInput<GymWorkoutEditPayload>({
        type: 'object',
        properties: {
          request_id: REQUEST_ID,
          workout_id: WORKOUT_ID,
          title: { type: ['string', 'null'], maxLength: 120, description: 'The new title; null clears it. Heart rate is refused.' },
          notes: { type: ['string', 'null'], maxLength: 1000, description: 'The new notes, whole; null clears them. Heart rate is refused.' },
          started_at: {
            type: 'string',
            pattern: TIMESTAMP_WITH_OFFSET_PATTERN,
            description: 'When it started, as an ISO 8601 date and time with its offset, e.g. 2026-12-18T07:30:00-05:00.',
          },
          duration_s: { type: 'integer', minimum: 1, maximum: GYM_LOG_MAX_DURATION_S, description: 'Length of the whole workout in seconds, rests included.' },
          unit: { type: 'string', enum: ['kg', 'lb'], description: 'The unit every load in "exercises" is given in. Needed with "exercises".' },
          exercises: gymLogExercisesSchema,
        },
        required: ['request_id', 'workout_id'],
        additionalProperties: false,
      }),
      annotations: ASKS,
    },
    async (args, ctx) => {
      if (!isUuid(args.workout_id)) return refusal('"workout_id" is not a workout id.');
      if (args.started_at !== undefined && !isTimestampWithOffset(args.started_at)) {
        return refusal('"started_at" must be an ISO 8601 date and time with its offset, e.g. 2026-12-18T07:30:00-05:00.');
      }
      return await ask(() => deps.requestWorkoutEdit(tokenOf(ctx.http?.authInfo), args));
    },
  );

  server.registerTool(
    'request_gym_workout_delete',
    {
      title: 'Ask the runner to approve deleting a gym workout',
      description:
        `Asks the runner to approve deleting one gym workout, with its sets, from their log. Use it only when the runner says they want that workout gone, and tell them which one you are asking about (its date and exercises). To correct a workout, use request_gym_workout_edit instead. ${HOW_IT_WORKS} Once approved, the workout goes to Recently deleted, where the runner can restore it for 28 days; if Recently deleted is not on for them, the request is refused and they can delete the workout in Threkir. Connected apps can ask for at most ${OWN_DELETES_A_DAY} deletes a day.`,
      inputSchema: strictInput<{ request_id: string; workout_id: string }>({
        type: 'object',
        properties: { request_id: REQUEST_ID, workout_id: WORKOUT_ID },
        required: ['request_id', 'workout_id'],
        additionalProperties: false,
      }),
      annotations: ASKS,
    },
    async (args, ctx) => {
      if (!isUuid(args.workout_id)) return refusal('"workout_id" is not a workout id.');
      return await ask(() => deps.requestWorkoutDelete(tokenOf(ctx.http?.authInfo), args.workout_id, args.request_id));
    },
  );

  server.registerTool(
    'list_waiting_changes',
    {
      title: 'List changes waiting for the runner',
      description:
        `Lists the edits and deletes you asked for that the runner has not answered yet, so you can remind them. They answer ${WHERE_TO_ANSWER}; you cannot answer for them. One that is no longer listed was approved, refused or not answered within 24 hours: read the workout again to see which, and do not assume it was approved. It shows which fields would change, not their values, and only your own requests, not another app's.`,
      inputSchema: strictInput<Record<string, never>>({ type: 'object', properties: {}, additionalProperties: false }),
      annotations: { readOnlyHint: true, destructiveHint: false, idempotentHint: true, openWorldHint: false },
    },
    async (_args, ctx) => {
      try {
        const waiting = await deps.waitingChanges(tokenOf(ctx.http?.authInfo));
        const text = waiting.length === 0
          ? 'You have nothing waiting for the runner.'
          : `${waiting.length} change(s) you asked for are waiting for the runner ${WHERE_TO_ANSWER}. Nothing in them has been changed yet.`;
        return { content: [{ type: 'text' as const, text }], structuredContent: { waiting } };
      } catch (err) {
        if (!(err instanceof GymWriteError)) throw err;
        return refusal(err.message);
      }
    },
  );
}
