/**
 * The plan `tests-e2e/plans/plan-auto-adjust.spec.ts` seeds, kept apart from
 * the spec so `plan-auto-adjust-seed.test.ts` can run the real engine over the
 * same weeks and pin what the page will be handed.
 */

export type SeedKind = 'easy' | 'tempo' | 'long';

export interface SeedWorkout {
	/// Days from the first day of the workout's own plan week.
	day: number;
	kind: SeedKind;
	metres: number;
	done?: boolean;
}

/// The plan's first day, in days from today: today is the third day of week 1.
export const MISSED_LONG_START = -9;
export const SEED_WEEKS = 4;
export const SEED_WEEK_VOLUME_M = 24000;

/// Week 0 is done. In week 1 the 14 km long run two days ago was missed and
/// yesterday's easy run was done. Week 2 holds the next long run, 12 km, and
/// a 6 km easy run that can pay for stretching it.
export function missedLongRunWeek(index: number): SeedWorkout[] {
	if (index === 0) {
		return [
			{ day: 0, kind: 'easy', metres: 6000, done: true },
			{ day: 2, kind: 'tempo', metres: 6000, done: true },
			{ day: 5, kind: 'long', metres: 12000, done: true }
		];
	}
	if (index === 1) {
		return [
			{ day: 0, kind: 'long', metres: 14000 },
			{ day: 1, kind: 'easy', metres: 6000, done: true },
			{ day: 4, kind: 'tempo', metres: 6000 }
		];
	}
	return [
		{ day: 0, kind: 'easy', metres: 6000 },
		{ day: 2, kind: 'tempo', metres: 6000 },
		{ day: 5, kind: 'long', metres: 12000 }
	];
}

/// What `autoAdjustPlan` returns for that plan, as the spec reads it back:
/// the next long run stretched by the 15% cap and the same week's easy run
/// paying for it, metre for metre.
export const MISSED_LONG_EXPECTED = {
	trigger: 'missed_long_run',
	weekIndex: 2,
	/// The occurrence is the missed long run's own week, not the week changed.
	missedWeekIndex: 1,
	long: { week: 2, day: 5, before: 12000, after: 13800 },
	easy: { week: 2, day: 0, before: 6000, after: 4200 }
} as const;

/// The same plan after its next long run was changed to 12.5 km on another
/// device between the page's read and its apply: the first apply is stale,
/// and the engine's second result stretches from the new distance up to the
/// missed 14 km, which is under the 15% cap.
export const STALE_RETRY_EXPECTED = {
	longChangedTo: 12500,
	longAfter: 14000,
	easyAfter: 4500
} as const;
