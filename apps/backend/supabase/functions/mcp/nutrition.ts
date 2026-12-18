/// Pure input checks and output shapes for the connector's food log tool
/// (issue #1659): daily totals and the entries behind them.
///
/// The food log is special-category health data. The tool exists only while
/// the `mcp_food_log` feature flag is on (the food_log policy for the
/// connector role reads the same flag), and answers only for a runner whose
/// health-data consent (`user_profiles.health_data_consent_at`) is on record;
/// food_log's restrictive select policy hides the rows without it as well.
///
/// The totals follow the web's daily view: `sumMacros` below is web
/// `sumMacros` (nutrition/nutrition_totals.ts) and an entry with no meal slot
/// counts as a snack, as `groupByMealSlot` files it. nutrition.test.ts fails
/// when either rule drifts. That module imports a type from a sibling without
/// an extension, so it cannot be byte-copied like plan_current.ts.

import { addDays, type DayContext, localDate, localDayStart } from './training.ts';
import { parseDay } from './sessions.ts';

export const FOOD_LOG_DEFAULT_DAYS = 7;
export const FOOD_LOG_MAX_DAYS = 31;
/// PostgREST's `max_rows` (config.toml). The read is newest first, so at the
/// cap the oldest day may be cut short; foodLogResult drops that day and
/// reports the reply incomplete rather than with a total silently short.
export const FOOD_LOG_MAX_ROWS = 1000;

export const NUTRITION_CONSENT_ERROR = 'Turn on health data consent in Threkir to share nutrition.';

const DAY_MS = 86_400_000;

export type MealSlot = 'breakfast' | 'lunch' | 'dinner' | 'snack';

export const MEAL_SLOTS: MealSlot[] = ['breakfast', 'lunch', 'dinner', 'snack'];

/// The `food_log` columns the tool selects; extended nutrients, `is_public`
/// and `external_id` stay in the database.
export interface FoodLogRow {
  id: string;
  started_at: string;
  item_name: string;
  meal_slot: MealSlot | null;
  calories: number | null;
  protein_g: number | null;
  carbs_g: number | null;
  fat_g: number | null;
}

export interface FoodMacros {
  calories: number;
  proteinG: number;
  carbsG: number;
  fatG: number;
}

export type MacroRow = Pick<FoodLogRow, 'calories' | 'protein_g' | 'carbs_g' | 'fat_g' | 'meal_slot'>;

/// Sum calories + macros across entries. Null fields count as 0 so a
/// partially-logged item (calories only) still contributes.
export function sumMacros(entries: MacroRow[]): FoodMacros {
  const t = { calories: 0, proteinG: 0, carbsG: 0, fatG: 0 };
  for (const e of entries) {
    t.calories += e.calories ?? 0;
    t.proteinG += e.protein_g ?? 0;
    t.carbsG += e.carbs_g ?? 0;
    t.fatG += e.fat_g ?? 0;
  }
  return {
    calories: Math.round(t.calories),
    proteinG: Math.round(t.proteinG),
    carbsG: Math.round(t.carbsG),
    fatG: Math.round(t.fatG),
  };
}

export function mealOf(row: Pick<FoodLogRow, 'meal_slot'>): MealSlot {
  const slot = row.meal_slot ?? 'snack';
  return MEAL_SLOTS.includes(slot) ? slot : 'snack';
}

export interface FoodLogWindow {
  from: string;
  to: string;
  fromIso: string;
  /// Exclusive: the start of the day after `to`.
  toExclusiveIso: string;
}

