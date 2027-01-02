/**
 * The Pro plan that adjusts itself around missed sessions (issue #1753): the
 * client runs `autoAdjustPlan` when the runner opens their plan, and for a Pro
 * runner sends a non-null result to the `apply_plan_adjustment` RPC, which
 * re-checks it against the stored plan before writing. A free runner's client
 * only describes the result. The free re-plan suggestions (`plan_replan.ts`,
 * `plan_adaptive_replan.ts`) are separate and unchanged.
 *
 * Mirrors `apps/mobile_android/lib/plan_auto_adjust.dart` — keep in lockstep.
 */

import { LAYOFF_MIN_DAYS, RETURN_WEEK_SHARE } from './comeback';
import { daysBetweenIso } from './cycle_plan';
import { missedWorkoutAdvice } from './plan_adherence';
import { BREAK_MIN_DAYS } from './plan_break';
import { shiftIsoDate } from './plan_bulk_ops';
import {
	EASE_OFF_SCALE,
	MAKE_UP_MAX_INCREASE,
	recoveryWeekImminent,
	type ReplanWeek,
	type ReplanWorkout,
} from './plan_replan';
import { EASY_RUN_FLOOR_KM } from './training';
import { shorterSession } from './workout_structure';

/// The shortest run of days with no plan workout done that counts as missed
/// days. `BREAK_MIN_DAYS` or more is a break, which the break offer answers.
export const MISSED_DAYS_MIN = 3;

/// One missed session inside the run of days is a missed session, not missed
/// days.
export const MISSED_DAYS_MIN_SESSIONS = 2;

/// `apply_plan_adjustment` takes at most this many changes.
export const AUTO_ADJUST_MAX_CHANGES = 20;

const TAPER_PHASES = new Set(['taper', 'race']);
const QUALITY_KINDS = new Set(['tempo', 'interval', 'marathon_pace']);
const EASY_KINDS = new Set(['easy', 'recovery']);
const FIXED_KINDS = new Set(['rest', 'race', 'walk_run']);
const FLOOR_M = EASY_RUN_FLOOR_KM * 1000;

export type AutoAdjustTrigger = 'missed_session' | 'missed_long_run' | 'missed_days' | 'pause_return';

export type AutoAdjustReason =
	| 'make_up_long'
	| 'move_key_session'
	| 'drop_key_session'
	| 'reduce_after_gap'
	| 'ramp_after_pause';

export interface AutoAdjustWorkoutState {
	/// ISO date (YYYY-MM-DD).
	scheduledDate: string;
	kind: string;
	targetDistanceM: number | null;
}

export interface AutoAdjustChange {
	workoutId: string;
	reason: AutoAdjustReason;
	before: AutoAdjustWorkoutState;
	after: AutoAdjustWorkoutState;
	/// The missed key session this day takes over. The server copies that
	/// session's own paces, heart-rate and effort targets and its steps onto
	/// the day, cutting the steps to a shorter day with the rule used here
	/// (`shorterSession`). The client names the session and never sends the
	/// targets, so it cannot ask for a harder one.
	structureFrom?: string;
	/// The distance a key session was eased to, when its kept repeats add up to
	/// less. The server is sent this one and shortens the stored session to it
	/// again; cutting an already cut distance could lose one more repeat.
	easedToM?: number;
}

export interface AutoAdjustResult {
	trigger: AutoAdjustTrigger;
	/// The plan week the adjustment changed.
	weekIndex: number;
	/// The same missed session must always produce the same key: the server
	/// applies one adjustment per plan and key, so a second open of the app, or
	/// a second device, gets the first one back instead of adjusting again.
	occurrenceKey: string;
	changes: AutoAdjustChange[];
}

