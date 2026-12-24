/**
 * The exercise demonstrations gate and the library behind it
 * (docs/features/exercise_demos.md § The gate).
 *
 * The gate is the `exercise_demos` row in `private.feature_flags`, read
 * through `public.exercise_demos_enabled()`. Fail-closed: off, or a failed
 * read, loads nothing, and a failed read is not cached, so a later session
 * can find out.
 */
import { supabase } from '../core/supabase';
import { supabaseErrorFields, thrownMessage } from '../core/supabase_error';
import type { DemoLibrary } from './match.ts';

let probe: Promise<boolean> | null = null;

export function exerciseDemosEnabled(): Promise<boolean> {
	if (probe) return probe;
	const read = (async () => {
		try {
			const { data, error } = await supabase.rpc('exercise_demos_enabled', undefined, { get: true });
			if (error) {
				console.warn('exercise_demos_enabled failed', supabaseErrorFields(error));
				probe = null;
				return false;
			}
			return data === true;
		} catch (e) {
			console.warn('exercise_demos_enabled failed', thrownMessage(e));
			probe = null;
			return false;
		}
	})();
	probe = read;
	return read;
}

/** The pose and how-to files, or null while the gate is off or anything fails. */
export async function loadExerciseDemos(): Promise<DemoLibrary | null> {
	if (!(await exerciseDemosEnabled())) return null;
	try {
		return (await import('./library.ts')).DEMO_LIBRARY;
	} catch (e) {
		console.warn('exercise demos failed to load', thrownMessage(e));
		return null;
	}
}
