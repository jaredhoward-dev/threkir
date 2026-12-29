/// Asking to change or delete a gym routine the runner made (issue #1684
/// P4.5c, decisions § 3282). Each tool stores a request, and only the runner's
/// own answer applies it: in Threkir, or on Threkir's own question in the chat
/// (change_question.ts), where a yes applies it within the same call. So both
/// carry `destructiveHint: true` and one description true with the question on
/// or off (decisions § 3568). Each is one SECURITY
/// DEFINER function behind the `mcp_own_data_write` flag (migration
/// 20280603100000), which checks the session, the consent page, the runner's
/// level for the app, ownership and every value, and refuses a routine other
/// people see: one shared in the public library, a club's, or one a club class
/// follows.

import type { McpServer } from 'npm:@modelcontextprotocol/server@2.6.0';
import { askOrWait, type ChatQuestion, type QuestionTool } from './change_question.ts';
import { ANSWERED_BY_THE_RUNNER } from './food_entry_requests.ts';
import { type GymRoutineExercise, GymWriteError, ROUTINE_EXERCISES_SCHEMA } from './gym_tools.ts';
import { type AskedChange, askedText, OWN_CHANGES_WAITING, OWN_DELETES_A_DAY, OWN_EDITS_A_DAY, WHERE_TO_ANSWER } from './own_data_tools.ts';
import { isUuid, UUID_PATTERN } from './sessions.ts';
import { strictInput } from './strict_input.ts';
import { REQUEST_ID_PATTERN } from './training_writes.ts';

export type GymRoutineEditPayload = {
  request_id: string;
  routine_id: string;
  title?: string;
  notes?: string | null;
  unit?: 'kg' | 'lb';
  exercises?: GymRoutineExercise[];
};

export interface RoutineEditDeps {
  /// Each throws a GymWriteError for a refusal its function raised.
  requestRoutineEdit: (token: string, payload: GymRoutineEditPayload) => Promise<AskedChange>;
  requestRoutineDelete: (token: string, routineId: string, requestId: string) => Promise<AskedChange>;
}

export function routineEditErrorText(err: unknown): string | null {
  if (!(err instanceof GymWriteError)) return null;
  return `Nothing was changed and nothing was asked: ${err.message}`;
}

const ASKS = { readOnlyHint: false, destructiveHint: true, idempotentHint: true, openWorldHint: false } as const;
const REQUEST_ID = {
  type: 'string',
  pattern: REQUEST_ID_PATTERN,
  description:
    'A new UUID you make up for this one request. Send the same request_id again only to retry the same call (after a timeout or a lost reply): a repeat answers how the first one stands and asks nothing new.',
} as const;
const ROUTINE_ID = { type: 'string', pattern: UUID_PATTERN, description: 'routine_id from list_gym_routines.' } as const;

const HOW_IT_WORKS =
  `${ANSWERED_BY_THE_RUNNER} Threkir stores the request, and the runner answers it ${WHERE_TO_ANSWER}. Where the app they are using can show it, Threkir may also put its own question to the runner in this chat while you call this, and their yes on it applies the request at once, within this call. A yes the runner types to you does not count, and you cannot answer Threkir's question for them. So read the reply: say it is done only when the reply says it is; otherwise say that it is waiting for them there, for 24 hours. A new request about the same routine replaces your earlier one still waiting. At most ${OWN_CHANGES_WAITING} requests can wait at a time. A routine shared in the public library, a club's routine and one a club class follows are refused, because other people see them: the runner changes those in Threkir. Workouts already logged from the routine keep their sets.`;

function refusal(text: string) {
  return { content: [{ type: 'text' as const, text }], isError: true };
}

async function ask(question: ChatQuestion | undefined, ctx: unknown, token: string, tool: QuestionTool, request: () => Promise<AskedChange>) {
  try {
    return await askOrWait(question, ctx, token, tool, request, (body) => ({
      content: [{ type: 'text' as const, text: askedText(body) }],
      structuredContent: body,
    }));
  } catch (err) {
    const refused = routineEditErrorText(err);
    if (refused === null) throw err;
    return refusal(refused);
  }
}