export interface AutoAdjustInput {
	planId: string;
	weeks: ReplanWeek[];
	/// ISO today (YYYY-MM-DD) in the runner's time zone.
	todayIso: string;
	/// The pause the runner has just come back from, if any.
	pause?: { fromIso: string; untilIso: string } | null;
	/// False when the week after `pause` must not be eased; its days still do not
	/// count as missed.
	easeReturn?: boolean;
	/// The occurrence keys that already have a `plan_adjustments` row in this
	/// plan, reverted or not. A rule whose key is here proposes nothing.
	handledKeys?: readonly string[];
	/// The missed workouts the runner already answered through the missed
	/// workout prompt ("Let it go" or "Make it up"). They start nothing.
	answeredIds?: readonly string[];
	/// The long runs an adjustment of this plan already stretched, reverted or
	/// not (`stretchedLongIds`). None is stretched again.
	stretchedIds?: readonly string[];
	/// The workouts already eased for this pause (`plan_return_state`). They
	/// are not eased again: whoever changed one since owns it.
	easedIds?: readonly string[];
	/// The stored steps (`plan_workouts.structure`) by workout id. A workout
	/// not in it has none.
	structures?: Readonly<Record<string, unknown>>;
}

/// Type aliases, not interfaces: only an alias gets the implicit index
/// signature the generated `Json` argument of the RPC needs.
export type AutoAdjustWorkoutStateJson = {
	scheduled_date: string;
	kind: string;
	target_distance_m: number | null;
};

export type AutoAdjustChangeJson = {
	workout_id: string;
	reason: AutoAdjustReason;
	before: AutoAdjustWorkoutStateJson;
	after: AutoAdjustWorkoutStateJson;
	structure_from?: string;
};

/// One adjustment per plan, trigger and plan week.
export function autoAdjustKey(planId: string, trigger: AutoAdjustTrigger, weekIndex: number): string {
	return `${trigger}:${planId}:w${weekIndex}`;
}

interface Slot {
	week: ReplanWeek;
	wo: ReplanWorkout;
}

interface Frame {
	planId: string;
	weeks: ReplanWeek[];
	slots: Slot[];
	today: string;
	lastDay: string;
	pause: { fromIso: string; untilIso: string; days: number } | null;
	handled: ReadonlySet<string>;
	answered: ReadonlySet<string>;
	stretched: ReadonlySet<string>;
	eased: ReadonlySet<string>;
	structures: Readonly<Record<string, unknown>>;
	/// The past days a plan workout was done on.
	doneDays: string[];
	firstDay: string;
}

function isTaper(week: ReplanWeek): boolean {
	return TAPER_PHASES.has(week.phase);
}

function isPast(f: Frame, wo: ReplanWorkout): boolean {
	return wo.isPast || wo.scheduledDate < f.today;
}

function inPause(f: Frame, wo: ReplanWorkout): boolean {
	return f.pause != null && wo.scheduledDate >= f.pause.fromIso && wo.scheduledDate <= f.pause.untilIso;
}

function isMissed(f: Frame, wo: ReplanWorkout): boolean {
	return (
		isPast(f, wo) &&
		!wo.completed &&
		!wo.skipped &&
		wo.kind !== 'rest' &&
		wo.kind !== 'race' &&
		!inPause(f, wo) &&
		!f.answered.has(wo.id)
	);
}

function canChange(f: Frame, week: ReplanWeek, wo: ReplanWorkout): boolean {
	return (
		!isPast(f, wo) &&
		!wo.completed &&
		!wo.skipped &&
		!isTaper(week) &&
		wo.kind !== 'race' &&
		wo.scheduledDate !== f.lastDay
	);
}

/// Whether a hard session that still counts sits on the day before or after
/// `dateIso`: a quality session, a long run or a race that was done or is
/// still ahead. A missed or skipped one put no load on the runner.
function hardNear(f: Frame, dateIso: string, ignoreIds: ReadonlySet<string>): boolean {
	const prev = shiftIsoDate(dateIso, -1);
	const next = shiftIsoDate(dateIso, 1);
	for (const { wo } of f.slots) {
		if (wo.scheduledDate !== prev && wo.scheduledDate !== next) continue;
		if (ignoreIds.has(wo.id) || wo.skipped) continue;
		if (isPast(f, wo) && !wo.completed) continue;
		if (QUALITY_KINDS.has(wo.kind) || wo.kind === 'long' || wo.kind === 'race') return true;
	}
	return false;
}

