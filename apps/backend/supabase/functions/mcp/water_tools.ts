/// Water from a connected app (issue #1684 P5.6, decisions § 3227): add what the
/// runner says they drank, correct what this app added, and, at the edit level,
/// set a day's total. Each tool is one SECURITY DEFINER function behind the
/// `mcp_water_write` flag (migration 20280502100000), which converts the unit,
/// works out the runner's day and holds the limits; this file describes the
/// tools and words what comes back.

import type { McpServer } from 'npm:@modelcontextprotocol/server@2.5.0';
import { DATE_PATTERN, isUuid, UUID_PATTERN } from './sessions.ts';
import { strictInput } from './strict_input.ts';
import { REQUEST_ID_SCHEMA, TrainingWriteError } from './training_writes.ts';

export type WaterUnit = 'ml' | 'fl_oz';
export type WaterAdd = { request_id: string; amount: number; unit: WaterUnit; date?: string };
export type WaterCorrection = { addition_id: string; amount: number; unit: WaterUnit };
export type WaterTotalChange = {
  runner_agreed: true;
  date: string;
  current_ml: number | null;
  amount: number;
  unit: WaterUnit;
};

type WaterAddition = {
  addition_id: string;
  date: string;
  added_ml: number;
  /// Null where this app may not read the day's water.
  day_total_ml: number | null;
};
export type AddedWater = WaterAddition & { repeated: boolean };
export type CorrectedWater = WaterAddition & { previous_ml: number; changed: boolean; already_taken_off_ml: number };
export type WaterTotal = { date: string; previous_ml: number | null; day_total_ml: number; changed: boolean };

export interface WaterDeps {
  /// Each throws a TrainingWriteError for a refusal its function raised.
  add: (token: string, water: WaterAdd) => Promise<AddedWater>;
  correct: (token: string, change: WaterCorrection) => Promise<CorrectedWater>;
  setTotal: (token: string, change: WaterTotalChange) => Promise<WaterTotal>;
}

export function waterErrorText(err: unknown): string | null {
  if (!(err instanceof TrainingWriteError)) return null;
  switch (err.code) {
    case 'MCPV1':
      return `Nothing was changed: ${err.message}`;
    case 'MCPN1':
      return `Nothing was changed: ${err.message} Use the addition_id add_water returned; other water can only be changed by the runner, in Threkir.`;
    case 'MCPF1':
    case 'MCPL1':
      return err.message;
    default:
      return null;
  }
}

const totalText = (r: WaterAddition): string =>
  r.day_total_ml === null
    ? 'You cannot see the total for the day.'
    : `Threkir has ${r.day_total_ml} ml for ${r.date} now.`;

export function addedText(r: AddedWater): string {
  const head = r.repeated
    ? `That was added already, and nothing was added again: it stands at ${r.added_ml} ml on ${r.date}.`
    : `Added ${r.added_ml} ml to ${r.date}.`;
  return `${head} ${totalText(r)} To change it or take it back, use correct_added_water with addition_id ${r.addition_id}.`;
}

export function correctedText(r: CorrectedWater): string {
  if (!r.changed) return `That addition was already ${r.added_ml} ml; nothing was changed. ${totalText(r)}`;
  const head = r.added_ml === 0
    ? `Took back the ${r.previous_ml} ml added to ${r.date}.`
    : `Changed the addition on ${r.date} from ${r.previous_ml} ml to ${r.added_ml} ml.`;
  const already = r.already_taken_off_ml > 0
    ? ` The runner had already taken ${r.already_taken_off_ml} ml of it off the day, so that was not taken off again.`
    : '';
  return `${head}${already} ${totalText(r)}`;
}

export function totalSetText(r: WaterTotal): string {
  if (!r.changed) return `The total for ${r.date} was already ${r.day_total_ml} ml; nothing was changed.`;
  const was = r.previous_ml === null ? 'nothing was logged before' : `it was ${r.previous_ml} ml`;
  return `The total for ${r.date} is now ${r.day_total_ml} ml; ${was}. To undo, set it back after the runner agrees.`;
}

const amountSchema = (description: string, minimum: number) =>
  ({ type: 'number', minimum, maximum: 20000, description }) as const;
const UNIT = {
  type: 'string',
  enum: ['ml', 'fl_oz'],
  description: 'What amount is in: ml, or fl_oz for US fluid ounces.',
} as const;
const WRITE = { readOnlyHint: false, idempotentHint: true, openWorldHint: false } as const;

function refusal(text: string) {
  return { content: [{ type: 'text' as const, text }], isError: true };
}

