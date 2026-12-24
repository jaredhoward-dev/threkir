// What the RoutineEditor holds for each exercise and set, and the two ways
// between that and a stored routine (decisions § 3161).
//
// A stored value the form only shows rounded (a load in the runner's unit, a
// share of a max) keeps its exact stored figure until the runner types in that
// field: 60 kg shown as 132.3 lbs must not come back as 60.01 kg because the
// title was edited. The same comparison decides whether the form is dirty, so
// a unit preference that lands after the form was built is not an edit.
//
// Pure: the unit conversions arrive as arguments, so it runs under
// `npx tsx --test`. Dart twin: `apps/mobile_android/lib/routine_edit.dart`
// (decisions § 3233), which has no `reshowWeights`.

import type { GymRoutineExercise, GymRoutineInput, GymRoutineSet } from '../core/data';
import type { GymExerciseModality, GymProgressionScheme, GymSetType, JsonObject } from '../types';
import { namesAnExercise, normaliseExerciseName } from './gym_prs';
import { floatOrNull, intOrNull } from './numeric_input';
import { assignSupersetGroups } from './routine_editor_build';

/// `<input type="number">` hands back a number, and null once cleared.
export type FieldValue = string | number | null;

type SetField = 'reps' | 'repsMax' | 'weight' | 'rest' | 'duration' | 'distance' | 'rpe';
type ParamField = 'incrementKg' | 'percent' | 'oneRm' | 'targetRpe';

export interface EditSet extends Record<SetField, FieldValue> {
	setType: GymSetType;
	/// The stored set this row was filled from, and what each field showed.
	stored?: { row: GymRoutineSet; shown: Record<SetField, string> };
}

export interface EditExercise extends Record<ParamField, FieldValue> {
	name: string;
	modality: GymExerciseModality;
	progression: GymProgressionScheme;
	/// Brackets this exercise into a superset with the one below it; a run of
	/// flagged exercises forms one group at build time.
	supersetWithNext: boolean;
	advancedOpen: boolean;
	sets: EditSet[];
	stored?: {
		row: Omit<GymRoutineExercise, 'sets'>;
		shown: Record<ParamField, string>;
	};
}

export interface WeightFormat {
	show: (kg: number | null) => string;
	parse: (raw: FieldValue) => number | null;
}

const SET_FIELDS: SetField[] = ['reps', 'repsMax', 'weight', 'rest', 'duration', 'distance', 'rpe'];
const PARAM_FIELDS: ParamField[] = ['incrementKg', 'percent', 'oneRm', 'targetRpe'];

export function emptySet(): EditSet {
	return {
		setType: 'working',
		reps: '',
		repsMax: '',
		weight: '',
		rest: '',
		duration: '',
		distance: '',
		rpe: '',
	};
}

export function emptyExercise(): EditExercise {
	return {
		name: '',
		modality: 'weight_reps',
		progression: 'none',
		incrementKg: '',
		percent: '',
		oneRm: '',
		targetRpe: '',
		supersetWithNext: false,
		advancedOpen: false,
		sets: [emptySet()],
	};
}

function text(v: unknown): string {
	return typeof v === 'number' && Number.isFinite(v) ? String(v) : '';
}

function numberIn(params: JsonObject, key: string): number | null {
	const v = params[key];
	return typeof v === 'number' && Number.isFinite(v) ? v : null;
}

function untouched(value: FieldValue, shown: string | undefined): boolean {
	return shown !== undefined && String(value ?? '') === shown;
}

function shownSet(row: GymRoutineSet, weight: WeightFormat): Record<SetField, string> {
	return {
		reps: text(row.target_reps_min),
		// A connected app stores a single rep target as an equal pair. Shown as a
		// range, raising the first number alone would leave max below min.
		repsMax: row.target_reps_max === row.target_reps_min ? '' : text(row.target_reps_max),
		weight: weight.show(row.target_weight_kg),
		rest: text(row.rest_s),
		duration: text(row.target_duration_s),
		distance: text(row.target_distance_m),
		rpe: text(row.target_rpe),
	};
}

function shownParams(params: JsonObject, weight: WeightFormat): Record<ParamField, string> {
	const percent = numberIn(params, 'percent');
	return {
		incrementKg: weight.show(numberIn(params, 'incrementKg')),
		percent: percent == null ? '' : String(Math.round(percent * 10000) / 100),
		oneRm: weight.show(numberIn(params, 'oneRmKg')),
		targetRpe: text(params.targetRpe),
	};
}

