/// Input shapes, error mapping and the reply for the connector's log_food
/// tool (issue #1659, decisions § 3044).
///
/// The connector role holds no write privilege on food_log. The tool calls one
/// SECURITY DEFINER function, public.mcp_log_food (migration 20280221100000),
/// that checks the grant's session, the `mcp_food_write` and `mcp_food_log`
/// flags, the runner's health-data consent and every payload rule, so this
/// file only shapes what goes in and turns the function's errors into the
/// text Claude reads. The tool exists only while both flags are on.

import { type FoodMacros, type MealSlot, sumMacros } from './nutrition.ts';
import { addDays, localDate, localDayStart } from './training.ts';
import { REQUEST_ID_SCHEMA, TIMESTAMP_WITH_OFFSET_PATTERN } from './training_writes.ts';

export const FOOD_WRITE_MAX_ENTRIES = 20;
export const FOOD_WRITE_MAX_CALORIES = 10000;
export const FOOD_WRITE_MAX_MACRO_G = 1000;

// Type aliases rather than interfaces: a payload must pass as supabase-js
// `Json` and a result as a tool's structuredContent.

export type FoodWriteEntry = {
  item_name: string;
  meal_slot?: MealSlot | null;
  calories?: number | null;
  protein_g?: number | null;
  carbs_g?: number | null;
  fat_g?: number | null;
};

export type FoodWritePayload = {
  started_at?: string | null;
  meal_slot?: MealSlot | null;
  entries: FoodWriteEntry[];
  request_id?: string | null;
};

/// A row as mcp_log_food returns it: numerics arrive as numbers.
export type LoggedFood = {
  item_name: string;
  meal_slot: MealSlot | null;
  started_at: string;
  calories: number | null;
  protein_g: number | null;
  carbs_g: number | null;
  fat_g: number | null;
};

export type DayTotals = { date: string; time_zone: string; totals: FoodMacros };

export type LogFoodResult = {
  logged: LoggedFood[];
  /// True when an earlier call with the same request_id logged these entries
  /// and this one wrote nothing.
  repeated: boolean;
  /// The day the meal landed on, in the runner's zone, with every entry of
  /// that day counted; null when it could not be read after the write.
  day: DayTotals | null;
};

/// An error mcp_log_food raised on purpose; `code` is its SQLSTATE.
export class FoodWriteError extends Error {
  constructor(readonly code: string, message: string) {
    super(message);
  }
}

/// The SQLSTATEs migration 20280221100000 raises (the session plan writes'
/// codes): an invalid payload, the write off / session gone / no consent, the
/// daily entry limit.
export const FOOD_WRITE_CODES = ['MCPV1', 'MCPF1', 'MCPL1'] as const;

/// What index.ts throws for a failed call: a refusal the function raised on
/// purpose becomes a FoodWriteError, anything else stays an infrastructure
/// failure named by its code, never by its message.
export function foodWriteFailure(error: { code?: string; message: string }): Error {
  if (error.code && (FOOD_WRITE_CODES as readonly string[]).includes(error.code)) {
    return new FoodWriteError(error.code, error.message);
  }
  return new Error(error.code ?? 'food_log_write_failed');
}

/// The text Claude gets for a refusal, or null for anything else.
export function foodWriteErrorText(err: unknown): string | null {
  if (!(err instanceof FoodWriteError)) return null;
  switch (err.code) {
    case 'MCPV1':
      return `Nothing was logged: ${err.message}`;
    case 'MCPF1':
    case 'MCPL1':
      return err.message;
    default:
      return null;
  }
}

/// The payload the function takes: only the fields it reads.
export function foodPayload(args: FoodWritePayload): FoodWritePayload {
  return {
    started_at: args.started_at ?? null,
    meal_slot: args.meal_slot ?? null,
    request_id: args.request_id ?? null,
    entries: args.entries.map((e) => ({
      item_name: e.item_name,
      meal_slot: e.meal_slot ?? null,
      calories: e.calories ?? null,
      protein_g: e.protein_g ?? null,
      carbs_g: e.carbs_g ?? null,
      fat_g: e.fat_g ?? null,
    })),
  };
}

