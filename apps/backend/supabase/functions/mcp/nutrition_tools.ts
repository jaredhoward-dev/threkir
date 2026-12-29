/// The connector's nutrition tools: the food log and the day's targets behind
/// the `mcp_food_log` flag, and the food writes behind it and
/// `mcp_food_write` (issues #1659 and #1672).

import { fromJsonSchema, type McpServer } from 'npm:@modelcontextprotocol/server@2.6.0';
import {
  connectorAuth,
  type FoodWriteDeps,
  type McpDeps,
  type NutritionDeps,
  READ_ONLY,
  textResult,
  toolError,
  WRITE,
} from './handler.ts';
import {
  type DaySummary,
  daySummary,
  FOOD_LOG_DEFAULT_DAYS,
  FOOD_LOG_MAX_DAYS,
  FOOD_LOG_MAX_ROWS,
  foodLogEntry,
  foodLogResult,
  FOOD_NAME_WITHHELD_NOTE,
  FOOD_TEXT_NOTICE,
  FOOD_UNDO_ONE_DAY_NOTE,
  foodLogWindow,
  NUTRITION_CONSENT_ERROR,
} from './nutrition.ts';
import { targetsReply } from './nutrition_targets.ts';
import { reportFailure } from './failures.ts';

/// The same for every reply about one deleted entry, so a retried delete hands
/// back the same undo and a retried undo logs the entry once.
export const undoRequestId = (entryId: string): string => `undo-${entryId.replaceAll('-', '')}`;
import {
  deleteFoodText,
  foodNotice,
  FOOD_DELETE_SCHEMA,
  FOOD_UPDATE_SCHEMA,
  FOOD_WRITE_MAX_ENTRIES,
  FOOD_WRITE_SCHEMA,
  type FoodChanges,
  foodChanges,
  type FoodDay,
  foodPayload,
  foodWriteErrorText,
  type FoodWritePayload,
  loggedDay,
  logFoodText,
  updateFoodText,
  writeEntryOf,
} from './food_writes.ts';
import { DATE_PATTERN, isUuid } from './sessions.ts';
import { addDays, dayContext, type DayContext, zoneFields } from './training.ts';
import { isTimestampWithOffset } from './training_writes.ts';

const INCOMPLETE_NOTE =
  'A null "total" means some entries lack that value: the day holds at least "at_least", so never give it as the exact total.';