/// Exercises in the order a session runs them. The form can only say "with the
/// next one", so a superset stored with another lift between its members is
/// pulled together where the group first appears, which is where
/// `expandRoutineSteps` already runs it.
function inRunningOrder(exercises: readonly GymRoutineExercise[]): GymRoutineExercise[] {
	const ordered = [...exercises].sort((a, b) => a.position - b.position);
	const seen = new Set<number>();
	return ordered.flatMap((ex) => {
		if (ex.superset_group == null) return [ex];
		if (seen.has(ex.superset_group)) return [];
		seen.add(ex.superset_group);
		return ordered
			.filter((e) => e.superset_group === ex.superset_group)
			.sort((a, b) => (a.superset_order ?? 0) - (b.superset_order ?? 0));
	});
}

export function editExercisesFrom(
	exercises: readonly GymRoutineExercise[],
	weight: WeightFormat,
): EditExercise[] {
	const ordered = inRunningOrder(exercises);
	if (ordered.length === 0) return [emptyExercise()];
	return ordered.map((ex, i) => {
		const { sets, ...row } = ex;
		const shown = shownParams(row.progression_params, weight);
		const next = ordered[i + 1];
		return {
			...shown,
			name: row.exercise_name,
			modality: row.modality,
			progression: row.progression,
			supersetWithNext: row.superset_group != null && next?.superset_group === row.superset_group,
			advancedOpen: row.progression !== 'none',
			sets:
				sets.length === 0
					? [emptySet()]
					: sets.map((s) => {
							const shownS = shownSet(s, weight);
							return { ...shownS, setType: s.set_type, stored: { row: s, shown: shownS } };
						}),
			stored: { row, shown },
		};
	});
}

/// Re-draws every load the runner has not typed over in the current unit. The
/// preference is read from the account after sign-in, so on a cold load it can
/// land once the form is already on screen.
export function reshowWeights(exercises: EditExercise[], weight: WeightFormat): void {
	for (const ex of exercises) {
		if (ex.stored) {
			const now = shownParams(ex.stored.row.progression_params, weight);
			for (const f of ['incrementKg', 'oneRm'] as const) {
				if (untouched(ex[f], ex.stored.shown[f])) ex[f] = now[f];
				ex.stored.shown[f] = now[f];
			}
		}
		for (const s of ex.sets) {
			if (!s.stored) continue;
			const now = weight.show(s.stored.row.target_weight_kg);
			if (untouched(s.weight, s.stored.shown.weight)) s.weight = now;
			s.stored.shown.weight = now;
		}
	}
}

/// What the dirty check compares: the fields, with "as stored" in place of any
/// that still show what they were filled with.
export function exercisesSnapshot(exercises: readonly EditExercise[]): unknown {
	return exercises.map((ex) => ({
		id: ex.stored?.row.id ?? null,
		name: ex.name,
		modality: ex.modality,
		progression: ex.progression,
		supersetWithNext: ex.supersetWithNext,
		params: PARAM_FIELDS.map((f) =>
			untouched(ex[f], ex.stored?.shown[f]) ? { stored: true } : (ex[f] ?? ''),
		),
		sets: ex.sets.map((s) => ({
			id: s.stored?.row.id ?? null,
			setType: s.setType,
			fields: SET_FIELDS.map((f) =>
				untouched(s[f], s.stored?.shown[f]) ? { stored: true } : (s[f] ?? ''),
			),
		})),
	}));
}

/// The share of a max a set is prescribed at, while it has no typed load. The
/// form has no field for it, so it shows as the empty weight field's hint.
export function percentTarget(s: EditSet): number | null {
	return s.stored?.row.target_percent_1rm ?? null;
}

function buildParams(ex: EditExercise, weight: WeightFormat): JsonObject {
	const sameScheme = ex.stored?.row.progression === ex.progression;
	const stored = ex.stored?.row.progression_params ?? {};
	// A key the form has no field for (a deload factor) belongs to its scheme.
	const params: JsonObject = sameScheme ? { ...stored } : {};
	const put = (field: ParamField, key: string, parse: (raw: FieldValue) => number | null) => {
		const value = untouched(ex[field], ex.stored?.shown[field])
			? numberIn(stored, key)
			: parse(ex[field]);
		if (value == null) delete params[key];
		else params[key] = value;
	};
	put('incrementKg', 'incrementKg', weight.parse);
	if (ex.progression === 'percent_cycle') {
		put('percent', 'percent', (raw) => {
			const pct = floatOrNull(raw ?? '');
			return pct == null ? null : pct / 100;
		});
		put('oneRm', 'oneRmKg', weight.parse);
	}
	if (ex.progression === 'rpe_autoreg') {
		put('targetRpe', 'targetRpe', (raw) => floatOrNull(raw ?? ''));
	}
	return params;
}

