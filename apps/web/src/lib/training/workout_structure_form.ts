// The structure block of the workout editor as plain values: each step is
// shown by distance or by time, and a part the runner didn't touch is saved
// exactly as it was stored, so a save that only changed the notes can't
// rewrite or drop a step (issue #1672 M4).

import { paceParts } from '../format/pace_format.ts';
import type { WorkoutStructure } from './training.ts';
import {
	kindTakesSteps,
	readWorkoutStructure,
	structureAfterTargetEdit,
	targetEditCutsExtra
} from './workout_structure.ts';

export type StepMeasure = 'distance' | 'time';

export interface StepSizeField {
	by: StepMeasure;
	/// In the runner's unit.
	distance: number | null;
	minutes: number | null;
	seconds: number | null;
}

export interface PaceField {
	minutes: number | null;
	seconds: number | null;
}

export interface StructureForm {
	mode: 'repeats' | 'steady';
	warmup: StepSizeField;
	cooldown: StepSizeField;
	count: number | null;
	rep: StepSizeField;
	repPace: PaceField;
	recovery: StepSizeField;
	recoveryPace: string;
	steady: StepSizeField;
	steadyPace: PaceField;
}

const METRES_PER_MILE = 1609.344;

function metresPer(unit: 'km' | 'mi'): number {
	return unit === 'mi' ? METRES_PER_MILE : 1000;
}

type Sized = { distance_m?: number | null; duration_s?: number | null };

function sizeField(step: Sized | null, fallback: number | null, unit: 'km' | 'mi'): StepSizeField {
	// Distance wins when a step names both, as it does for the runner.
	const distance =
		step == null
			? fallback
			: step.distance_m != null
				? +(step.distance_m / metresPer(unit)).toFixed(2)
				: null;
	const duration = step?.distance_m == null ? (step?.duration_s ?? null) : null;
	return {
		by: duration != null ? 'time' : 'distance',
		distance,
		minutes: duration != null ? Math.floor(duration / 60) : null,
		seconds: duration != null ? duration % 60 : null
	};
}

function paceField(secPerKm: number | null | undefined, unit: 'km' | 'mi'): PaceField {
	if (secPerKm == null) return { minutes: null, seconds: null };
	const p = paceParts((secPerKm * metresPer(unit)) / 1000);
	return { minutes: p.minutes, seconds: p.seconds };
}

/// The form for a stored structure. Steps that can't be run read as none, so
/// saving replaces them.
export function structureForm(stored: unknown, kind: string, unit: 'km' | 'mi'): StructureForm {
	const s = readWorkoutStructure(stored);
	const r = s?.repeats ?? null;
	return {
		mode: r != null ? 'repeats' : s?.steady != null ? 'steady' : kind === 'interval' ? 'repeats' : 'steady',
		warmup: sizeField(s?.warmup ?? null, s == null ? 2 : null, unit),
		cooldown: sizeField(s?.cooldown ?? null, s == null ? 2 : null, unit),
		count: r?.count ?? 5,
		rep: sizeField(r, 1, unit),
		repPace: paceField(r?.pace_sec_per_km, unit),
		recovery: sizeField(
			r == null ? null : { distance_m: r.recovery_distance_m, duration_s: r.recovery_duration_s },
			0.4,
			unit
		),
		recoveryPace: r?.recovery_pace ?? 'jog',
		steady: sizeField(s?.steady ?? null, null, unit),
		steadyPace: paceField(s?.steady?.pace_sec_per_km, unit)
	};
}

function sizeOf(f: StepSizeField, unit: 'km' | 'mi'): { distance_m: number } | { duration_s: number } | null {
	if (f.by === 'time') {
		const total = Math.round((f.minutes ?? 0) * 60 + (f.seconds ?? 0));
		return total > 0 ? { duration_s: total } : null;
	}
	return f.distance != null && f.distance > 0 ? { distance_m: f.distance * metresPer(unit) } : null;
}

function paceOf(f: PaceField, unit: 'km' | 'mi'): number | null {
	if (f.minutes == null && f.seconds == null) return null;
	const total = (f.minutes ?? 0) * 60 + (f.seconds ?? 0);
	return total > 0 ? (total * 1000) / metresPer(unit) : null;
}

function same(a: unknown, b: unknown): boolean {
	return JSON.stringify(a) === JSON.stringify(b);
}