async function answer<B extends Record<string, unknown>>(write: () => Promise<B>, text: (body: B) => string) {
  try {
    const body = await write();
    return { content: [{ type: 'text' as const, text: text(body) }], structuredContent: body };
  } catch (err) {
    const refused = waterErrorText(err);
    if (refused === null) throw err;
    return refusal(refused);
  }
}

export function registerWaterTools(
  server: McpServer,
  deps: WaterDeps,
  /// Whether this app may read the day's water, without which its total can be
  /// neither shown nor set.
  readsTotal: boolean,
  tokenOf: (authInfo: unknown) => string,
): void {
  server.registerTool(
    'add_water',
    {
      title: 'Add water',
      description:
        'Adds water the runner told you they drank to one day in Threkir, on top of what is there. Send the amount as they said it, with its unit: at most 5 litres a call, and connected apps can add at most 10 litres to a day. When they name a glass or a bottle and not its size, ask or say what size you are assuming. Only water the runner says they drank: do not add water you think they should drink, or water counted already. date is their own calendar day, today when left out, at most 30 days back. request_id is required: a new one for each drink, and the same one only to retry a call whose reply was lost, which then adds nothing. "day_total_ml" is the new total for the day, null when you may not see it. Taps still waiting on the runner\'s phone are added when it next connects. Threkir\'s water goal is not included. Needs health data consent turned on in Threkir.',
      inputSchema: strictInput<WaterAdd>({
        type: 'object',
        properties: {
          request_id: REQUEST_ID_SCHEMA,
          amount: amountSchema('How much they drank, more than 0.', 0),
          unit: UNIT,
          date: { type: 'string', pattern: DATE_PATTERN, description: 'The day they drank it, YYYY-MM-DD (default today).' },
        },
        required: ['request_id', 'amount', 'unit'],
        additionalProperties: false,
      }),
      annotations: { ...WRITE, destructiveHint: false },
    },
    (args, ctx) => answer(() => deps.add(tokenOf(ctx.http?.authInfo), args), addedText),
  );

  server.registerTool(
    'correct_added_water',
    {
      title: 'Correct water this app added',
      description:
        'Changes one amount this app added with add_water in the last 30 days, or takes it back. amount is what that one drink should have been, not the day\'s total; 0 takes it back. Ask the runner first. Water the runner tapped in, or another app added, cannot be changed here. When the runner has already taken some of it off the day themselves, only the rest comes off, and "already_taken_off_ml" says how much that was. Sending "previous_ml" as the amount, in ml, undoes it.',
      inputSchema: strictInput<WaterCorrection>({
        type: 'object',
        properties: {
          addition_id: { type: 'string', pattern: UUID_PATTERN, description: 'The addition_id add_water returned.' },
          amount: amountSchema('What the addition should be; 0 takes it back.', 0),
          unit: UNIT,
        },
        required: ['addition_id', 'amount', 'unit'],
        additionalProperties: false,
      }),
      annotations: { ...WRITE, destructiveHint: true },
    },
    (args, ctx) =>
      isUuid(args.addition_id)
        ? answer(() => deps.correct(tokenOf(ctx.http?.authInfo), args), correctedText)
        : refusal('"addition_id" is not an id add_water returned.'),
  );

  if (!readsTotal) return;
  server.registerTool(
    'set_water_total',
    {
      title: 'Set the water total for a day',
      description:
        'Replaces the whole water total for one day, the runner\'s own taps included. Use it only when the runner says the total is wrong; to add a drink use add_water, and to fix one you added use correct_added_water. Read the day with get_nutrition_targets first, show the runner the old total and the new one, and ask; send runner_agreed true only after they say yes. current_ml is that day\'s "water.drunk_ml", null when none was logged: when it has changed since, the call is refused. At most 30 days back. Taps still waiting on the runner\'s phone are added on top when it next connects. "previous_ml" in the reply is what to set to undo it. Works only while the runner allows this app to edit.',
      inputSchema: strictInput<WaterTotalChange>({
        type: 'object',
        properties: {
          runner_agreed: { type: 'boolean', const: true, description: 'The runner saw this change and said yes.' },
          date: { type: 'string', pattern: DATE_PATTERN, description: 'The day, YYYY-MM-DD.' },
          current_ml: {
            type: ['integer', 'null'],
            minimum: 0,
            maximum: 20000,
            description: 'The total now, as get_nutrition_targets gave it; null when none was logged.',
          },
          amount: amountSchema('The new total for the whole day.', 0),
          unit: UNIT,
        },
        required: ['runner_agreed', 'date', 'current_ml', 'amount', 'unit'],
        additionalProperties: false,
      }),
      annotations: { ...WRITE, destructiveHint: true },
    },
    (args, ctx) => answer(() => deps.setTotal(tokenOf(ctx.http?.authInfo), args), totalSetText),
  );
}
