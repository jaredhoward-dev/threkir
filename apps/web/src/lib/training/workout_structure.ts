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

/// Kinds a new workout is given steps for. An easy, long or recovery run may
/// still carry steps of its own (strides, a marathon-pace finish), so this
/// decides what a form offers, never whether stored steps are kept.
export function kindTakesSteps(kind: WorkoutKind | string): boolean {
	return !['easy', 'long', 'recovery', 'rest'].includes(kind);
}

export interface TargetEdit {
	kind: string;
	distanceM: number | null;
	/// Left out when the form has no pace field.
	paceSecPerKm?: number | null;
}

function withDistance(s: WorkoutStructure, distanceM: number): WorkoutStructure | null {
	const steady = s.steady?.distance_m;
	if (s.repeats != null || s.steady == null || steady == null) return null;
	const ends = [s.warmup, s.cooldown].filter((p) => p != null);
	if (ends.some((p) => p.distance_m == null)) return null;
	const rest = distanceM - ends.reduce((sum, p) => sum + (p.distance_m ?? 0), 0);
	if (rest < 1 || rest > STEP_DISTANCE_MAX_M) return null;
	return { ...s, steady: { ...s.steady, distance_m: rest } };
}

function holdsOwnPace(s: WorkoutStructure): boolean {
	return s.repeats?.pace_sec_per_km != null || s.steady?.pace_sec_per_km != null;
}

// On a kind that takes steps the main part (the reps, else the steady part)
// IS the workout's pace, so it moves with it: the recorder prefers a step's
// own pace to the workout's, and one left behind would coach the old pace.
// On an easy, long or recovery run the steps are extras with their own
// effort (strides, a marathon-pace finish): kept when they hold no pace of
// their own, cleared when they do, since nothing says what that pace becomes.
function withPace(s: WorkoutStructure, kind: string, pace: number | null): WorkoutStructure | null {
	if (!kindTakesSteps(kind)) return holdsOwnPace(s) ? null : s;
	if (s.repeats != null && s.steady != null) return null;
	if (pace != null && (pace < STEP_PACE_MIN_S || pace > STEP_PACE_MAX_S)) return null;
	const key = s.repeats != null ? 'repeats' : s.steady != null ? 'steady' : null;
	if (key == null) return s;
	const part: Record<string, unknown> = { ...s[key] };
	if (pace == null) delete part.pace_sec_per_km;
	else part.pace_sec_per_km = pace;
	return { ...s, [key]: part } as WorkoutStructure;
}

/// What a workout's steps become when its kind, distance or pace is changed
/// on a form that doesn't show the steps. A rest day and a new kind clear
/// them. A new distance is taken up by the steady part when the steps are
/// measured by distance and hold no reps. A new or cleared pace moves the main
/// part's pace on a kind that takes steps; on an easy, long or recovery run it
/// keeps steps with no pace of their own and clears the rest. Steps a change
/// would contradict are cleared. An emptied
/// distance contradicts nothing.
export function structureAfterTargetEdit(
	structure: unknown,
	from: TargetEdit,
	to: TargetEdit
): WorkoutStructure | null {
	let s = readWorkoutStructure(structure);
	if (s == null || to.kind === 'rest' || to.kind !== from.kind) return null;
	if (to.distanceM != null && to.distanceM !== from.distanceM) {
		s = withDistance(s, to.distanceM);
		if (s == null) return null;
	}
	if (to.paceSecPerKm !== undefined && to.paceSecPerKm !== from.paceSecPerKm) {
		s = withPace(s, to.kind, to.paceSecPerKm);
	}
	return s;
}

// Stored steps in a form the table takes, so a copy keeps what a runner sees:
// the older spelling flattened, and the parts and fields no client reads left
// out. Null when what is left still can't be saved.
function savableSteps(structure: unknown): WorkoutStructure | null {
	if (!isBag(structure)) return null;
	if (workoutStructureError(structure) == null) return structure as WorkoutStructure;
	const flat = flatRepeats(structure);
	const steps: Bag = {};
	for (const part of PARTS) {
		const v = flat[part];
		if (v == null) continue;
		steps[part] = isBag(v)
			? Object.fromEntries(FIELDS[part].filter((k) => v[k] != null).map((k) => [k, v[k]]))
			: v;
	}
	return workoutStructureError(steps) == null ? (steps as WorkoutStructure) : null;
}

export interface ShorterSession {
	distanceM: number;
	structure: WorkoutStructure | null;
}

function hundredths(metres: number | undefined): number {
	return Math.round((metres ?? 0) * 100);
}

/// A key session of `fullM` metres run on a day that holds `roomM`: what the
/// day runs, or null when too little of the session fits to be worth its
/// pace. A day long enough takes it whole. On a shorter day the warm-up, the
/// cool-down, every pace and each repeat with its recovery stay as they are;
/// a session of repeats loses repeats and a steady one loses steady distance,
/// never below half of either, nor below two repeats. A session with no
/// distance, or with a part the rule keeps that has none, can't be measured
/// against the day, and one whose steps can't be saved fits no day: its pace
/// would arrive without them. The database decides with the same rule
/// (`private.shorter_session`).
export function shorterSession(structure: unknown, fullM: number | null, roomM: number): ShorterSession | null {
	const full = hundredths(fullM ?? 0);
	const room = hundredths(roomM);
	if (!(full > 0) || !(room > 0)) return null;
	if (structure == null) return { distanceM: Math.min(full, room) / 100, structure: null };
	const s = savableSteps(structure);
	if (s == null) return null;
	if (room >= full) return { distanceM: full / 100, structure: s };

	const kept = [s.warmup, s.cooldown, s.repeats != null ? s.steady : null].filter((p) => p != null);
	if (kept.some((p) => p.distance_m == null)) return null;
	const ends = kept.reduce((sum, p) => sum + hundredths(p.distance_m), 0);
	if (room <= ends) return null;

	if (s.repeats != null) {
		const { count, distance_m, recovery_distance_m } = s.repeats;
		const body = Math.max(full - ends, count * (hundredths(distance_m) + hundredths(recovery_distance_m)));
		const fits = Math.floor(((room - ends) * count) / body);
		if (fits < 2 || fits * 2 < count) return null;
		return {
			distanceM: (ends + Math.floor((body * fits) / count)) / 100,
			structure: { ...s, repeats: { ...s.repeats, count: fits } }
		};
	}
	if (s.steady?.distance_m == null) return null;
	const steady = hundredths(s.steady.distance_m);
	const fits = Math.min(room - Math.max(full - steady, ends), steady);
	if (fits < 100 || fits * 2 < steady) return null;
	return {
		distanceM: (ends + fits) / 100,
		structure: { ...s, steady: { ...s.steady, distance_m: fits / 100 } }
	};
}