/// The structure to save for `form`, opened from `stored` as `initial`.
export function structureFromForm(
	form: StructureForm,
	initial: StructureForm,
	stored: unknown,
	unit: 'km' | 'mi'
): WorkoutStructure | null {
	const was = readWorkoutStructure(stored);
	if (was != null && same(form, initial)) return was;
	const next: WorkoutStructure = {};

	const end = (key: 'warmup' | 'cooldown') => {
		if (was != null && same(form[key], initial[key])) {
			if (was[key] != null) next[key] = was[key];
			return;
		}
		const size = sizeOf(form[key], unit);
		if (size != null) next[key] = { ...size, pace: 'easy' };
	};
	end('warmup');

	const repeatsOf = (f: StructureForm) => [f.count, f.rep, f.repPace, f.recovery, f.recoveryPace];
	const steadyOf = (f: StructureForm) => [f.steady, f.steadyPace];
	if (was != null && form.mode === initial.mode) {
		// A stored session can hold reps and a steady part; the form shows one.
		if (form.mode === 'repeats' && was.steady != null) next.steady = was.steady;
	}
	if (form.mode === 'repeats') {
		if (was?.repeats != null && same(repeatsOf(form), repeatsOf(initial))) {
			next.repeats = was.repeats;
		} else {
			const size = sizeOf(form.rep, unit);
			const count = form.count != null ? Math.round(form.count) : 0;
			const pace = paceOf(form.repPace, unit);
			if (size != null && count > 0) {
				const rest = sizeOf(form.recovery, unit);
				next.repeats = {
					count,
					...size,
					...(pace != null ? { pace_sec_per_km: pace } : {}),
					...(rest == null
						? {}
						: 'distance_m' in rest
							? { recovery_distance_m: rest.distance_m }
							: { recovery_duration_s: rest.duration_s }),
					recovery_pace: form.recoveryPace as 'easy' | 'jog' | 'walk'
				};
			}
		}
	} else if (was?.steady != null && same(steadyOf(form), steadyOf(initial))) {
		next.steady = was.steady;
	} else {
		const size = sizeOf(form.steady, unit);
		const pace = paceOf(form.steadyPace, unit);
		if (size != null) next.steady = { ...size, ...(pace != null ? { pace_sec_per_km: pace } : {}) };
	}
	end('cooldown');
	return Object.keys(next).length > 0 ? next : null;
}

/// Whether the form offers steps for `kind`: a kind that takes them, or the
/// kind the row was stored as when the row has steps of its own (strides on an
/// easy run). A rest day never, and a new kind on a row with steps neither:
/// those steps are cleared, as on the phone, and the form says so.
export function formShowsSteps(kind: string, storedKind: string, stored: unknown): boolean {
	if (kind === 'rest') return false;
	const has = readWorkoutStructure(stored) != null;
	if (has && kind !== storedKind) return false;
	return kindTakesSteps(kind) || (kind === storedKind && has);
}

/// The steps a save writes. A rest day and a new kind on a row with steps
/// have none. Steps the runner edited are saved as edited. Steps the runner
/// left alone follow the workout's new distance and pace by the rule the
/// phone uses (`structureAfterTargetEdit`), so a note edit keeps them as they
/// were and a workout with no steps doesn't gain the form's defaults.
export function structureToSave(args: {
	form: StructureForm;
	initial: StructureForm;
	stored: unknown;
	kind: string;
	storedKind: string;
	unit: 'km' | 'mi';
	/// The workout's distance and pace as stored, and as the form now holds them.
	from: { distanceM: number | null; paceSecPerKm: number | null };
	to: { distanceM: number | null; paceSecPerKm: number | null };
}): WorkoutStructure | null {
	if (!formShowsSteps(args.kind, args.storedKind, args.stored)) return null;
	const was = readWorkoutStructure(args.stored);
	if (same(args.form, args.initial)) {
		if (was != null) {
			return structureAfterTargetEdit(
				args.stored,
				{ kind: args.storedKind, ...args.from },
				{ kind: args.kind, ...args.to }
			);
		}
		if (args.kind === args.storedKind) return null;
	}
	return structureFromForm(args.form, args.initial, args.stored, args.unit);
}

/// Whether a save would clear steps the row has: the notice both editors show.
export function saveClearsSteps(args: Parameters<typeof structureToSave>[0]): boolean {
	return readWorkoutStructure(args.stored) != null && structureToSave(args) == null;
}

/// Whether a save would leave steps the runner didn't touch with fewer repeats
/// or a shorter faster part, to fit a new distance: the editor's other notice.
export function saveCutsSteps(args: Parameters<typeof structureToSave>[0]): boolean {
	return (
		same(args.form, args.initial) &&
		structureToSave(args) != null &&
		targetEditCutsExtra(
			args.stored,
			{ kind: args.storedKind, ...args.from },
			{ kind: args.kind, ...args.to }
		)
	);
}
