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
/// measured by distance and hold no reps, and by the easy running of an easy,
/// long or recovery run (`resizedEasyRun`). A new or cleared pace moves the main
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
		s = kindTakesSteps(to.kind)
			? withDistance(s, to.distanceM)
			: resizedEasyRun(s, from.distanceM, to.distanceM, from.paceSecPerKm ?? null);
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

/// The share of a run its faster part may always take, one part in this many:
/// the 80/20 guideline `intensity.ts` scores against.
export const EXTRA_SHARE_PARTS = 5;
/// The pace a timed repeat with no pace of its own is sized at, and the pace
/// every timed recovery is.
export const TIMED_REP_PACE_S = 240;
export const TIMED_RECOVERY_PACE_S = 360;
/// Past this the sums below could leave the whole numbers a double holds.
export const RESIZE_MAX_M = 500_000;

function timedHundredths(seconds: number | undefined, pace: number): number {
	return Math.round(((seconds ?? 0) * 100_000) / pace);
}

function resizedPart<T extends { distance_m?: number; duration_s?: number }>(part: T, size: number): T {
	if (size === hundredths(part.distance_m)) return part;
	const next = { ...part, distance_m: size / 100 };
	delete next.duration_s;
	return next;
}

// The pace of a steady part that is the run's faster extra, or null when the
// part is easy running: no pace, one no faster than the run's own, or a part
// that alone covers the run's known distance and so is the run.
function finishPace(s: WorkoutStructure, fullM: number | null, paceSecPerKm: number | null): number | null {
	const { warmup, repeats, steady, cooldown } = s;
	const pace = steady?.pace_sec_per_km;
	if (pace == null || (paceSecPerKm != null && pace >= paceSecPerKm)) return null;
	const full = hundredths(fullM ?? 0);
	const alone = warmup == null && repeats == null && cooldown == null;
	return alone && full > 0 && hundredths(steady?.distance_m) >= full ? null : pace;
}

