// What `plan_workouts.structure` may hold. The database refuses the same
// shapes with the same words (`private.workout_structure_error`, decisions
// § 3111); this copy lets a screen read an older row without failing on it.
//
// Parity pair with apps/mobile_android/lib/workout_structure.dart — keep in
// lockstep (docs/architecture/parity_pairs.md). Shared cases:
// fixtures/workout_structure_cases.json.

import { type WorkoutKind, type WorkoutStructure } from './training.ts';

export const STEP_DISTANCE_MAX_M = 1_000_000;
export const STEP_DURATION_MAX_S = 65_535;
export const STEP_PACE_MIN_S = 120;
export const STEP_PACE_MAX_S = 5_940;
export const REPS_MAX = 200;

const PARTS = ['warmup', 'repeats', 'steady', 'cooldown'] as const;
const FIELDS: Record<(typeof PARTS)[number], readonly string[]> = {
	warmup: ['distance_m', 'duration_s', 'pace'],
	repeats: [
		'count',
		'distance_m',
		'duration_s',
		'pace_sec_per_km',
		'recovery_distance_m',
		'recovery_duration_s',
		'recovery_pace'
	],
	steady: ['distance_m', 'duration_s', 'pace_sec_per_km'],
	cooldown: ['distance_m', 'duration_s', 'pace']
};
const RECOVERY_PACES = ['easy', 'jog', 'walk'];

type Bag = Record<string, unknown>;

function isBag(v: unknown): v is Bag {
	return v !== null && typeof v === 'object' && !Array.isArray(v);
}

// An older spelling of a repeats block, `{count, rep: {…}, recovery: {…}}`,
// that the phone's runner has always read and no writer produces. Read as the
// flat form every screen shows; refused on a new write.
function flatRepeats(structure: Bag): Bag {
	const r = structure.repeats;
	if (!isBag(r) || !isBag(r.rep)) return structure;
	const rest = isBag(r.recovery) ? r.recovery : {};
	const flat: Bag = {
		count: r.count,
		distance_m: r.rep.distance_m,
		duration_s: r.rep.duration_s,
		pace_sec_per_km: r.rep.pace_sec_per_km,
		recovery_distance_m: rest.distance_m,
		recovery_duration_s: rest.duration_s,
		recovery_pace: rest.pace
	};
	for (const k of Object.keys(flat)) if (flat[k] == null) delete flat[k];
	return { ...structure, repeats: flat };
}

function unknownKey(bag: Bag, known: readonly string[]): string | null {
	return (
		Object.keys(bag)
			.filter((k) => !known.includes(k))
			.sort()[0] ?? null
	);
}

function numberError(
	bag: Bag,
	part: string,
	key: string,
	min: number,
	max: number,
	whole = false
): string | null {
	const v = bag[key];
	if (v == null) return null;
	if (typeof v === 'number' && v >= min && v <= max && (!whole || Number.isInteger(v))) return null;
	return `${part}.${key} must be a ${whole ? 'whole ' : ''}number from ${min} to ${max}`;
}

function partError(part: (typeof PARTS)[number], v: unknown, stored: boolean): string | null {
	if (!isBag(v)) return `${part} must be an object`;
	if (!stored) {
		const extra = unknownKey(v, FIELDS[part]);
		if (extra != null) return `${part} has an unknown field "${extra}"`;
	}
	const own =
		numberError(v, part, 'distance_m', 1, STEP_DISTANCE_MAX_M) ??
		numberError(v, part, 'duration_s', 1, STEP_DURATION_MAX_S, true);
	if (own != null) return own;
	if (part === 'repeats') {
		if (v.count == null) return 'repeats needs a count';
		const reps =
			numberError(v, part, 'count', 1, REPS_MAX, true) ??
			numberError(v, part, 'recovery_distance_m', 0, STEP_DISTANCE_MAX_M) ??
			numberError(v, part, 'recovery_duration_s', 0, STEP_DURATION_MAX_S, true);
		if (reps != null) return reps;
		const word = v.recovery_pace;
		if (word != null && !(typeof word === 'string' && (stored || RECOVERY_PACES.includes(word)))) {
			return 'repeats.recovery_pace must be one of easy, jog, walk';
		}
	}
	if (part === 'repeats' || part === 'steady') {
		const pace = numberError(v, part, 'pace_sec_per_km', STEP_PACE_MIN_S, STEP_PACE_MAX_S);
		if (pace != null) return pace;
	} else if (v.pace != null && !(typeof v.pace === 'string' && (stored || v.pace === 'easy'))) {
		return `${part}.pace must be easy`;
	}
	if (v.distance_m == null && v.duration_s == null) return `${part} needs a distance or a duration`;
	return null;
}

/// Null when `structure` is a set of steps every client can run, else a plain
/// reason. `stored` reads a row already in the table: a word or a field this
/// version doesn't know is left for the screen to show as unknown, while
/// anything that can't be run is still refused.
export function workoutStructureError(
	structure: unknown,
	{ stored = false }: { stored?: boolean } = {}
): string | null {
	if (structure == null) return null;
	if (!isBag(structure)) return 'workout steps must be an object';
	if (!stored) {
		const extra = unknownKey(structure, PARTS);
		if (extra != null) return `workout steps have an unknown part "${extra}"`;
	}
	const steps = stored ? flatRepeats(structure) : structure;
	if (PARTS.every((p) => steps[p] == null)) return 'workout steps are empty';
	for (const part of PARTS) {
		if (steps[part] == null) continue;
		const error = partError(part, steps[part], stored);
		if (error != null) return error;
	}
	return null;
}

/// The stored steps when they can be run, else null, so the screen falls
/// back to the workout's plain targets.
export function readWorkoutStructure(structure: unknown): WorkoutStructure | null {
	if (!isBag(structure) || workoutStructureError(structure, { stored: true }) != null) return null;
	return flatRepeats(structure) as WorkoutStructure;
}

/// A pace word of a stored step that no client can turn into a pace, or null.
export function unknownPaceWord(word: unknown): string | null {
	return typeof word === 'string' && !RECOVERY_PACES.includes(word) ? word : null;
}

/// Kinds run as one steady effort, which never carry steps.
export function kindTakesSteps(kind: WorkoutKind | string): boolean {
	return !['easy', 'long', 'recovery', 'rest'].includes(kind);
}

/// What a workout's steps become when its kind or target distance is changed
/// on a form that doesn't show the steps. A new kind clears them. A new
/// distance is taken up by the steady part when the steps are measured by
/// distance and hold no reps; any other steps would contradict it, so they
/// are cleared. An emptied distance contradicts nothing.
export function structureAfterTargetEdit(
	structure: unknown,
	from: { kind: string; distanceM: number | null },
	to: { kind: string; distanceM: number | null }
): WorkoutStructure | null {
	const s = readWorkoutStructure(structure);
	if (s == null || to.kind !== from.kind || !kindTakesSteps(to.kind)) return null;
	if (to.distanceM == null || to.distanceM === from.distanceM) return s;
	const steady = s.steady?.distance_m;
	if (s.repeats != null || s.steady == null || steady == null) return null;
	const ends = [s.warmup, s.cooldown].filter((p) => p != null);
	if (ends.some((p) => p.distance_m == null)) return null;
	const rest = to.distanceM - ends.reduce((sum, p) => sum + (p.distance_m ?? 0), 0);
	if (rest < 1 || rest > STEP_DISTANCE_MAX_M) return null;
	return { ...s, steady: { ...s.steady, distance_m: rest } };
}
