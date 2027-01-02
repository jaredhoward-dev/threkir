import { test } from 'node:test';
import assert from 'node:assert/strict';

import { autoAdjustKey, autoAdjustPlan } from '../../src/lib/training/plan_auto_adjust';
import { shiftIsoDate } from '../../src/lib/training/plan_bulk_ops';
import { buildReplanWeeks } from '../../src/lib/training/plan_nudges';
import { MAKE_UP_MAX_INCREASE } from '../../src/lib/training/plan_replan';
import { EASY_RUN_FLOOR_KM } from '../../src/lib/training/training';
import {
	MISSED_INTERVALS,
	MISSED_INTERVALS_EXPECTED,
	MISSED_INTERVALS_START,
	MISSED_LONG_EXPECTED,
	MISSED_LONG_START,
	SEED_WEEKS,
	SEED_WEEK_VOLUME_M,
	STALE_RETRY_EXPECTED,
	missedIntervalsWeek,
	missedLongRunWeek,
	PAUSE_RETURN_DAYS,
	PAUSE_RETURN_EXPECTED,
	PAUSE_RETURN_START,
	pauseReturnWeek
} from './plan-auto-adjust-seed';

const TODAY = '2026-03-20';
const START = shiftIsoDate(TODAY, MISSED_LONG_START);
const END = shiftIsoDate(START, 7 * SEED_WEEKS - 1);

function id(week: number, day: number): string {
	return `w${week}-d${day}`;
}

/// The engine input the plan page builds for the seeded plan
/// (`buildReplanInput`): the same builder, no runs outside the plan.
function seededWeeks(nextLongMetres?: number) {
	return buildReplanWeeks({
		startDate: START,
		today: TODAY,
		runs: [],
		weeks: Array.from({ length: SEED_WEEKS }, (_, i) => ({
			weekIndex: i,
			phase: 'build',
			targetVolumeM: SEED_WEEK_VOLUME_M,
			workouts: missedLongRunWeek(i).map((w) => ({
				id: id(i, w.day),
				scheduledDate: shiftIsoDate(START, 7 * i + w.day),
				kind: w.kind,
				targetDistanceM:
					nextLongMetres != null && i === MISSED_LONG_EXPECTED.long.week && w.kind === 'long'
						? nextLongMetres
						: w.metres,
				completed: w.done ?? false,
				skipped: false,
				answered: false,
				lengthened: false
			}))
		}))
	});
}

test('the seeded plan gets the long-run make-up the spec expects', () => {
	const result = autoAdjustPlan({ planId: 'plan-1', weeks: seededWeeks(), todayIso: TODAY });
	const e = MISSED_LONG_EXPECTED;
	const longDay = shiftIsoDate(START, 7 * e.long.week + e.long.day);
	const easyDay = shiftIsoDate(START, 7 * e.easy.week + e.easy.day);
	assert.deepEqual(result, {
		trigger: e.trigger,
		weekIndex: e.weekIndex,
		occurrenceKey: autoAdjustKey('plan-1', 'missed_long_run', e.missedWeekIndex),
		changes: [
			{
				workoutId: id(e.long.week, e.long.day),
				reason: 'make_up_long',
				before: { scheduledDate: longDay, kind: 'long', targetDistanceM: e.long.before },
				after: { scheduledDate: longDay, kind: 'long', targetDistanceM: e.long.after }
			},
			{
				workoutId: id(e.easy.week, e.easy.day),
				reason: 'make_up_long',
				before: { scheduledDate: easyDay, kind: 'easy', targetDistanceM: e.easy.before },
				after: { scheduledDate: easyDay, kind: 'easy', targetDistanceM: e.easy.after }
			}
		]
	});
});

test('the expected figures are the engine rules worked out, not copied', () => {
	const e = MISSED_LONG_EXPECTED;
	const missed = missedLongRunWeek(1).find((w) => w.kind === 'long')!.metres;
	const stretch = Math.min(missed, Math.round(e.long.before * (1 + MAKE_UP_MAX_INCREASE))) - e.long.before;
	assert.equal(stretch, 1800);
	assert.equal(e.long.after, e.long.before + stretch);
	assert.equal(e.easy.after, e.easy.before - stretch);
	assert.ok(e.easy.after >= EASY_RUN_FLOOR_KM * 1000);
});