export function registerNutritionTools(server: McpServer, deps: McpDeps, nutrition: NutritionDeps, now: () => number): void {
  server.registerTool(
    'list_food_log',
    {
      title: 'Food log',
      description:
        `Your food log by day, newest first: each day's totals and its entries (entry_id, local date and time, meal, food name, calories, macros, any other nutrients known, whether the amounts are an estimate, and whether a connected app logged it). An entry with no meal counts as a snack. A food name that mentions heart rate is null. Many entries lack calories or a macro: each total carries "total" (null when an entry lacks the value), "at_least" and "entries_missing", so when "total" is null say "at least" and how many entries are missing it, never an exact figure. Days are in your own time zone; days with nothing logged are left out, and a meal already dated tomorrow comes back under "dated_ahead" when no "to" is given. If the range holds more entries than one reply carries, the oldest days are left out, "complete" is false and "complete_from" names the first day included whole. For what is left to eat today, use get_nutrition_targets. ${FOOD_TEXT_NOTICE} Needs health data consent turned on in Threkir.`,
      inputSchema: fromJsonSchema<{ from?: string; to?: string }>({
        type: 'object',
        properties: {
          from: {
            type: 'string',
            pattern: DATE_PATTERN,
            description: `First day, YYYY-MM-DD (default: ${FOOD_LOG_DEFAULT_DAYS} days ending "to"). At most ${FOOD_LOG_MAX_DAYS} days from "from" to "to".`,
          },
          to: { type: 'string', pattern: DATE_PATTERN, description: 'Last day, YYYY-MM-DD, included (default today).' },
        },
        additionalProperties: false,
      }),
      annotations: READ_ONLY,
    },
    async (args, ctx) => {
      const auth = connectorAuth(ctx.http?.authInfo);
      if (!(await nutrition.readHealthConsent(auth.token, auth.extra.userId))) return toolError(NUTRITION_CONSENT_ERROR);
      const day = dayContext(await deps.readTrainingPrefs(auth.token, auth.extra.userId), now());
      const w = foodLogWindow(args, day);
      if (!w.ok) return toolError(w.error);
      const { window } = w;
      const rows = await nutrition.listFoodLog(auth.token, auth.extra.userId, {
        fromIso: window.fromIso,
        toExclusiveIso: window.toExclusiveIso,
        limit: FOOD_LOG_MAX_ROWS,
      });
      const { days: read, complete, complete_from } = foodLogResult(rows, day.timeZone);
      const days = read.filter((d) => d.date <= window.to);
      const dated_ahead = read.filter((d) => d.date > window.to);
      const incomplete = read.some((d) => Object.values(d.totals).some((t) => t.total === null));
      const body = {
        from: window.from,
        to: window.to,
        ...zoneFields(day),
        complete,
        complete_from,
        ...(incomplete ? { note: INCOMPLETE_NOTE } : {}),
        ...(rows.some((r) => r.item_name === null) ? { names_note: FOOD_NAME_WITHHELD_NOTE } : {}),
        ...(rows.some((r) => r.item_name !== null) ? { notice: FOOD_TEXT_NOTICE } : {}),
        days,
        dated_ahead,
      };
      return textResult(read.length === 0 && complete ? `Nothing logged from ${window.from} to ${window.to}.` : null, body);
    },
  );

  server.registerTool(
    'get_nutrition_targets',
    {
      title: 'Nutrition targets and what is left',
      description:
        `Your calorie, protein, carb and fat targets for one day and how much of each is left, worked out as Threkir's nutrition page does: from your nutrition plan when one covers the day, otherwise from your body metrics, activity level and goal plus the calories of that day's runs and gym sessions. Your weight, height, age and sex are not sent, only the targets. Activities from Apple Health, Health Connect, Strava or Garmin are left out of the calories: when "leaves_out_hidden_activities" is true the target is lower than the one Threkir shows, so say so. "targets" is null when you have none set, and "unknown" says what is missing: say so, never invent one. "left" is null when an entry lacks that value; then only "left_at_most" is known. Read "notes" and pass on what they say. Calories and fat are limits; protein and carbs are amounts to reach. "water.drunk_ml" is the water logged in Threkir that day, null when none was logged (they may simply not have logged it, so do not say they drank nothing); Threkir's water goal is not included. Needs health data consent turned on in Threkir.`,
      inputSchema: fromJsonSchema<{ date?: string }>({
        type: 'object',
        properties: {
          date: {
            type: 'string',
            pattern: DATE_PATTERN,
            description: 'The day, YYYY-MM-DD (default today), at most tomorrow. Workouts not done yet are not in the target.',
          },
        },
        additionalProperties: false,
      }),
      annotations: READ_ONLY,
    },
    async (args, ctx) => {
      const auth = connectorAuth(ctx.http?.authInfo);
      if (!(await nutrition.readHealthConsent(auth.token, auth.extra.userId))) return toolError(NUTRITION_CONSENT_ERROR);
      const day = dayContext(await deps.readTrainingPrefs(auth.token, auth.extra.userId), now());
      const date = args.date ?? day.todayIso;
      const w = foodLogWindow({ from: date, to: date }, day);
      if (!w.ok) return toolError(`"date" is not a real date in YYYY-MM-DD form: ${date}`);
      if (date > addDays(day.todayIso, 1)) return toolError('"date" can be at most tomorrow.');
      const row = await nutrition.readNutritionTargets(auth.token, date);
      if (row === null) return toolError(NUTRITION_CONSENT_ERROR);
      const water = await nutrition.readWaterIntake(auth.token, date);
      return textResult(null, { ...targetsReply(row), water: { drunk_ml: water?.drunk_ml ?? null }, ...zoneFields(day) });
    },
  );
}