/// The earliest-dated workout that passes; the first in plan order on a tie.
function earliest(workouts: ReplanWorkout[], pass: (wo: ReplanWorkout) => boolean): ReplanWorkout | null {
	let found: ReplanWorkout | null = null;
	for (const wo of workouts) {
		if (!pass(wo)) continue;
		if (found === null || wo.scheduledDate < found.scheduledDate) found = wo;
	}
	return found;
}

/// A distance as the `numeric(10,2)` column holds it. Distances are added and
/// subtracted in whole hundredths of a metre, so a result never carries a
/// floating-point tail and its total is exact.
function toHundredths(metres: number): number {
	return Math.round(metres * 100);
}

function fromHundredths(hundredths: number): number {
	return hundredths / 100;
}

function change(
	wo: ReplanWorkout,
	reason: AutoAdjustReason,
	after: Partial<AutoAdjustWorkoutState>,
	structureFrom?: string,
): AutoAdjustChange {
	const before = { scheduledDate: wo.scheduledDate, kind: wo.kind, targetDistanceM: wo.targetDistanceM };
	const next = { ...before, ...after };
	if (next.targetDistanceM != null && next.targetDistanceM !== before.targetDistanceM) {
		next.targetDistanceM = fromHundredths(toHundredths(next.targetDistanceM));
	}
	const made: AutoAdjustChange = { workoutId: wo.id, reason, before, after: next };
	if (structureFrom != null) made.structureFrom = structureFrom;
	return made;
}

function result(
	trigger: AutoAdjustTrigger,
	weekIndex: number,
	occurrenceKey: string,
	changes: AutoAdjustChange[],
): AutoAdjustResult | null {
	if (changes.length === 0) return null;
	return { trigger, weekIndex, occurrenceKey, changes: changes.slice(0, AUTO_ADJUST_MAX_CHANGES) };
}

/// The stretch of days around `dateIso` with no plan workout done: from the
/// day after the last one done before it (or the plan's first day, or the day
/// after the pause) up to the next one done, or today.
function hole(f: Frame, dateIso: string): { fromIso: string; toIso: string; days: number; missed: number } {
	let before: string | null = null;
	let toIso = f.today;
	for (const d of f.doneDays) {
		if (d < dateIso && (before === null || d > before)) before = d;
		if (d > dateIso && d < toIso) toIso = d;
	}
	let fromIso = before === null ? f.firstDay : shiftIsoDate(before, 1);
	if (f.pause && f.pause.untilIso < dateIso) {
		const afterPause = shiftIsoDate(f.pause.untilIso, 1);
		if (afterPause > fromIso) fromIso = afterPause;
	}
	let missed = 0;
	for (const { wo } of f.slots) {
		if (isMissed(f, wo) && wo.scheduledDate >= fromIso && wo.scheduledDate < toIso) missed++;
	}
	return { fromIso, toIso, days: daysBetweenIso(fromIso, toIso) ?? 0, missed };
}

/// Whether a missed workout sits in a run of missed days. The missed-days
/// rule answers those; they are never made up one by one afterwards.
function inMissedDays(f: Frame, wo: ReplanWorkout): boolean {
	const h = hole(f, wo.scheduledDate);
	return h.days >= MISSED_DAYS_MIN && h.missed >= MISSED_DAYS_MIN_SESSIONS;
}

/// Whether the runner has had missed days, or a pause as long, since a miss.
/// That miss is then let go: nothing is added after a gap.
function gapSince(f: Frame, missedIso: string): boolean {
	if (f.pause && f.pause.days >= MISSED_DAYS_MIN && f.pause.untilIso > missedIso) return true;
	return f.slots.some(({ wo }) => wo.scheduledDate > missedIso && isMissed(f, wo) && inMissedDays(f, wo));
}

