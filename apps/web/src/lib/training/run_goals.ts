/// The runner's goals as the server stores them (decisions § 3112). Shared
/// with the mobile twin (apps/mobile_android/lib/run_goals.dart); keep the two
/// in lockstep: algorithm, edge cases, outputs, and test counts must match.
///
/// Two universal settings hold them, so web, the phone and the Claude
/// connector read and write the same values:
///
/// - `weekly_mileage_goal_m`: the weekly distance goal, in metres. The one
///   home for that number.
/// - `run_goals`: every other goal, an object keyed by goal id. Its reserved
///   `weekly` entry holds what else the weekly distance goal carries (a title,
///   a time, pace or run-count target) and never a distance.
///
/// Writes are deltas naming only the goals they touch: `merge_my_settings` and
/// both clients' `applyPrefsChanges` merge `run_goals` goal by goal, so a
/// device holding yesterday's goals cannot drop one added today.

import type { JsonObject } from '../types';
import { RUN_GOALS_KEY } from '../settings/settings_cache';
import { WEEKLY_GOAL_KEY } from '../settings/weekly_goal';
import type { GoalPeriod, RunGoal } from './goals';

export { RUN_GOALS_KEY };
export const WEEKLY_GOAL_ID = 'weekly';

function positive(v: unknown): number | undefined {
	return typeof v === 'number' && Number.isFinite(v) && v > 0 ? v : undefined;
}

function asObject(v: unknown): JsonObject | null {
	return v !== null && typeof v === 'object' && !Array.isArray(v) ? (v as JsonObject) : null;
}

function isMeasurable(g: RunGoal): boolean {
	return [g.distanceMetres, g.timeSeconds, g.paceSecPerKm, g.runCount].some(
		(v) => positive(v) !== undefined,
	);
}

/// A goal as `run_goals` stores it, without its id (the map's key).
export function goalToEntry(g: RunGoal): JsonObject {
	const e: JsonObject = { period: g.period };
	if (g.title) e.title = g.title;
	const distance = positive(g.distanceMetres);
	const time = positive(g.timeSeconds);
	const pace = positive(g.paceSecPerKm);
	const count = positive(g.runCount);
	if (distance !== undefined) e.distance_m = distance;
	if (time !== undefined) e.time_s = time;
	if (pace !== undefined) e.pace_s_per_km = pace;
	if (count !== undefined) e.run_count = count;
	return e;
}

/// One stored entry as a goal, or null when it is not one: not an object, an
/// unknown period, or no target.
export function goalFromEntry(id: string, value: unknown): RunGoal | null {
	const e = asObject(value);
	if (e === null || (e.period !== 'week' && e.period !== 'month')) return null;
	const g: RunGoal = { id, period: e.period as GoalPeriod };
	if (typeof e.title === 'string' && e.title) g.title = e.title;
	const distance = positive(e.distance_m);
	const time = positive(e.time_s);
	const pace = positive(e.pace_s_per_km);
	const count = positive(e.run_count);
	if (distance !== undefined) g.distanceMetres = distance;
	if (time !== undefined) g.timeSeconds = time;
	if (pace !== undefined) g.paceSecPerKm = pace;
	if (count !== undefined) g.runCount = count;
	return isMeasurable(g) ? g : null;
}

/// Every goal in a universal settings bag: the weekly distance goal first,
/// then weekly goals, then monthly ones, each by id, so every device lists
/// them in the same order.
export function goalsFromBag(bag: JsonObject): RunGoal[] {
	const weeklyMetres = positive(bag[WEEKLY_GOAL_KEY]);
	const out: RunGoal[] = [];
	for (const [id, value] of Object.entries(asObject(bag[RUN_GOALS_KEY]) ?? {})) {
		if (id === WEEKLY_GOAL_ID) continue;
		const g = goalFromEntry(id, value);
		if (g !== null) out.push(g);
	}
	out.sort((a, b) =>
		a.period !== b.period ? (a.period === 'week' ? -1 : 1) : a.id < b.id ? -1 : a.id > b.id ? 1 : 0,
	);
	const extras = goalFromEntry(WEEKLY_GOAL_ID, {
		...(asObject(asObject(bag[RUN_GOALS_KEY])?.[WEEKLY_GOAL_ID]) ?? {}),
		period: 'week',
		distance_m: weeklyMetres ?? null,
	});
	return extras === null ? out : [extras, ...out];
}

/// What the weekly distance goal carries besides its distance, or null.
function weeklyExtras(g: RunGoal): JsonObject | null {
	const e = goalToEntry({ ...g, period: 'week', distanceMetres: undefined });
	return Object.keys(e).length > 1 ? e : null;
}

