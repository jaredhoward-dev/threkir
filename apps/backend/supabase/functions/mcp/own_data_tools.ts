/// Asking to change what the runner entered (issue #1684 P3.3, P4.4, P5.6, P5.7;
/// decisions §§ 3221, 3235, 3562): a gym workout, a day's water total, a saved meal or
/// a recipe. Each request_ tool stores a request, and only the runner's own
/// answer applies it: in Threkir, or on Threkir's own question in the chat
/// (change_question.ts), where a yes applies it within the same call. So each
/// carries `destructiveHint: true` and one description true with the question
/// on or off (decisions § 3568); no argument here can stand in for the answer.
/// Each is one SECURITY DEFINER function behind the `mcp_own_data_write`
/// flag (migrations 20280430100000, 20280507100000 and 20280728100000), which checks the session, the consent page, the runner's
/// level for the app, ownership and every value.

import type { McpServer } from 'npm:@modelcontextprotocol/server@2.6.0';
// First, and re-exported below: change_question.ts and food_entry_requests.ts
// read these while they load, and both are imported here.
import { OWN_CHANGES_WAITING, OWN_DELETES_A_DAY, OWN_EDITS_A_DAY, WHERE_TO_ANSWER } from './own_data_limits.ts';
import { askOrWait, type ChatQuestion, type QuestionTool } from './change_question.ts';
import { ANSWERED_BY_THE_RUNNER } from './food_entry_requests.ts';
import { GYM_LOG_MAX_DURATION_S, type GymLogPayload, gymLogExercisesSchema } from './gym_log_tools.ts';
import { GymWriteError } from './gym_tools.ts';
import { MEAL_SLOTS, type MealSlot } from './nutrition.ts';
import { DATE_PATTERN, isUuid, UUID_PATTERN } from './sessions.ts';
import { strictInput } from './strict_input.ts';
import { isTimestampWithOffset, REQUEST_ID_PATTERN, TIMESTAMP_WITH_OFFSET_PATTERN } from './training_writes.ts';
import { amountSchema, WATER_UNIT, type WaterUnit } from './water_tools.ts';

export { OWN_CHANGES_WAITING, OWN_DELETES_A_DAY, OWN_EDITS_A_DAY, WHERE_TO_ANSWER };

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

export type WaterTotalRequest = { request_id: string; date: string; amount: number; unit: WaterUnit };

type SavedMealFoodEdit = {
  food_id?: string;
  item_name?: string;
  meal_slot?: MealSlot | null;
  quantity?: number;
  calories?: number | null;
  protein_g?: number | null;
  carbs_g?: number | null;
  fat_g?: number | null;
};
export type SavedMealEditPayload = {
  request_id: string;
  saved_meal_id: string;
  name?: string;
  meal_slot?: MealSlot | null;
  servings?: number;
  foods?: SavedMealFoodEdit[];
};

export type WaitingChange = {
  change_id: string;
  kind: 'gym_workout' | 'water_day' | 'saved_meal' | 'recipe' | 'run' | 'setting' | 'gym_routine' | 'food' | 'training_plan';
  /// A workout's. When it started, as it is now; null once the request is closed.
  workout_id?: string;
  started_at?: string | null;
  /// A day of water's; null once the request is closed.
  date?: string | null;
  /// A saved meal's or a recipe's.
  saved_meal_id?: string;
  /// A run's, with started_at.
  run_id?: string;
  /// A display setting's name (settings_tools.ts).
  setting?: string;
  /// A gym routine's.
  routine_id?: string;
  /// A food log entry's, with started_at.
  entry_id?: string;
  /// A training plan's (plan_end_tools.ts), and how it would end; null once the
  /// request is closed.
  plan_id?: string;
  end_as?: 'completed' | 'abandoned' | null;
  action: 'edit' | 'delete' | 'end';
  /// The fields an edit would change, never what they hold; null otherwise.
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
  requestWaterTotal: (token: string, payload: WaterTotalRequest) => Promise<AskedChange>;
  requestSavedMealEdit: (token: string, payload: SavedMealEditPayload) => Promise<AskedChange>;
  requestSavedMealDelete: (token: string, savedMealId: string, requestId: string) => Promise<AskedChange>;
  waitingChanges: (token: string) => Promise<WaitingChange[]>;
}