/// `from` and `to` are calendar days in the runner's time zone, both
/// included. `to` defaults to the runner's today, `from` to
/// FOOD_LOG_DEFAULT_DAYS days ending `to`.
export function foodLogWindow(
  args: { from?: string; to?: string },
  ctx: DayContext,
): { ok: true; window: FoodLogWindow } | { ok: false; error: string } {
  const to = args.to ?? ctx.todayIso;
  const toMs = parseDay(to);
  if (toMs === null) return { ok: false, error: `"to" is not a real date in YYYY-MM-DD form: ${to}` };
  const fromMs = args.from === undefined ? toMs - (FOOD_LOG_DEFAULT_DAYS - 1) * DAY_MS : parseDay(args.from);
  if (fromMs === null) return { ok: false, error: `"from" is not a real date in YYYY-MM-DD form: ${args.from}` };
  if (fromMs > toMs) return { ok: false, error: '"from" is after "to".' };
  const days = (toMs - fromMs) / DAY_MS + 1;
  if (days > FOOD_LOG_MAX_DAYS) {
    return { ok: false, error: `The range is ${days} days; ask for at most ${FOOD_LOG_MAX_DAYS} days at a time.` };
  }
  const from = new Date(fromMs).toISOString().slice(0, 10);
  return {
    ok: true,
    window: {
      from,
      to,
      fromIso: new Date(localDayStart(from, ctx.timeZone)).toISOString(),
      toExclusiveIso: new Date(localDayStart(addDays(to, 1), ctx.timeZone)).toISOString(),
    },
  };
}

export interface FoodLogEntry {
  started_at: string;
  meal: MealSlot;
  food_name: string;
  calories: number | null;
  protein_g: number | null;
  carbs_g: number | null;
  fat_g: number | null;
}

export interface FoodLogDay {
  date: string;
  calories: number;
  protein_g: number;
  carbs_g: number;
  fat_g: number;
  entry_count: number;
  entries: FoodLogEntry[];
}

/// Days that have entries, newest first; each day's entries in meal order
/// (breakfast, lunch, dinner, snack), then by time.
export function foodLogDays(rows: FoodLogRow[], timeZone: string): FoodLogDay[] {
  const byDay = new Map<string, FoodLogRow[]>();
  for (const r of rows) {
    const ms = Date.parse(r.started_at);
    if (Number.isNaN(ms)) continue;
    const day = localDate(ms, timeZone);
    const list = byDay.get(day);
    if (list) list.push(r);
    else byDay.set(day, [r]);
  }
  return [...byDay.keys()].sort().reverse().map((date) => {
    const dayRows = byDay.get(date)!;
    const entries = dayRows
      .map((r) => ({ r, meal: mealOf(r), ms: Date.parse(r.started_at) }))
      .sort((a, b) => MEAL_SLOTS.indexOf(a.meal) - MEAL_SLOTS.indexOf(b.meal) || a.ms - b.ms)
      .map(({ r, meal }) => ({
        started_at: r.started_at,
        meal,
        food_name: r.item_name,
        calories: r.calories,
        protein_g: r.protein_g,
        carbs_g: r.carbs_g,
        fat_g: r.fat_g,
      }));
    const t = sumMacros(dayRows);
    return {
      date,
      calories: t.calories,
      protein_g: t.proteinG,
      carbs_g: t.carbsG,
      fat_g: t.fatG,
      entry_count: entries.length,
      entries,
    };
  });
}

export interface FoodLogResult {
  days: FoodLogDay[];
  /// False when the read hit FOOD_LOG_MAX_ROWS: the oldest day it reached was
  /// dropped, because its entries may continue past the cap.
  complete: boolean;
  /// When incomplete, the first day whose entries are all in `days`; every
  /// later day up to the window's end is whole. Null when complete, or when
  /// the cap fell inside a single day and no day is whole.
  complete_from: string | null;
}

/// `rows` are the read's result, newest first, at most `maxRows`. A full page
/// may have stopped partway through its oldest day, so that day is dropped.
export function foodLogResult(rows: FoodLogRow[], timeZone: string, maxRows = FOOD_LOG_MAX_ROWS): FoodLogResult {
  const days = foodLogDays(rows, timeZone);
  if (rows.length < maxRows) return { days, complete: true, complete_from: null };
  const kept = days.slice(0, -1);
  const dropped = days.at(-1);
  return { days: kept, complete: false, complete_from: dropped && kept.length > 0 ? addDays(dropped.date, 1) : null };
}