function pauseReturn(f: Frame): AutoAdjustResult | null {
	const pause = f.pause;
	if (!pause || pause.days < BREAK_MIN_DAYS) return null;
	const week = f.weeks.find((w) => w.workouts.some((wo) => wo.scheduledDate >= pause.untilIso));
	if (!week || isTaper(week)) return null;
	const key = autoAdjustKey(f.planId, 'pause_return', week.weekIndex);
	if (f.handled.has(key)) return null;
	const factor = pause.days >= LAYOFF_MIN_DAYS ? RETURN_WEEK_SHARE : EASE_OFF_SCALE;
	const lastEased = shiftIsoDate(pause.untilIso, 6);
	const changes: AutoAdjustChange[] = [];
	for (const { week: w, wo } of f.slots) {
		if (wo.scheduledDate < pause.untilIso || wo.scheduledDate > lastEased) continue;
		if (!canChange(f, w, wo) || FIXED_KINDS.has(wo.kind) || f.eased.has(wo.id)) continue;
		const target = wo.targetDistanceM ?? 0;
		if (target <= FLOOR_M) continue;
		const eased = Math.max(FLOOR_M, Math.floor((target * factor) / 100) * 100);
		if (eased >= target) continue;
		if (!QUALITY_KINDS.has(wo.kind)) {
			changes.push(change(wo, 'ramp_after_pause', { targetDistanceM: eased }));
			continue;
		}
		const session = shorterSession(f.structures[wo.id], target, eased);
		const made = change(
			wo,
			'ramp_after_pause',
			session ? { targetDistanceM: session.distanceM } : { kind: 'easy', targetDistanceM: eased },
		);
		if (session && session.distanceM !== eased) made.easedToM = eased;
		changes.push(made);
	}
	return result('pause_return', week.weekIndex, key, changes);
}

function missedDays(f: Frame, cur: ReplanWeek): AutoAdjustResult | null {
	if (isTaper(cur)) return null;
	const key = autoAdjustKey(f.planId, 'missed_days', cur.weekIndex);
	if (f.handled.has(key)) return null;
	const ahead = cur.workouts.filter((wo) => canChange(f, cur, wo) && wo.kind !== 'rest');
	const changes: AutoAdjustChange[] = [];

	const backToday = f.slots.some(({ wo }) => wo.scheduledDate === f.today && wo.completed);
	const firstBack = backToday ? null : earliest(ahead, () => true);
	if (firstBack && QUALITY_KINDS.has(firstBack.kind)) {
		const partner = earliest(
			ahead,
			(wo) =>
				wo.scheduledDate > firstBack.scheduledDate &&
				EASY_KINDS.has(wo.kind) &&
				!hardNear(f, wo.scheduledDate, new Set([firstBack.id, wo.id])),
		);
		if (partner) {
			changes.push(change(firstBack, 'move_key_session', { scheduledDate: partner.scheduledDate }));
			changes.push(change(partner, 'move_key_session', { scheduledDate: firstBack.scheduledDate }));
		} else {
			changes.push(change(firstBack, 'drop_key_session', { kind: 'easy' }));
		}
	}

	let lastDoneLong: ReplanWorkout | null = null;
	for (const { wo } of f.slots) {
		if (wo.kind !== 'long' || !wo.completed) continue;
		if (lastDoneLong === null || wo.scheduledDate > lastDoneLong.scheduledDate) lastDoneLong = wo;
	}
	const held = lastDoneLong?.targetDistanceM ?? 0;
	const long = earliest(ahead, (wo) => wo.kind === 'long');
	if (long && held > 0 && (long.targetDistanceM ?? 0) > held) {
		changes.push(change(long, 'reduce_after_gap', { targetDistanceM: held }));
	}
	return result('missed_days', cur.weekIndex, key, changes);
}