export function ownDataErrorText(err: unknown): string | null {
  if (!(err instanceof GymWriteError)) return null;
  return `Nothing was changed and nothing was asked: ${err.message}`;
}

/// What each kind is called, and why one can no longer be made.
const KINDS: Record<WaitingChange['kind'], { what: string; stale: string }> = {
  gym_workout: { what: 'the workout', stale: 'the workout, or another one at that time, had changed' },
  water_day: { what: "that day's water", stale: "that day's water had changed" },
  saved_meal: { what: 'the saved meal', stale: 'the saved meal had changed' },
  recipe: { what: 'the recipe', stale: 'the recipe had changed' },
  run: { what: 'the run', stale: 'the run had changed, on the runner\'s phone for instance,' },
  setting: { what: 'the setting', stale: 'the runner had changed that setting themselves' },
  gym_routine: { what: 'the routine', stale: 'the routine had changed, or been shared,' },
  food: { what: 'the food log entry', stale: 'the entry had changed' },
  training_plan: { what: 'the plan', stale: 'the plan had been paused, resumed, renamed, moved or ended' },
};

export function askedText(r: AskedChange): string {
  const what = r.action === 'edit' ? `this change to ${KINDS[r.kind].what}` : r.action === 'end' ? 'ending the plan' : 'this delete';
  switch (r.status) {
    case 'waiting':
      return `Nothing has changed yet. Threkir is asking the runner about ${what}: they approve or refuse it ${WHERE_TO_ANSWER}, until ${r.expires_at}. A yes in this chat does not do it. Tell them that.`;
    case 'applied':
      return r.action === 'end'
        ? 'The runner approved ending the plan, and it has ended. This cannot be undone; the runner can start it again as a new copy in Threkir.'
        : `The runner approved ${what}, and it is done.`;
    case 'expired':
      return `Nothing was changed: the runner did not answer ${what} in time. Ask again with a new request_id only if they still want it.`;
    case 'refused':
      return `Nothing was changed: the runner refused ${what} in Threkir, or stopped this app from editing while it waited. Do not ask again unless they tell you to.`;
    case 'stale':
      return `Nothing was changed: ${KINDS[r.kind].stale} by the time the runner answered. Read it again and ask with a new request_id if they still want it.`;
    case 'undone':
      return `The runner approved ${what} in Threkir and then undid it.`;
  }
}

const ASKS = { readOnlyHint: false, destructiveHint: true, idempotentHint: true, openWorldHint: false } as const;
const REQUEST_ID = {
  type: 'string',
  pattern: REQUEST_ID_PATTERN,
  description:
    'A new UUID you make up for this one request. Send the same request_id again only to retry the same call (after a timeout or a lost reply): a repeat answers how the first one stands and asks nothing new.',
} as const;
const WORKOUT_ID = { type: 'string', pattern: UUID_PATTERN, description: 'workout_id from list_gym_workouts.' } as const;

const howItWorks = (item: string) =>
  `${ANSWERED_BY_THE_RUNNER} Threkir stores the request, and the runner answers it ${WHERE_TO_ANSWER}. Where the app they are using can show it, Threkir may also put its own question to the runner in this chat while you call this, and their yes on it applies the request at once, within this call. A yes the runner types to you does not count, and you cannot answer Threkir's question for them. So read the reply: say it is done only when the reply says it is; otherwise say that it is waiting for them there, for 24 hours. A new request about the same ${item} replaces your earlier one still waiting. At most ${OWN_CHANGES_WAITING} requests can wait at a time.`;
const workouts = () =>
  `${howItWorks('workout')} A workout you logged yourself by mistake is taken back with undo_gym_workout, if that tool is offered. For a follow-along session use request_session_edit or request_session_delete, if those tools are offered.`;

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
    const refused = ownDataErrorText(err);
    if (refused === null) throw err;
    return refusal(refused);
  }
}