export function registerRoutineEditTools(
  server: McpServer,
  deps: RoutineEditDeps,
  tokenOf: (authInfo: unknown) => string,
  question?: ChatQuestion,
): void {
  server.registerTool(
    'request_gym_routine_edit',
    {
      title: 'Ask the runner to approve an edit to a gym routine',
      description:
        `Asks the runner to approve a change to one of their own gym routines: its title, notes or exercises. Use it when the runner wants a routine changed, and read it with list_gym_routines first. Send only what should change; a field you leave out stays as it is. "exercises" replaces every exercise and set, so send the whole routine as it should be, in order, with "unit" for its loads, and not only the exercise that changes. Put each load in its set's "load" field or as "percent_1rm", never in a name, title or note. An exercise that keeps its place and name keeps its progression rule, and its superset when no exercise moved; tell the runner that moving, adding or removing exercises takes supersets apart. When list_gym_routines withheld the title or notes, tell the runner you cannot see what you would replace. Sharing, the club and anything else cannot be changed here. ${HOW_IT_WORKS} Connected apps can ask for at most ${OWN_EDITS_A_DAY} edits a day.`,
      inputSchema: strictInput<GymRoutineEditPayload>({
        type: 'object',
        properties: {
          request_id: REQUEST_ID,
          routine_id: ROUTINE_ID,
          title: { type: 'string', minLength: 1, maxLength: 120, description: 'The new title. Heart rate is refused.' },
          notes: { type: ['string', 'null'], maxLength: 1000, description: 'The new notes, whole; null clears them. Heart rate is refused.' },
          unit: { type: 'string', enum: ['kg', 'lb'], description: 'The unit every load in "exercises" is given in. Needed with "exercises".' },
          exercises: ROUTINE_EXERCISES_SCHEMA,
        },
        required: ['request_id', 'routine_id'],
        additionalProperties: false,
      }),
      annotations: ASKS,
    },
    async (args, ctx) => {
      if (!isUuid(args.routine_id)) return refusal('"routine_id" is not a routine id.');
      if (args.title === undefined && !('notes' in args) && args.exercises === undefined) {
        return refusal('Nothing was asked: give at least one of title, notes and exercises.');
      }
      if ((args.exercises === undefined) !== (args.unit === undefined)) {
        return refusal('Nothing was asked: "unit" and "exercises" go together.');
      }
      const token = tokenOf(ctx.http?.authInfo);
      return await ask(question, ctx, token, 'request_gym_routine_edit', () => deps.requestRoutineEdit(token, args));
    },
  );

  server.registerTool(
    'request_gym_routine_delete',
    {
      title: 'Ask the runner to approve deleting a gym routine',
      description:
        `Asks the runner to approve deleting one of their own gym routines, with its exercises. Use it only when the runner says they want that routine gone, and tell them which one you are asking about (its title). To change a routine, use request_gym_routine_edit instead. ${HOW_IT_WORKS} Once approved, the routine goes to Recently deleted, where the runner can restore it for 28 days; if Recently deleted is not on for them, the request is refused and they can delete the routine in Threkir. Connected apps can ask for at most ${OWN_DELETES_A_DAY} deletes a day.`,
      inputSchema: strictInput<{ request_id: string; routine_id: string }>({
        type: 'object',
        properties: { request_id: REQUEST_ID, routine_id: ROUTINE_ID },
        required: ['request_id', 'routine_id'],
        additionalProperties: false,
      }),
      annotations: ASKS,
    },
    async (args, ctx) => {
      if (!isUuid(args.routine_id)) return refusal('"routine_id" is not a routine id.');
      const token = tokenOf(ctx.http?.authInfo);
      return await ask(question, ctx, token, 'request_gym_routine_delete', () => deps.requestRoutineDelete(token, args.routine_id, args.request_id));
    },
  );
}
