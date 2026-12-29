/// Input shapes, error mapping and replies for the connector's food writes:
/// log_food (issue #1659, decisions § 3044), update_food_entry and
/// delete_food_entry (issue #1672, decisions § 3109).
///
/// The connector role holds no write privilege on food_log. Each tool calls one
/// SECURITY DEFINER function (migration 20280305100000) that checks the grant's
/// session, the `mcp_food_write` and `mcp_food_log` flags, the runner's
/// health-data consent, ownership and every payload rule, so this file only
/// shapes what goes in and turns the function's errors into the text Claude
/// reads. The tools exist only while both flags are on.

import { refusalWords } from './failures.ts';
import {
  type DaySummary,
  daySummaryText,
  EXTENDED_NUTRIENTS,
  FOOD_TEXT_NOTICE,
  type FoodLogEntry,
  type FoodLogRow,
  MEAL_SLOTS,
  type MealSlot,
  mealOf,
  type ShownFoodRow,
  TARGET_NUTRIENTS,
} from './nutrition.ts';
import { addDays, localDate, localDayStart } from './training.ts';
import { UUID_PATTERN } from './sessions.ts';
import { REQUEST_ID_SCHEMA, TIMESTAMP_WITH_OFFSET_PATTERN } from './training_writes.ts';
import { type Restorable, restoreText } from './trash.ts';

export const FOOD_WRITE_MAX_ENTRIES = 20;
export const FOOD_WRITE_MAX_CALORIES = 10000;
export const FOOD_WRITE_MAX_MACRO_G = 1000;
export const FOOD_WRITE_MAX_SODIUM_MG = 100000;
export const FOOD_WRITE_MAX_CHOLESTEROL_MG = 10000;

// Type aliases rather than interfaces: a payload must pass as supabase-js
// `Json` and a result as a tool's structuredContent.

export type FoodFields = {
  item_name: string;
  meal_slot?: MealSlot | null;
  calories?: number | null;
  protein_g?: number | null;
  carbs_g?: number | null;
  fat_g?: number | null;
  fiber_g?: number | null;
  sugar_g?: number | null;
  sodium_mg?: number | null;
  saturated_fat_g?: number | null;
  cholesterol_mg?: number | null;
};

/// Without a name only in an undo whose entry's name is held back.
export type FoodWriteEntry = Omit<FoodFields, 'item_name'> & { item_name?: string; is_estimate: boolean };

export type FoodWritePayload = {
  started_at?: string | null;
  meal_slot?: MealSlot | null;
  entries: Array<Omit<FoodWriteEntry, 'item_name'> & { item_name?: string | null }>;
  request_id: string;
};

export type FoodChanges = Partial<FoodWriteEntry> & { started_at?: string };

export type FoodDay = DaySummary & { time_zone: string; time_zone_known: boolean; time_zone_note?: string };

export type LogFoodResult = {
  logged: FoodLogEntry[];
  /// True when an earlier call with the same request_id logged these entries,
  /// or the runner restored the entry this call would undo the delete of,
  /// and this one wrote nothing.
  repeated: boolean;
  /// The day the meal landed on, in the runner's zone, with every entry of
  /// that day counted; null when it could not be read after the write.
  day: FoodDay | null;
  /// Set when a repeat returns an entry whose name is held back.
  names_note?: string;
  /// Set when the reply shows a food name.
  notice?: typeof FOOD_TEXT_NOTICE;
};

export type UpdateFoodResult = {
  entry: FoodLogEntry;
  /// The arguments that put the entry back as it was.
  undo: FoodWriteEntry & { entry_id: string; started_at: string };
  day: FoodDay | null;
  names_note?: string;
  /// Set when the reply shows a food name.
  notice?: typeof FOOD_TEXT_NOTICE;
};

export type DeleteFoodResult = {
  deleted: FoodLogEntry;
  /// True when an earlier call already deleted it.
  repeated: boolean;
  /// The log_food arguments that log the entry again, with a new entry id.
  undo: { started_at: string; request_id: string; entries: FoodWriteEntry[] };
  day: FoodDay | null;
  names_note?: string;
  notice?: typeof FOOD_TEXT_NOTICE;
} & Restorable;

/// An error a food write function raised on purpose; `code` is its SQLSTATE.
export class FoodWriteError extends Error {
  constructor(readonly code: string, message: string) {
    super(message);
  }
}

/// The SQLSTATEs the functions raise (the session plan writes' codes): an
/// invalid payload, the write off / session gone / no consent, the daily entry
/// limit, an entry the connector cannot change.
export const FOOD_WRITE_CODES = ['MCPV1', 'MCPF1', 'MCPL1', 'MCPN1'] as const;

/// What index.ts throws for a failed call: a refusal the function raised on
/// purpose becomes a FoodWriteError, anything else stays an infrastructure
/// failure named by its code, never by its message.
export function foodWriteFailure(error: { code?: string; message: string }): Error {
  if (error.code && (FOOD_WRITE_CODES as readonly string[]).includes(error.code)) {
    return new FoodWriteError(error.code, refusalWords(error.message));
  }
  return new Error(error.code ?? 'food_log_write_failed');
}