export function registerOwnDataTools(
  server: McpServer,
  deps: OwnDataDeps,
  /// What else this app may see, and so ask to change.
  sees: { water: boolean; savedMeals: boolean },
  tokenOf: (authInfo: unknown) => string,
  question?: ChatQuestion,
): void {
  server.registerTool(
    'request_gym_workout_edit',
    {
      title: 'Ask the runner to approve an edit to a gym workout',
      description:
        `Asks the runner to approve a correction to one gym workout in their log: its title, notes, start, length or sets. Use it when the runner says something in it is wrong, and read the workout with list_gym_workouts first. Send only what should change; a field you leave out stays as it is. "exercises" replaces every set, so send the whole workout as it should be, with "unit" for its loads, and not only the set that was wrong. When list_gym_workouts withheld the title or notes, tell the runner you cannot see what you would replace. Visibility, routine links and anything else cannot be changed here. ${workouts()} Connected apps can ask for at most ${OWN_EDITS_A_DAY} edits a day.`,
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
      const token = tokenOf(ctx.http?.authInfo);
      return await ask(question, ctx, token, 'request_gym_workout_edit', () => deps.requestWorkoutEdit(token, args));
    },
  );

  server.registerTool(
    'request_gym_workout_delete',
    {
      title: 'Ask the runner to approve deleting a gym workout',
      description:
        `Asks the runner to approve deleting one gym workout, with its sets, from their log. Use it only when the runner says they want that workout gone, and tell them which one you are asking about (its date and exercises). To correct a workout, use request_gym_workout_edit instead. ${workouts()} Once approved, the workout goes to Recently deleted, where the runner can restore it for 28 days; if Recently deleted is not on for them, the request is refused and they can delete the workout in Threkir. Connected apps can ask for at most ${OWN_DELETES_A_DAY} deletes a day.`,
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
      const token = tokenOf(ctx.http?.authInfo);
      return await ask(question, ctx, token, 'request_gym_workout_delete', () => deps.requestWorkoutDelete(token, args.workout_id, args.request_id));
    },
  );

  if (sees.water) {
    server.registerTool(
      'request_water_total',
      {
        title: "Ask the runner to approve a new water total for a day",
        description:
          `Asks the runner to approve a new water total for one whole day, their own taps included. Use it only when the runner says the day's total is wrong: to add a drink use add_water, and to fix one you added use correct_added_water, if those tools are offered. Read the day with get_nutrition_targets first and tell the runner the old total and the new one. At most 30 days back. ${howItWorks('day')} If they log water that day before they answer, nothing is changed and you can ask again. Connected apps can ask for at most ${OWN_EDITS_A_DAY} edits a day.`,
        inputSchema: strictInput<WaterTotalRequest>({
          type: 'object',
          properties: {
            request_id: REQUEST_ID,
            date: { type: 'string', pattern: DATE_PATTERN, description: "The runner's own calendar day, YYYY-MM-DD." },
            amount: amountSchema('The new total for the whole day.', 0),
            unit: WATER_UNIT,
          },
          required: ['request_id', 'date', 'amount', 'unit'],
          additionalProperties: false,
        }),
        annotations: ASKS,
      },
      async (args, ctx) => {
        const token = tokenOf(ctx.http?.authInfo);
        return await ask(question, ctx, token, 'request_water_total', () => deps.requestWaterTotal(token, args));
      },
    );
  }

  if (sees.savedMeals) {
    server.registerTool(
      'request_saved_meal_edit',
      {
        title: 'Ask the runner to approve a change to a saved meal or recipe',
        description:
          `Asks the runner to approve a change to one of their saved meals or recipes: its name, the meal it is logged to, its foods, or how many servings a recipe makes. Read it with get_saved_meal first. Send only what should change; a field you leave out stays as it is. "foods" replaces the whole list, in order: send every food that should be in it, and one left out is taken out. Give a food you are keeping its food_id, and only the fields of it that change; a food without a food_id is new and needs item_name. When a food's name was withheld, keep it by its food_id and leave item_name out. Threkir works out the totals and shows them to the runner, so do not send them. Food already logged from it does not change. ${howItWorks('saved meal')} Connected apps can ask for at most ${OWN_EDITS_A_DAY} edits a day.`,
        inputSchema: strictInput<SavedMealEditPayload>({
          type: 'object',
          properties: {
            request_id: REQUEST_ID,
            saved_meal_id: { type: 'string', pattern: UUID_PATTERN, description: 'saved_meal_id from list_saved_meals.' },
            name: { type: 'string', minLength: 1, maxLength: 120, description: 'The new name. Heart rate is refused.' },
            meal_slot: { type: ['string', 'null'], enum: [...MEAL_SLOTS, null], description: 'The meal it is usually logged to; null for none.' },
            servings: { type: 'number', minimum: 1, maximum: 99, description: 'How many servings a recipe makes. Only for a recipe.' },
            foods: {
              type: 'array',
              minItems: 1,
              maxItems: 50,
              items: {
                type: 'object',
                properties: {
                  food_id: { type: 'string', pattern: UUID_PATTERN, description: 'food_id from get_saved_meal, for a food being kept.' },
                  item_name: { type: 'string', minLength: 1, maxLength: 200, description: 'What it is. Needed for a new food.' },
                  meal_slot: { type: ['string', 'null'], enum: [...MEAL_SLOTS, null], description: "Only in a saved meal: the meal this food is logged to, when it differs from the meal's own." },
                  quantity: { type: 'number', minimum: 0.01, maximum: 1000, description: 'Only in a recipe: how many times the amounts below go in. A new food starts at 1.' },
                  calories: { type: ['number', 'null'], minimum: 0, maximum: 10000, description: 'kcal; null for unknown.' },
                  protein_g: { type: ['number', 'null'], minimum: 0, maximum: 1000 },
                  carbs_g: { type: ['number', 'null'], minimum: 0, maximum: 1000 },
                  fat_g: { type: ['number', 'null'], minimum: 0, maximum: 1000 },
                },
                additionalProperties: false,
              },
            },
          },
          required: ['request_id', 'saved_meal_id'],
          additionalProperties: false,
        }),
        annotations: ASKS,
      },
      async (args, ctx) => {
        if (!isUuid(args.saved_meal_id)) return refusal('"saved_meal_id" is not a saved meal id.');
        const token = tokenOf(ctx.http?.authInfo);
        return await ask(question, ctx, token, 'request_saved_meal_edit', () => deps.requestSavedMealEdit(token, args));
      },
    );

    server.registerTool(
      'request_saved_meal_delete',
      {
        title: 'Ask the runner to approve deleting a saved meal or recipe',
        description:
          `Asks the runner to approve deleting one of their saved meals or recipes, with its foods. Use it only when the runner says they want that saved meal gone, and tell them which one you are asking about (its name). To change a saved meal, use request_saved_meal_edit instead. Food already logged from it stays in the food log. ${howItWorks('saved meal')} If the saved meal changes before the runner answers, the request is closed and nothing is deleted. Once approved, the saved meal goes to Recently deleted, where the runner can restore it for 28 days; you cannot restore it or see what is there. If Recently deleted is not on for them, the request is refused and they can delete the saved meal in Threkir. Connected apps can ask for at most ${OWN_DELETES_A_DAY} deletes a day. Takes a saved_meal_id from list_saved_meals.`,
        inputSchema: strictInput<{ request_id: string; saved_meal_id: string }>({
          type: 'object',
          properties: {
            request_id: REQUEST_ID,
            saved_meal_id: { type: 'string', pattern: UUID_PATTERN, description: 'saved_meal_id from list_saved_meals.' },
          },
          required: ['request_id', 'saved_meal_id'],
          additionalProperties: false,
        }),
        annotations: ASKS,
      },
      async (args, ctx) => {
        if (!isUuid(args.saved_meal_id)) return refusal('"saved_meal_id" is not a saved meal id.');
        const token = tokenOf(ctx.http?.authInfo);
        return await ask(question, ctx, token, 'request_saved_meal_delete', () =>
          deps.requestSavedMealDelete(token, args.saved_meal_id, args.request_id)
        );
      },
    );
  }

  server.registerTool(
    'list_waiting_changes',
    {
      title: 'List changes waiting for the runner',
      description:
        `Lists the changes you asked for that the runner has not answered yet, so you can remind them. They answer ${WHERE_TO_ANSWER}; you cannot answer for them. One that is no longer listed was approved, refused or not answered within 24 hours: read the item again to see which, and do not assume it was approved. It shows which fields would change, not their values, and only your own requests, not another app's.`,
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