/// The settings change that saves `goal` over `bag`. A goal with no target is
/// removed. The first weekly goal with a distance becomes the weekly distance
/// goal; the weekly distance goal edited into anything else moves to `newId`.
export function goalSaveChanges(goal: RunGoal, bag: JsonObject, newId: string): JsonObject {
	if (!isMeasurable(goal)) return goalRemoveChanges(goal.id);
	const distance = positive(goal.distanceMetres);
	const isWeeklyDistance = goal.period === 'week' && distance !== undefined;
	const held = goalsFromBag(bag).find((g) => g.id === WEEKLY_GOAL_ID);

	if (goal.id === WEEKLY_GOAL_ID) {
		if (isWeeklyDistance) {
			return {
				[WEEKLY_GOAL_KEY]: Math.round(distance),
				[RUN_GOALS_KEY]: { [WEEKLY_GOAL_ID]: weeklyExtras(goal) },
			};
		}
		return {
			[WEEKLY_GOAL_KEY]: null,
			[RUN_GOALS_KEY]: { [WEEKLY_GOAL_ID]: null, [newId]: goalToEntry(goal) },
		};
	}
	if (isWeeklyDistance && held?.distanceMetres === undefined) {
		const goals: JsonObject = { [goal.id]: null, [WEEKLY_GOAL_ID]: weeklyExtras(goal) };
		if (held !== undefined) goals[newId] = goalToEntry(held);
		return { [WEEKLY_GOAL_KEY]: Math.round(distance), [RUN_GOALS_KEY]: goals };
	}
	return { [RUN_GOALS_KEY]: { [goal.id]: goalToEntry(goal) } };
}

export function goalRemoveChanges(id: string): JsonObject {
	return id === WEEKLY_GOAL_ID
		? { [WEEKLY_GOAL_KEY]: null, [RUN_GOALS_KEY]: { [WEEKLY_GOAL_ID]: null } }
		: { [RUN_GOALS_KEY]: { [id]: null } };
}

function sameTargets(a: RunGoal, b: RunGoal): boolean {
	return (
		a.period === b.period &&
		positive(a.distanceMetres) === positive(b.distanceMetres) &&
		positive(a.timeSeconds) === positive(b.timeSeconds) &&
		positive(a.paceSecPerKm) === positive(b.paceSecPerKm) &&
		positive(a.runCount) === positive(b.runCount)
	);
}

/// The one-time change that moves goals kept only on this device into `bag`,
/// which must be the server's copy; null when the server lacks none of them.
/// The server's value always wins over this device's, and nothing is dropped:
///
/// - a weekly distance goal fills an unset `weekly_mileage_goal_m`. When the
///   server has another figure, `weeklyIsCopy` says whether this device's was
///   only ever a copy of that setting (the phone), so the old figure goes, or
///   a goal of its own (web), so it is kept as a second one;
/// - a goal the server already holds, by id or by the same targets, is left.
export function goalMigrationChanges(
	local: readonly RunGoal[],
	bag: JsonObject,
	opts: { weeklyIsCopy: boolean },
): JsonObject | null {
	const held = goalsFromBag(bag);
	const goals: JsonObject = {};
	let weekly: number | undefined;
	let weeklySeen = false;
	for (const g of local) {
		const distance = positive(g.distanceMetres);
		const isFirstWeekly = g.period === 'week' && distance !== undefined && !weeklySeen;
		if (isFirstWeekly) weeklySeen = true;
		if (!isMeasurable(g) || held.some((h) => h.id === g.id || sameTargets(h, g))) continue;
		if (isFirstWeekly) {
			const current = positive(bag[WEEKLY_GOAL_KEY]);
			if (current === undefined) weekly = Math.round(distance);
			if (current === undefined || opts.weeklyIsCopy || current === Math.round(distance)) {
				const extras = weeklyExtras(g);
				const taken = asObject(bag[RUN_GOALS_KEY])?.[WEEKLY_GOAL_ID];
				if (extras !== null && (taken === undefined || taken === null)) goals[WEEKLY_GOAL_ID] = extras;
				continue;
			}
		}
		goals[g.id] = goalToEntry(g);
		held.push(g);
	}
	const changes: JsonObject = {};
	if (weekly !== undefined) changes[WEEKLY_GOAL_KEY] = weekly;
	if (Object.keys(goals).length > 0) changes[RUN_GOALS_KEY] = goals;
	return Object.keys(changes).length > 0 ? changes : null;
}