function missedLongRun(f: Frame, cur: ReplanWeek): AutoAdjustResult | null {
	let lastLongDone = '';
	for (const { wo } of f.slots) {
		if (wo.kind === 'long' && wo.completed && wo.scheduledDate > lastLongDone) {
			lastLongDone = wo.scheduledDate;
		}
	}
	let latest = '';
	let latestMakesUp = false;
	let missed: ReplanWorkout | null = null;
	let key = '';
	for (let i = 0; i < f.weeks.length; i++) {
		const week = f.weeks[i];
		if (week.weekIndex < cur.weekIndex - 1) continue;
		for (const wo of week.workouts) {
			if (wo.kind !== 'long' || !isMissed(f, wo) || inMissedDays(f, wo)) continue;
			if (wo.scheduledDate < lastLongDone) continue;
			const makesUp =
				missedWorkoutAdvice({
					kind: 'long',
					isTaper: isTaper(week),
					recoveryWeekImminent: recoveryWeekImminent(f.weeks, i),
				}).recommendation === 'make_up';
			if (wo.scheduledDate > latest) {
				latest = wo.scheduledDate;
				latestMakesUp = makesUp;
			}
			const weekKey = autoAdjustKey(f.planId, 'missed_long_run', week.weekIndex);
			if (!makesUp || f.handled.has(weekKey) || gapSince(f, wo.scheduledDate)) continue;
			if (missed !== null && (wo.targetDistanceM ?? 0) <= (missed.targetDistanceM ?? 0)) continue;
			missed = wo;
			key = weekKey;
		}
	}
	if (!missed || !latestMakesUp) return null;

	let next: Slot | null = null;
	for (const slot of f.slots) {
		const { week, wo } = slot;
		if (wo.kind !== 'long' || !canChange(f, week, wo) || !((wo.targetDistanceM ?? 0) > 0)) continue;
		if (next === null || wo.scheduledDate < next.wo.scheduledDate) next = slot;
	}
	if (!next || f.stretched.has(next.wo.id)) return null;

	const planned = next.wo.targetDistanceM ?? 0;
	const plannedHundredths = toHundredths(planned);
	const capHundredths = Math.round(planned * (1 + MAKE_UP_MAX_INCREASE)) * 100;
	const want = Math.min(toHundredths(missed.targetDistanceM ?? 0), capHundredths) - plannedHundredths;
	if (!(want > 0)) return null;

	const floorHundredths = toHundredths(FLOOR_M);
	let left = want;
	const paidBy: AutoAdjustChange[] = [];
	for (const wo of next.week.workouts) {
		if (!(left > 0)) break;
		if (!canChange(f, next.week, wo) || !EASY_KINDS.has(wo.kind)) continue;
		const target = toHundredths(wo.targetDistanceM ?? 0);
		if (target <= floorHundredths) continue;
		const take = Math.min(target - floorHundredths, left);
		left -= take;
		paidBy.push(change(wo, 'make_up_long', { targetDistanceM: fromHundredths(target - take) }));
	}
	const paid = want - left;
	if (!(paid > 0)) return null;
	return result('missed_long_run', next.week.weekIndex, key, [
		change(next.wo, 'make_up_long', { targetDistanceM: fromHundredths(plannedHundredths + paid) }),
		...paidBy,
	]);
}