/// The text Claude gets for a refusal, or null for anything else.
export function foodWriteErrorText(err: unknown, verb: 'logged' | 'changed' | 'deleted' = 'logged'): string | null {
  if (!(err instanceof FoodWriteError)) return null;
  switch (err.code) {
    case 'MCPV1':
      return `Nothing was ${verb}: ${err.message}`;
    case 'MCPF1':
    case 'MCPL1':
    case 'MCPN1':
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
    request_id: args.request_id,
    entries: args.entries.map((e) => ({
      item_name: e.item_name ?? null,
      meal_slot: e.meal_slot ?? null,
      calories: e.calories ?? null,
      protein_g: e.protein_g ?? null,
      carbs_g: e.carbs_g ?? null,
      fat_g: e.fat_g ?? null,
      fiber_g: e.fiber_g ?? null,
      sugar_g: e.sugar_g ?? null,
      sodium_mg: e.sodium_mg ?? null,
      saturated_fat_g: e.saturated_fat_g ?? null,
      cholesterol_mg: e.cholesterol_mg ?? null,
      is_estimate: e.is_estimate,
    })),
  };
}

const CHANGE_FIELDS = ['started_at', 'item_name', 'meal_slot', ...TARGET_NUTRIENTS, ...EXTENDED_NUTRIENTS, 'is_estimate'] as const;

/// Only the fields the call named: a null clears a value, an absent one stays.
export function foodChanges(args: FoodChanges): FoodChanges {
  return Object.fromEntries(CHANGE_FIELDS.filter((k) => args[k] !== undefined).map((k) => [k, args[k]]));
}

const num = (v: unknown): number | null => (v === null || v === undefined ? null : Number(v));

/// A row as private.mcp_food_row builds it.
export function foodRow(raw: unknown): FoodLogRow {
  const row = raw as Record<string, unknown>;
  return {
    id: String(row.id),
    started_at: String(row.started_at),
    item_name: String(row.item_name),
    meal_slot: (row.meal_slot as MealSlot | null) ?? null,
    calories: num(row.calories),
    protein_g: num(row.protein_g),
    carbs_g: num(row.carbs_g),
    fat_g: num(row.fat_g),
    fiber_g: num(row.fiber_g),
    sugar_g: num(row.sugar_g),
    sodium_mg: num(row.sodium_mg),
    saturated_fat_g: num(row.saturated_fat_g),
    cholesterol_mg: num(row.cholesterol_mg),
    is_estimate: row.is_estimate === true,
    logged_by_connector: row.logged_by_connector === true,
  };
}

/// A row whose name the database may have held back, as every food reply gets it.
export function shownFoodRow(raw: unknown): ShownFoodRow {
  return { ...foodRow(raw), item_name: (raw as { item_name: string | null }).item_name };
}