test("the seeded result passes apply_plan_adjustment's refusal rules", () => {
	const result = autoAdjustPlan({ planId: 'plan-1', weeks: seededWeeks(), todayIso: TODAY });
	assert.ok(result);
	assert.ok(result.changes.length >= 1 && result.changes.length <= 20);
	assert.ok(result.occurrenceKey.length >= 1 && result.occurrenceKey.length <= 120);
	let before = 0;
	let after = 0;
	for (const c of result.changes) {
		assert.ok(c.before.scheduledDate >= TODAY, 'a past workout');
		assert.equal(c.after.scheduledDate, c.before.scheduledDate, 'a date move, which must be a swap');
		assert.notEqual(c.before.scheduledDate, END, "the plan's last day");
		assert.notEqual(c.before.kind, 'race');
		assert.notEqual(c.after.kind, 'race');
		const week = Math.floor((Date.parse(c.before.scheduledDate) - Date.parse(START)) / (7 * 86_400_000));
		assert.equal(week, result.weekIndex, "outside the adjustment's plan week");
		before += c.before.targetDistanceM ?? 0;
		after += c.after.targetDistanceM ?? 0;
	}
	assert.ok(after <= before, 'the changes add distance');
});

test('after the next long run changes, the retry stretches from the new distance', () => {
	const s = STALE_RETRY_EXPECTED;
	const result = autoAdjustPlan({ planId: 'plan-1', weeks: seededWeeks(s.longChangedTo), todayIso: TODAY });
	assert.ok(result);
	assert.equal(result.trigger, 'missed_long_run');
	const e = MISSED_LONG_EXPECTED;
	const long = result.changes.find((c) => c.workoutId === id(e.long.week, e.long.day));
	const easy = result.changes.find((c) => c.workoutId === id(e.easy.week, e.easy.day));
	assert.equal(result.changes.length, 2);
	assert.equal(long?.before.targetDistanceM, s.longChangedTo);
	assert.equal(long?.after.targetDistanceM, s.longAfter);
	assert.equal(easy?.after.targetDistanceM, s.easyAfter);
	const missed = missedLongRunWeek(1).find((w) => w.kind === 'long')!.metres;
	const stretch = Math.min(missed, Math.round(s.longChangedTo * (1 + MAKE_UP_MAX_INCREASE))) - s.longChangedTo;
	assert.equal(stretch, 1500);
	assert.equal(s.longAfter, s.longChangedTo + stretch);
	assert.equal(s.easyAfter, e.easy.before - stretch);
});

test('the seeded missed intervals land on today with the repeats that fit', () => {
	const start = shiftIsoDate(TODAY, MISSED_INTERVALS_START);
	const weeks = buildReplanWeeks({
		startDate: start,
		today: TODAY,
		runs: [],
		weeks: Array.from({ length: SEED_WEEKS }, (_, i) => ({
			weekIndex: i,
			phase: 'build',
			targetVolumeM: SEED_WEEK_VOLUME_M,
			workouts: missedIntervalsWeek(i).map((w) => ({
				id: id(i, w.day),
				scheduledDate: shiftIsoDate(start, 7 * i + w.day),
				kind: w.kind,
				targetDistanceM: w.metres,
				completed: w.done ?? false,
				skipped: false,
				answered: false,
				lengthened: false
			}))
		}))
	});
	const result = autoAdjustPlan({
		planId: 'plan-1',
		weeks,
		todayIso: TODAY,
		structures: { [id(0, 1)]: MISSED_INTERVALS }
	});
	const e = MISSED_INTERVALS_EXPECTED;
	assert.deepEqual(result?.changes, [
		{
			workoutId: id(0, e.day),
			reason: 'move_key_session',
			before: { scheduledDate: TODAY, kind: 'easy', targetDistanceM: e.before },
			after: { scheduledDate: TODAY, kind: 'interval', targetDistanceM: e.after },
			structureFrom: id(0, 1)
		}
	]);
});

test('the seeded week back from a pause is eased as the spec reads it', () => {
	const start = shiftIsoDate(TODAY, PAUSE_RETURN_START);
	const seeded = Array.from({ length: SEED_WEEKS }, (_, i) =>
		pauseReturnWeek(i).map((w) => ({ ...w, id: id(i, w.day) }))
	);
	const weeks = buildReplanWeeks({
		startDate: start,
		today: TODAY,
		runs: [],
		weeks: seeded.map((week, i) => ({
			weekIndex: i,
			phase: 'build',
			targetVolumeM: SEED_WEEK_VOLUME_M,
			workouts: week.map((w) => ({
				id: w.id,
				scheduledDate: shiftIsoDate(start, 7 * i + w.day),
				kind: w.kind,
				targetDistanceM: w.metres,
				completed: w.done ?? false,
				skipped: false,
				answered: false,
				lengthened: false
			}))
		}))
	});
	const result = autoAdjustPlan({
		planId: 'plan-1',
		weeks,
		todayIso: TODAY,
		pause: { fromIso: shiftIsoDate(TODAY, -PAUSE_RETURN_DAYS), untilIso: TODAY },
		structures: Object.fromEntries(seeded.flat().map((w) => [w.id, w.steps]))
	});
	assert.equal(result?.trigger, 'pause_return');
	assert.deepEqual(
		result?.changes.map((c) => [c.workoutId, c.after.kind, c.after.targetDistanceM]),
		PAUSE_RETURN_EXPECTED.map((e) => [id(1, e.day), e.kind, e.metres])
	);
});