/// PostgREST returns numeric columns as numbers or strings depending on the
/// value; the reply always carries numbers.
const num = (v: unknown): number | null => (v === null || v === undefined ? null : Number(v));

export function loggedFood(row: Record<string, unknown>): LoggedFood {
  return {
    item_name: String(row.item_name),
    meal_slot: (row.meal_slot as MealSlot | null) ?? null,
    started_at: String(row.started_at),
    calories: num(row.calories),
    protein_g: num(row.protein_g),
    carbs_g: num(row.carbs_g),
    fat_g: num(row.fat_g),
  };
}

/// The runner's calendar day holding `startedAtIso`, as list_food_log
/// bounds a day.
export function loggedDay(startedAtIso: string, timeZone: string): { date: string; fromIso: string; toExclusiveIso: string } | null {
  const ms = Date.parse(startedAtIso);
  if (Number.isNaN(ms)) return null;
  const date = localDate(ms, timeZone);
  return {
    date,
    fromIso: new Date(localDayStart(date, timeZone)).toISOString(),
    toExclusiveIso: new Date(localDayStart(addDays(date, 1), timeZone)).toISOString(),
  };
}

export const dayTotals = (
  date: string,
  timeZone: string,
  rows: Parameters<typeof sumMacros>[0],
): DayTotals => ({ date, time_zone: timeZone, totals: sumMacros(rows) });

/// One line for Claude: what went in, and the day's new totals when known.
export function logFoodText(r: LogFoodResult): string {
  const names = r.logged.map((e) => e.item_name).join(', ');
  const head = r.repeated
    ? `These ${r.logged.length} food entr${r.logged.length === 1 ? 'y was' : 'ies were'} already logged by an earlier call with this request_id; nothing new was added: ${names}.`
    : `Logged ${r.logged.length} food entr${r.logged.length === 1 ? 'y' : 'ies'}: ${names}.`;
  if (!r.day) return `${head} The day's totals could not be read; call list_food_log to see them.`;
  const t = r.day.totals;
  return `${head} ${r.day.date} now totals ${t.calories} kcal, ${t.proteinG} g protein, ${t.carbsG} g carbs, ${t.fatG} g fat.`;
}

const ENTRY_SCHEMA = {
  type: 'object',
  properties: {
    item_name: { type: 'string', minLength: 1, maxLength: 200, description: 'The food, e.g. "Greek yogurt, 200 g".' },
    meal_slot: {
      type: 'string',
      enum: ['breakfast', 'lunch', 'dinner', 'snack'],
      description: "This entry's meal, if it differs from the call's meal_slot.",
    },
    calories: { type: 'number', minimum: 0, maximum: FOOD_WRITE_MAX_CALORIES, description: 'kcal.' },
    protein_g: { type: 'number', minimum: 0, maximum: FOOD_WRITE_MAX_MACRO_G },
    carbs_g: { type: 'number', minimum: 0, maximum: FOOD_WRITE_MAX_MACRO_G },
    fat_g: { type: 'number', minimum: 0, maximum: FOOD_WRITE_MAX_MACRO_G },
  },
  required: ['item_name'],
  additionalProperties: false,
} as const;

export const FOOD_WRITE_SCHEMA = {
  type: 'object',
  properties: {
    started_at: {
      type: 'string',
      pattern: TIMESTAMP_WITH_OFFSET_PATTERN,
      description:
        'When it was eaten, an ISO 8601 date and time with its offset, e.g. 2026-12-18T12:30:00-05:00 (default now). At most a day ahead and 30 days back.',
    },
    meal_slot: { type: 'string', enum: ['breakfast', 'lunch', 'dinner', 'snack'], description: 'The meal every entry belongs to unless it names its own.' },
    entries: {
      type: 'array',
      minItems: 1,
      maxItems: FOOD_WRITE_MAX_ENTRIES,
      items: ENTRY_SCHEMA,
      description: 'The foods of one meal, one entry each.',
    },
    request_id: REQUEST_ID_SCHEMA,
  },
  required: ['entries'],
  additionalProperties: false,
} as const;