/// A row as log_food takes it, every field named, so sending it back restores
/// each value, the empty ones included. A name held back is left out: the
/// database keeps it or puts it back (decisions § 3368).
export function writeEntryOf(r: ShownFoodRow): FoodWriteEntry {
  return {
    ...(r.item_name === null ? {} : { item_name: r.item_name }),
    meal_slot: mealOf(r),
    calories: r.calories,
    protein_g: r.protein_g,
    carbs_g: r.carbs_g,
    fat_g: r.fat_g,
    fiber_g: r.fiber_g,
    sugar_g: r.sugar_g,
    sodium_mg: r.sodium_mg,
    saturated_fat_g: r.saturated_fat_g,
    cholesterol_mg: r.cholesterol_mg,
    is_estimate: r.is_estimate,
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

const dayText = (day: FoodDay | null): string =>
  day ? daySummaryText(day) : "The day's totals could not be read; call list_food_log to see them.";

/// A food name is a person's text, so no sentence here holds one: the entries
/// follow the fixed words as JSON, each name the value of "item_name", after
/// the notice that says what a name is.
const shown = (e: FoodLogEntry) => ({ entry_id: e.entry_id, item_name: e.item_name, meal_slot: e.meal_slot, is_estimate: e.is_estimate });

const entriesText = (key: 'logged' | 'entry' | 'deleted', entries: FoodLogEntry[], notice?: string): string =>
  `${notice ? `${notice}\n` : ''}${JSON.stringify({ [key]: key === 'logged' ? entries.map(shown) : shown(entries[0]) })}`;

const tail = (r: { day: FoodDay | null; names_note?: string }): string => `${dayText(r.day)}${r.names_note ? ` ${r.names_note}` : ''}`;

/// What went in, and where the day stands when known.
export function logFoodText(r: LogFoodResult): string {
  const n = r.logged.length;
  const head = r.repeated
    ? `These ${n} food entr${n === 1 ? 'y was' : 'ies were'} already in the food log; nothing new was added.`
    : `Logged ${n} food entr${n === 1 ? 'y' : 'ies'}.`;
  return `${head} ${tail(r)}\n${entriesText('logged', r.logged, r.notice)}`;
}

export const updateFoodText = (r: UpdateFoodResult): string =>
  `Changed the entry. To undo, call update_food_entry with "undo". ${tail(r)}\n${entriesText('entry', [r.entry], r.notice)}`;

const deleteUndoText = (r: DeleteFoodResult): string =>
  r.restorable_until === null
    ? 'To undo, call log_food with "undo" exactly as it is.'
    : `${restoreText(r)} Or, to undo it here, call log_food with "undo" exactly as it is.`;

export const deleteFoodText = (r: DeleteFoodResult): string =>
  `${r.repeated ? 'The entry was already deleted' : 'Deleted the entry'}. ${deleteUndoText(r)} ${tail(r)}\n${entriesText('deleted', [r.deleted], r.notice)}`;

/// The notice a food write's reply carries whenever it shows a name.
export const foodNotice = (rows: Array<{ item_name: string | null }>): { notice?: typeof FOOD_TEXT_NOTICE } =>
  rows.some((r) => r.item_name !== null) ? { notice: FOOD_TEXT_NOTICE } : {};

const SLOT = { type: ['string', 'null'], enum: [...MEAL_SLOTS, null] } as const;
const amount = (maximum: number, description: string) =>
  ({ type: ['number', 'null'], minimum: 0, maximum, description }) as const;

const FOOD_PROPERTIES = {
  item_name: { type: 'string', minLength: 1, maxLength: 200, description: 'The food, e.g. "Greek yogurt, 200 g".' },
  meal_slot: SLOT,
  calories: amount(FOOD_WRITE_MAX_CALORIES, 'kcal, not kJ, for the amount eaten.'),
  protein_g: amount(FOOD_WRITE_MAX_MACRO_G, 'Grams of protein.'),
  carbs_g: amount(FOOD_WRITE_MAX_MACRO_G, 'Grams of carbohydrate.'),
  fat_g: amount(FOOD_WRITE_MAX_MACRO_G, 'Grams of fat.'),
  fiber_g: amount(FOOD_WRITE_MAX_MACRO_G, 'Grams of fibre, when known.'),
  sugar_g: amount(FOOD_WRITE_MAX_MACRO_G, 'Grams of total sugars, when known.'),
  sodium_mg: amount(FOOD_WRITE_MAX_SODIUM_MG, 'Milligrams of sodium (not salt), when known.'),
  saturated_fat_g: amount(FOOD_WRITE_MAX_MACRO_G, 'Grams of saturated fat, when known.'),
  cholesterol_mg: amount(FOOD_WRITE_MAX_CHOLESTEROL_MG, 'Milligrams of cholesterol, when known.'),
  is_estimate: {
    type: 'boolean',
    description:
      'True when you worked out or guessed any amount; false only for figures the runner gave or read off a label. Threkir marks the entry as an estimate.',
  },
} as const;

const STARTED_AT = {
  type: 'string',
  pattern: TIMESTAMP_WITH_OFFSET_PATTERN,
  description:
    'When it was eaten, an ISO 8601 date and time with its offset, e.g. 2026-12-18T12:30:00-05:00. At most a day ahead and 30 days back.',
} as const;

export const FOOD_WRITE_SCHEMA = {
  type: 'object',
  properties: {
    started_at: { ...STARTED_AT, description: `${STARTED_AT.description} Default now.` },
    meal_slot: { ...SLOT, description: 'The meal every entry belongs to unless it names its own. With none, an entry counts as a snack.' },
    entries: {
      type: 'array',
      minItems: 1,
      maxItems: FOOD_WRITE_MAX_ENTRIES,
      items: {
        type: 'object',
        properties: {
          ...FOOD_PROPERTIES,
          item_name: {
            ...FOOD_PROPERTIES.item_name,
            description: `${FOOD_PROPERTIES.item_name.description} Always send it, except in an "undo" from delete_food_entry that has none.`,
          },
          meal_slot: { ...SLOT, description: "This entry's meal, if it differs from the call's meal_slot." },
        },
        required: ['is_estimate'],
        additionalProperties: false,
      },
      description: 'The foods of one meal, one entry each. Leave an amount out when nobody knows it; never send 0 for unknown.',
    },
    request_id: REQUEST_ID_SCHEMA,
  },
  required: ['entries', 'request_id'],
  additionalProperties: false,
} as const;

const ENTRY_ID = { type: 'string', pattern: UUID_PATTERN, description: 'The entry_id from list_food_log or log_food.' } as const;

export const FOOD_UPDATE_SCHEMA = {
  type: 'object',
  properties: {
    entry_id: ENTRY_ID,
    started_at: STARTED_AT,
    ...FOOD_PROPERTIES,
    meal_slot: { ...SLOT, description: 'The meal it belongs to.' },
  },
  required: ['entry_id'],
  minProperties: 2,
  additionalProperties: false,
} as const;

export const FOOD_DELETE_SCHEMA = {
  type: 'object',
  properties: { entry_id: ENTRY_ID },
  required: ['entry_id'],
  additionalProperties: false,
} as const;