function buildSet(
	ex: EditExercise,
	s: EditSet,
	index: number,
	weight: WeightFormat,
): GymRoutineInput['exercises'][number]['sets'][number] {
	const row = s.stored?.row;
	const shown = s.stored?.shown;
	const int = (raw: FieldValue) => intOrNull(raw ?? '');
	const float = (raw: FieldValue) => floatOrNull(raw ?? '');
	const kept = <K extends keyof GymRoutineSet>(
		field: SetField,
		column: K,
		parse: (raw: FieldValue) => number | null,
	): number | null =>
		row && untouched(s[field], shown?.[field]) ? (row[column] as number | null) : parse(s[field]);
	// A target the chosen measure does not show is dropped when the measure
	// changes, and otherwise left as it was stored.
	const hidden = (column: keyof GymRoutineSet): number | null =>
		row && ex.stored?.row.modality === ex.modality ? (row[column] as number | null) : null;

	const byReps = ex.modality === 'weight_reps' || ex.modality === 'bodyweight_reps';
	const byWeight = ex.modality === 'weight_reps';
	const min = byReps ? kept('reps', 'target_reps_min', int) : hidden('target_reps_min');
	const repsUntouched =
		untouched(s.reps, shown?.reps) && untouched(s.repsMax, shown?.repsMax);
	const max = !byReps
		? hidden('target_reps_max')
		: row && repsUntouched
			? row.target_reps_max
			: int(s.repsMax);
	const weightKg = byWeight ? kept('weight', 'target_weight_kg', weight.parse) : null;
	return {
		id: row?.id ?? null,
		set_index: index,
		set_type: s.setType,
		target_reps_min: min,
		target_reps_max: max,
		target_weight_kg: weightKg,
		target_percent_1rm: byWeight && weightKg == null ? percentTarget(s) : null,
		target_rpe: kept('rpe', 'target_rpe', float),
		rest_s: kept('rest', 'rest_s', int),
		target_duration_s:
			ex.modality === 'time'
				? kept('duration', 'target_duration_s', int)
				: hidden('target_duration_s'),
		target_distance_m:
			ex.modality === 'distance'
				? kept('distance', 'target_distance_m', float)
				: hidden('target_distance_m'),
	};
}

export type RoutineProblem = 'needExercise' | 'needExerciseName' | 'repsRange';

/// What stops the form being saved, or null.
export function routineProblem(exercises: readonly EditExercise[]): RoutineProblem | null {
	const named = exercises.filter((e) => namesAnExercise(e.name));
	// A blank row the runner never filled in is dropped, but a saved exercise
	// whose name was cleared is not a request to delete it.
	if (exercises.some((e) => e.stored && !namesAnExercise(e.name))) return 'needExerciseName';
	if (named.length === 0) return 'needExercise';
	const backwards = named.some(
		(e) =>
			(e.modality === 'weight_reps' || e.modality === 'bodyweight_reps') &&
			e.sets.some((s) => {
				const min = intOrNull(s.reps ?? '');
				const max = intOrNull(s.repsMax ?? '');
				return min != null && max != null && max < min;
			}),
	);
	return backwards ? 'repsRange' : null;
}

export function buildRoutineExercises(
	exercises: readonly EditExercise[],
	weight: WeightFormat,
): GymRoutineInput['exercises'] {
	// Drop blank-named exercises first so superset linking only sees real rows
	// (a blank row between two flagged blocks must not bridge them). Blank on
	// the KEY: gym_routine_exercises.exercise_key carries `length(...) between 1
	// and 120`, so a name the canonical fold empties but JS trim() does not
	// reaches the user as an unactionable 23514.
	const named = exercises.filter((e) => namesAnExercise(e.name));
	const groups = assignSupersetGroups(named.map((e) => e.supersetWithNext));
	return named.map((ex, i) => ({
		id: ex.stored?.row.id ?? null,
		exercise_name: ex.name.trim(),
		exercise_key: normaliseExerciseName(ex.name.trim()),
		position: i,
		superset_group: groups[i].supersetGroup,
		superset_order: groups[i].supersetOrder,
		modality: ex.modality,
		progression: ex.progression,
		progression_params: buildParams(ex, weight),
		sets: ex.sets.map((s, si) => buildSet(ex, s, si, weight)),
	}));
}

export function moveExercise(
	exercises: readonly EditExercise[],
	from: number,
	to: number,
): EditExercise[] {
	const out = [...exercises];
	if (from < 0 || from >= out.length || to < 0 || to >= out.length) return out;
	const [moved] = out.splice(from, 1);
	out.splice(to, 0, moved);
	return out;
}