/// The steps of an easy, long or recovery run of `fullM` metres once it is
/// `newM` metres, or null when it is run with no steps. The extra (repeats, or
/// a steady part faster than the run's own `paceSecPerKm`) is kept and the
/// easy running takes the change: the warm-up, the cool-down, a steady part at
/// the run's own pace, and whatever distance the steps leave unsaid. The
/// longest of those takes all of it, or each in proportion when it would stop
/// being the longest. The extra may fill a fifth of the new distance, or the
/// share it had if that was more; past that it loses whole repeats, steady
/// distance by 100 m or steady time by the minute, and goes when fewer than
/// two repeats, or nothing, would be left. Steps that measure more than the run
/// count as its distance, so what is left never does. Steps with a timed easy part, or
/// with no easy running, can't be resized. The database decides with the same
/// rule (`private.resized_easy_run`).
export function resizedEasyRun(
	structure: unknown,
	fullM: number | null,
	newM: number,
	paceSecPerKm: number | null
): WorkoutStructure | null {
	const s = savableSteps(structure);
	const size = hundredths(newM);
	if (s == null || !(size > 0)) return null;
	const { warmup, repeats, steady, cooldown } = s;

	let timed = false;
	let unit = 0;
	if (repeats != null) {
		const timedRep = repeats.distance_m == null;
		const timedRest = !((repeats.recovery_distance_m ?? 0) > 0) && (repeats.recovery_duration_s ?? 0) > 0;
		timed = timedRep || timedRest;
		unit =
			(timedRep
				? timedHundredths(repeats.duration_s, repeats.pace_sec_per_km ?? TIMED_REP_PACE_S)
				: hundredths(repeats.distance_m)) +
			(timedRest
				? timedHundredths(repeats.recovery_duration_s, TIMED_RECOVERY_PACE_S)
				: hundredths(repeats.recovery_distance_m));
	}
	const reps = repeats != null ? repeats.count * unit : 0;

	const pace = finishPace(s, fullM, paceSecPerKm);
	const fast = steady != null && pace != null;
	let finish = 0;
	if (fast) {
		if (steady.distance_m == null) timed = true;
		finish = steady.distance_m != null ? hundredths(steady.distance_m) : timedHundredths(steady.duration_s, pace);
	}

	const easyParts = [warmup, fast ? null : steady, cooldown];
	if (easyParts.some((p) => p != null && p.distance_m == null)) return null;
	const easy = easyParts.map((p) => hundredths(p?.distance_m));
	const extra = reps + finish;
	const said = easy[0] + easy[1] + easy[2];
	if (fullM == null && timed) return null;
	const full = Math.max(hundredths(fullM ?? 0), said + extra);
	if (Math.max(full, size) > RESIZE_MAX_M * 100) return null;
	easy.push(Math.max(full - said - extra, 0));
	const easyTotal = said + easy[3];
	if (easyTotal === 0) return null;

	let fits = repeats?.count ?? 0;
	let keptFinish = finish;
	let finishSeconds = steady?.duration_s ?? 0;
	const room = Math.max(Math.floor((extra * size) / full), Math.floor(size / EXTRA_SHARE_PARTS));
	if (extra > room) {
		fits = Math.floor((fits * room) / extra);
		if (fits < 2) fits = 0;
		if (fast && steady.distance_m != null) {
			keptFinish = Math.floor((finish * room) / extra / 10_000) * 10_000;
		} else if (fast) {
			finishSeconds = Math.floor((finishSeconds * room) / extra / 60) * 60;
			keptFinish = timedHundredths(finishSeconds, pace);
		}
		if (fits === 0 && keptFinish === 0) return null;
	}

	const easyNow = easyTotal + size - full + extra - fits * unit - keptFinish;
	if (!(easyNow > 0)) return null;
	let longest = 0;
	for (let i = 1; i < easy.length; i++) if (easy[i] > easy[longest]) longest = i;
	const others = easy.map((e, i) => (i === longest ? 0 : e));
	let rest = easyNow - others.reduce((sum, e) => sum + e, 0);
	if (rest < Math.max(...others)) {
		for (let i = 0; i < others.length; i++) others[i] = Math.floor((others[i] * easyNow) / easyTotal);
		rest = easyNow - others.reduce((sum, e) => sum + e, 0);
	}
	others[longest] = rest;
	if (easyParts.some((p, i) => p != null && others[i] < 100)) return null;

	const next: WorkoutStructure = {};
	if (warmup != null) next.warmup = resizedPart(warmup, others[0]);
	if (repeats != null && fits > 0) next.repeats = { ...repeats, count: fits };
	if (steady != null && !fast) next.steady = resizedPart(steady, others[1]);
	else if (steady != null && keptFinish > 0) {
		next.steady =
			steady.distance_m != null ? resizedPart(steady, keptFinish) : { ...steady, duration_s: finishSeconds };
	}
	if (cooldown != null) next.cooldown = resizedPart(cooldown, others[2]);
	return next;
}

/// Whether a target edit leaves an easy, long or recovery run with less of its
/// extra: fewer repeats, or a shorter faster part. Steps it clears are not a
/// cut; the form says that on its own.
export function targetEditCutsExtra(structure: unknown, from: TargetEdit, to: TargetEdit): boolean {
	const was = readWorkoutStructure(structure);
	const now = structureAfterTargetEdit(structure, from, to);
	if (was == null || now == null || kindTakesSteps(from.kind)) return false;
	if ((now.repeats?.count ?? 0) < (was.repeats?.count ?? 0)) return true;
	if (finishPace(was, from.distanceM, from.paceSecPerKm ?? null) == null) return false;
	const length = (s: WorkoutStructure) => s.steady?.distance_m ?? s.steady?.duration_s ?? 0;
	return length(now) < length(was);
}