function missedSession(f: Frame, cur: ReplanWeek): AutoAdjustResult | null {
	if (isTaper(cur)) return null;
	const key = autoAdjustKey(f.planId, 'missed_session', cur.weekIndex);
	if (f.handled.has(key)) return null;
	let missed: ReplanWorkout | null = null;
	for (const wo of cur.workouts) {
		if (!QUALITY_KINDS.has(wo.kind) || !isMissed(f, wo) || inMissedDays(f, wo)) continue;
		if (missed === null || wo.scheduledDate > missed.scheduledDate) missed = wo;
	}
	if (!missed || gapSince(f, missed.scheduledDate)) return null;
	const { id, kind, targetDistanceM } = missed;
	const fit = (wo: ReplanWorkout) => shorterSession(f.structures[id], targetDistanceM, wo.targetDistanceM ?? 0);
	const day = earliest(
		cur.workouts,
		(wo) =>
			canChange(f, cur, wo) &&
			wo.kind === 'easy' &&
			!hardNear(f, wo.scheduledDate, new Set<string>()) &&
			fit(wo) !== null,
	);
	const session = day && fit(day);
	if (!session) return null;
	return result('missed_session', cur.weekIndex, key, [
		change(day, 'move_key_session', { kind, targetDistanceM: session.distanceM }, id),
	]);
}

/// At most one adjustment, or null when the plan stands as it is. The rules,
/// and what each one rests on, are in `docs/features/plan_auto_adjust.md`.
/// Every result keeps these: nothing past, done, skipped, in a taper or race
/// week, of kind `race` or on the plan's last day changes; the distances
/// after, at two decimal places, never add up to more than before; a date
/// only changes as a swap of two workouts of one plan week; and a rest day
/// never becomes a session.
export function autoAdjustPlan(input: AutoAdjustInput): AutoAdjustResult | null {
	const weeks = [...input.weeks].sort((a, b) => a.weekIndex - b.weekIndex);
	const slots: Slot[] = [];
	for (const week of weeks) for (const wo of week.workouts) slots.push({ week, wo });
	if (slots.length === 0) return null;

	let firstDay = slots[0].wo.scheduledDate;
	let lastDay = firstDay;
	for (const { wo } of slots) {
		if (wo.scheduledDate < firstDay) firstDay = wo.scheduledDate;
		if (wo.scheduledDate > lastDay) lastDay = wo.scheduledDate;
	}

	const pauseDays = input.pause ? daysBetweenIso(input.pause.fromIso, input.pause.untilIso) : null;
	const f: Frame = {
		planId: input.planId,
		weeks,
		slots,
		today: input.todayIso,
		lastDay,
		pause:
			input.pause && pauseDays != null && pauseDays >= 0
				? { fromIso: input.pause.fromIso, untilIso: input.pause.untilIso, days: pauseDays }
				: null,
		handled: new Set(input.handledKeys ?? []),
		answered: new Set(input.answeredIds ?? []),
		stretched: new Set(input.stretchedIds ?? []),
		eased: new Set(input.easedIds ?? []),
		structures: input.structures ?? {},
		doneDays: [],
		firstDay,
	};
	for (const { wo } of slots) if (isPast(f, wo) && wo.completed) f.doneDays.push(wo.scheduledDate);

	const back = input.easeReturn === false ? null : pauseReturn(f);
	if (back) return back;

	const gap = hole(f, f.today);
	if (gap.days >= BREAK_MIN_DAYS && gap.missed > 0) return null;

	const cur = weeks.find((w) => w.workouts.some((wo) => !isPast(f, wo)));
	if (!cur) return null;

	if (gap.days >= MISSED_DAYS_MIN && gap.missed >= MISSED_DAYS_MIN_SESSIONS) return missedDays(f, cur);
	return missedLongRun(f, cur) ?? missedSession(f, cur);
}

function stateJson(state: AutoAdjustWorkoutState): AutoAdjustWorkoutStateJson {
	return {
		scheduled_date: state.scheduledDate,
		kind: state.kind,
		target_distance_m: state.targetDistanceM,
	};
}

/// `p_changes` of `apply_plan_adjustment`.
export function autoAdjustChangesJson(result: AutoAdjustResult): AutoAdjustChangeJson[] {
	return result.changes.map((c) => ({
		workout_id: c.workoutId,
		reason: c.reason,
		before: stateJson(c.before),
		after: stateJson(c.easedToM != null ? { ...c.after, targetDistanceM: c.easedToM } : c.after),
		...(c.structureFrom != null ? { structure_from: c.structureFrom } : {}),
	}));
}