/// What a food write reads around itself: the runner's zone before it and the
/// day's totals after it.
export function foodDayReads(deps: McpDeps, nutrition: NutritionDeps, now: () => number) {
  /// Read before the write: without it the reply could name the wrong day, and
  /// failing here leaves nothing written.
  const zoneOf = async (token: string, userId: string): Promise<DayContext> =>
    dayContext(await deps.readTrainingPrefs(token, userId), now());

  /// The write is committed by now: a failed read here must not read as a
  /// failed write, or Claude would repeat it.
  const dayAfter = async (token: string, userId: string, startedAt: string, zone: DayContext): Promise<FoodDay | null> => {
    try {
      const w = loggedDay(startedAt, zone.timeZone);
      if (!w) return null;
      const rows = await nutrition.listFoodLog(token, userId, {
        fromIso: w.fromIso,
        toExclusiveIso: w.toExclusiveIso,
        limit: FOOD_LOG_MAX_ROWS,
      });
      const summary: DaySummary = daySummary(w.date, rows);
      return { ...summary, ...zoneFields(zone) };
    } catch (e) {
      await reportFailure(deps.reportFailure, 'food day totals', e);
      return null;
    }
  };

  return { zoneOf, dayAfter };
}

export function registerFoodWriteTools(
  server: McpServer,
  deps: McpDeps,
  nutrition: NutritionDeps,
  writes: FoodWriteDeps,
  now: () => number,
): void {
  const { zoneOf, dayAfter } = foodDayReads(deps, nutrition, now);

  server.registerTool(
    'log_food',
    {
      title: 'Log food',
      description:
        `Adds one meal to your Threkir food log: 1 to ${FOOD_WRITE_MAX_ENTRIES} entries eaten at one time, default now, at most a day ahead and 30 days back. Before calling, tell the runner the foods, portions and amounts you are about to save and get their yes; when the amounts are your own estimate, say that you are estimating, offer to use a label or a portion size instead, and send is_estimate true. Leave out any amount nobody knows. Never log a "correction" or "adjustment" entry: fix a wrong entry with update_food_entry or delete_food_entry. Calories that cannot fit the macros sent are refused. Entries are private to you. Returns what was logged and where the day now stands. Each call adds new entries, so do not repeat a call that succeeded. request_id is required: make a new one for every meal and send the same one only to retry a call whose reply was lost, which then returns the first result instead of logging the meal twice; the same request_id with another meal, or after the meal was deleted, is refused. Connected apps can log at most 100 entries a day. Needs health data consent turned on in Threkir.`,
      inputSchema: fromJsonSchema<FoodWritePayload>(FOOD_WRITE_SCHEMA),
      annotations: { ...WRITE, idempotentHint: true },
    },
    async (args, ctx) => {
      const auth = connectorAuth(ctx.http?.authInfo);
      if (args.started_at != null && !isTimestampWithOffset(args.started_at)) return toolError(BAD_TIME);
      const zone = await zoneOf(auth.token, auth.extra.userId);
      const tz = zone.timeZone;
      const res = await foodWriteCall('logged', () => writes.logFood(auth.token, foodPayload(args)));
      if (!res.ok) return toolError(res.refusal);
      const { logged, repeated } = res.value;
      const result = {
        logged: logged.map((r) => foodLogEntry(r, tz)),
        repeated,
        day: logged.length > 0 ? await dayAfter(auth.token, auth.extra.userId, logged[0].started_at, zone) : null,
        ...(logged.some((r) => r.item_name === null) ? { names_note: FOOD_NAME_WITHHELD_NOTE } : {}),
        ...foodNotice(logged),
      };
      return { content: [{ type: 'text' as const, text: logFoodText(result) }], structuredContent: result };
    },
  );

  server.registerTool(
    'update_food_entry',
    {
      title: 'Correct a food log entry',
      description:
        'Changes one food log entry that a connected app logged (logged_by_connected_app in list_food_log) in the last 30 days: send entry_id and only the fields that change; null clears an amount. Use this for a wrong amount, name, meal or time instead of logging a "correction" entry. Tell the runner what will change and get their yes first. When the runner gives real figures for an estimate, send them with is_estimate false. Entries the runner logged in Threkir can only be changed there. A name that mentions heart rate is null and cannot be replaced here, and no entry can be given one. Returns the entry, "undo" (the arguments that put it back) and where the day now stands.',
      inputSchema: fromJsonSchema<FoodChanges & { entry_id: string }>(FOOD_UPDATE_SCHEMA),
      annotations: { ...WRITE, destructiveHint: true, idempotentHint: true },
    },
    async (args, ctx) => {
      const auth = connectorAuth(ctx.http?.authInfo);
      const { entry_id, ...fields } = args;
      if (!isUuid(entry_id)) return toolError('"entry_id" is not a food log entry id.');
      if (fields.started_at !== undefined && !isTimestampWithOffset(fields.started_at)) return toolError(BAD_TIME);
      const zone = await zoneOf(auth.token, auth.extra.userId);
      const tz = zone.timeZone;
      const res = await foodWriteCall('changed', () => writes.updateFoodEntry(auth.token, entry_id, foodChanges(fields)));
      if (!res.ok) return toolError(res.refusal);
      const { entry, previous } = res.value;
      const result = {
        entry: foodLogEntry(entry, tz),
        undo: { entry_id: previous.id, started_at: previous.started_at, ...writeEntryOf(previous) },
        day: await dayAfter(auth.token, auth.extra.userId, entry.started_at, zone),
        ...(entry.item_name === null ? { names_note: FOOD_NAME_WITHHELD_NOTE } : {}),
        ...foodNotice([entry, previous]),
      };
      return { content: [{ type: 'text' as const, text: updateFoodText(result) }], structuredContent: result };
    },
  );

  server.registerTool(
    'delete_food_entry',
    {
      title: 'Delete a food log entry',
      description:
        'Deletes one food log entry that a connected app logged (logged_by_connected_app in list_food_log) in the last 30 days, such as a duplicate or a food that was not eaten. Ask the runner first. To fix an amount, use update_food_entry; never log a "correction" entry to cancel one out. Entries the runner logged in Threkir can only be deleted there. Returns the entry, "undo" (the log_food arguments that log it again, with a request_id of their own: send them unchanged, and a retry cannot log the entry twice; the entry logged again keeps the product the food came from) and where the day now stands. If the reply to a delete was lost, call it again: within a day it returns the same entry and the same undo, with "repeated" true. "restorable_until" is the time until which the runner can restore the entry under Recently deleted in Threkir, or null when it is not kept there.',
      inputSchema: fromJsonSchema<{ entry_id: string }>(FOOD_DELETE_SCHEMA),
      annotations: { ...WRITE, destructiveHint: true, idempotentHint: true },
    },
    async (args, ctx) => {
      const auth = connectorAuth(ctx.http?.authInfo);
      if (!isUuid(args.entry_id)) return toolError('"entry_id" is not a food log entry id.');
      const zone = await zoneOf(auth.token, auth.extra.userId);
      const tz = zone.timeZone;
      const res = await foodWriteCall('deleted', () => writes.deleteFoodEntry(auth.token, args.entry_id));
      if (!res.ok) return toolError(res.refusal);
      const { deleted, repeated, restorable_until } = res.value;
      const result = {
        deleted: foodLogEntry(deleted, tz),
        repeated,
        undo: { started_at: deleted.started_at, request_id: undoRequestId(deleted.id), entries: [writeEntryOf(deleted)] },
        restorable_until,
        day: await dayAfter(auth.token, auth.extra.userId, deleted.started_at, zone),
        ...(deleted.item_name === null
          ? { names_note: restorable_until === null ? `${FOOD_NAME_WITHHELD_NOTE} ${FOOD_UNDO_ONE_DAY_NOTE}` : FOOD_NAME_WITHHELD_NOTE }
          : {}),
        ...foodNotice([deleted]),
      };
      return { content: [{ type: 'text' as const, text: deleteFoodText(result) }], structuredContent: result };
    },
  );
}

export const BAD_TIME = '"started_at" must be an ISO 8601 date and time with its offset, e.g. 2026-12-18T07:30:00-05:00.';

export async function foodWriteCall<T>(
  verb: 'logged' | 'changed' | 'deleted',
  run: () => Promise<T>,
): Promise<{ ok: true; value: T } | { ok: false; refusal: string }> {
  try {
    return { ok: true, value: await run() };
  } catch (err) {
    const refusal = foodWriteErrorText(err, verb);
    if (refusal === null) throw err;
    return { ok: false, refusal };
  }
}
