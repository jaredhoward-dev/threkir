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
