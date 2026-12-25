/**
 * The day's exercise as the nutrition pages read it: the calories it adds to
 * the eat-to goal, the active minutes behind the hydration goal, and whether
 * the day counts as a training day for a plan's training-day targets.
 *
 * A day whose runs or lifts could not be read is `known: false`, never a day
 * with no exercise: the goal would otherwise read lower than it is with
 * nothing to say so (decisions § 3322).
 */

import { isPlausibleRunDuration } from '../runs/run_duration';
import { exerciseCaloriesForDay } from './exercise_calories';
import { prescribedTargets, type PlanTargets, type PrescribedDay } from './meal_plan';

export interface DayRunsRead {
	runs: { distance_m: number | null; duration_s?: number | null }[];
	error: Error | null;
}

export interface DayGymRead {
	workouts: { duration_s: number | null; metadata?: unknown }[];
	error: Error | null;
}

export type DayExercise =
	| { known: true; kcal: number; minutes: number; trainingDay: boolean }
	| { known: false; error: Error };

export function dayExercise(input: {
	runs: DayRunsRead;
	gym: DayGymRead;
	weightKg: number | null;
}): DayExercise {
	const error = input.runs.error ?? input.gym.error;
	if (error !== null) return { known: false, error };
	const runs = input.runs.runs;
	const workouts = input.gym.workouts;
	const kcal = exerciseCaloriesForDay({
		runs: runs.map((r) => ({ distanceM: r.distance_m })),
		gymSessions: workouts.map((w) => ({ durationS: w.duration_s, metadata: w.metadata })),
		weightKg: input.weightKg,
	});
	const activeSeconds =
		runs.reduce((s, r) => {
			const d = r.duration_s ?? 0;
			return s + (isPlausibleRunDuration(d) ? d : 0);
		}, 0) + workouts.reduce((s, w) => s + (w.duration_s ?? 0), 0);
	return {
		known: true,
		kcal,
		minutes: Math.round(activeSeconds / 60),
		trainingDay: runs.length + workouts.length > 0,
	};
}

export interface PlanDayTargets {
	/// What the rings and budgets draw. Calories or carbs are null when the
	/// plan sets a different figure for a training day and the day's workouts
	/// could not be read, so neither figure can be called the day's.
	targets: {
		calories: number | null;
		proteinG: number | null;
		carbsG: number | null;
		fatG: number | null;
	};
	/// What the day may be scored against: null when a target is withheld,
	/// because the day's verdict rests on every prescribed macro.
	judged: PrescribedDay | null;
	withheld: boolean;
}

/// The plan's targets for a day whose training status is `trainingDay`, null
/// meaning the day's workouts could not be read. Null when the plan has no
/// calorie target to prescribe, as `prescribedTargets` is.
export function planDayTargets(plan: PlanTargets, trainingDay: boolean | null): PlanDayTargets | null {
	if (trainingDay !== null) {
		const judged = prescribedTargets(plan, trainingDay);
		if (judged === null) return null;
		const { calories, proteinG, carbsG, fatG } = judged;
		return { targets: { calories, proteinG, carbsG, fatG }, judged, withheld: false };
	}
	const rest = prescribedTargets(plan, false);
	const training = prescribedTargets(plan, true);
	if (rest === null || training === null) return null;
	const calories = rest.calories === training.calories ? rest.calories : null;
	const carbsG = rest.carbsG === training.carbsG ? rest.carbsG : null;
	const withheld = calories !== rest.calories || carbsG !== rest.carbsG;
	return {
		targets: { calories, proteinG: rest.proteinG, carbsG, fatG: rest.fatG },
		judged: withheld ? null : rest,
		withheld,
	};
}
