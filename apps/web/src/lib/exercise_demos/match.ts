/**
 * Which demonstration, if any, a session movement gets
 * (docs/features/exercise_demos.md § How-to file).
 *
 * A movement is free text, so its name and every name a how-to file lists are
 * folded with the exercise name fold and compared for equality. Nothing is
 * matched by a guess. A how-to whose text or drawing is not usable is no
 * match, so the player keeps its usual layout instead of an empty box.
 */
import { normaliseExerciseName } from '../gym/gym_prs.ts';
import { demoDrawing, demoPoseAt, type DemoMovement } from './pose.ts';

export interface ExerciseHowto {
	id: string;
	/** The pose file this movement is drawn from. */
	demo: string;
	/** The exact names a movement is matched by. */
	names: string[];
	title: string;
	/** What a screen reader hears for the figure. */
	figure_label: string;
	setup: string;
	steps: string[];
	feel: string;
	avoid: string;
	easier: string;
	sides: string;
	/** null until a qualified person has checked the form. */
	reviewed: { by: string; on: string } | null;
}

export interface DemoLibrary {
	howtos: ExerciseHowto[];
	movements: DemoMovement[];
}

export interface ExerciseDemoMatch {
	howto: ExerciseHowto;
	movement: DemoMovement;
}

const HOWTO_TEXT = ['title', 'figure_label', 'setup', 'feel', 'avoid', 'easier', 'sides'] as const;

const isStrings = (v: unknown): v is string[] => Array.isArray(v) && v.every((s) => typeof s === 'string');

/** Whether a how-to file has every field the player prints. */
export function howtoReadable(howto: ExerciseHowto): boolean {
	const h: Partial<Record<keyof ExerciseHowto, unknown>> = howto;
	return (
		typeof h.demo === 'string' &&
		isStrings(h.names) &&
		isStrings(h.steps) &&
		HOWTO_TEXT.every((k) => typeof h[k] === 'string')
	);
}

/**
 * Whether a qualified person has checked the form. Only a `reviewed` naming
 * who and when counts; anything else shows "not yet checked".
 */
export function howtoReviewed(howto: ExerciseHowto): boolean {
	const r: unknown = howto.reviewed;
	if (typeof r !== 'object' || r === null) return false;
	const { by, on } = r as { by?: unknown; on?: unknown };
	return typeof by === 'string' && by.trim() !== '' && typeof on === 'string' && on.trim() !== '';
}

/** Whether a pose file draws: a positive loop length and finite coordinates at the still pose. */
export function demoDrawable(movement: DemoMovement): boolean {
	try {
		if (!(movement.duration_ms > 0) || !Number.isFinite(movement.still_at)) return false;
		const d = demoDrawing(movement, demoPoseAt(movement, movement.still_at));
		const points = [...d.backdrop, ...d.behind, ...d.body].flatMap((s) => [...s.from, ...s.to]);
		const rects = d.backdropRects.flatMap((r) => [r.x, r.y, r.w, r.h]);
		return [...points, ...rects, ...d.head.centre].every(Number.isFinite);
	} catch {
		return false;
	}
}

export function matchExerciseDemo(library: DemoLibrary, movementName: string): ExerciseDemoMatch | null {
	const key = normaliseExerciseName(movementName);
	if (key === '') return null;
	const howto = library.howtos.find(
		(h) => howtoReadable(h) && h.names.some((n) => normaliseExerciseName(n) === key),
	);
	if (!howto) return null;
	const movement = library.movements.find((mv) => mv.id === howto.demo);
	if (!movement || !demoDrawable(movement)) return null;
	return { howto, movement };
}

/**
 * The demonstration a surface offers for [movementName], or null while the
 * library is null (the gate is off or the library has not arrived) or the
 * name matches no drawing. A library that cannot be read is no match.
 */
export function exerciseDemoFor(library: DemoLibrary | null, movementName: string): ExerciseDemoMatch | null {
	if (!library) return null;
	try {
		return matchExerciseDemo(library, movementName);
	} catch (e) {
		console.warn('exercise demo match failed', e);
		return null;
	}
}
