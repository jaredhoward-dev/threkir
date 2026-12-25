/**
 * The exercise demonstrations gate and the library behind it
 * (docs/features/exercise_demos.md § The gate).
 *
 * The gate is the `exercise_demos` row in `private.feature_flags`, read
 * through `public.exercise_demos_enabled()`. The answer is kept for the tab
 * per signed-in user, so another account on the same tab asks again and is
 * off until answered. The read is not retried by the client (its three
 * retries would hold the stored fallback back about seven seconds). A failed
 * read is not kept for the tab; it falls back to
 * the last answer the server gave this user in this browser (`gate.ts`), and
 * to off when there is none.
 */
import { localStore } from '../core/browser_storage.ts';
import { supabase } from '../core/supabase';
import { supabaseErrorFields, thrownMessage } from '../core/supabase_error';
import { settleExerciseDemosGate, type GateRead } from './gate.ts';
import { demoLibraryLoader } from './library_load.ts';
import type { DemoLibrary } from './match.ts';

let probe: { userId: string | null; answer: Promise<boolean> } | null = null;

async function readGate(): Promise<GateRead> {
	try {
		const { data, error } = await supabase
			.rpc('exercise_demos_enabled', undefined, { get: true })
			.retry(false);
		if (error) {
			console.warn('exercise_demos_enabled failed', supabaseErrorFields(error));
			return { ok: false };
		}
		return { ok: true, enabled: data === true };
	} catch (e) {
		console.warn('exercise_demos_enabled failed', thrownMessage(e));
		return { ok: false };
	}
}

export function exerciseDemosEnabled(userId: string | null): Promise<boolean> {
	if (probe && probe.userId === userId) return probe.answer;
	const answer = readGate().then((read) => {
		if (!read.ok && probe?.answer === answer) probe = null;
		return settleExerciseDemosGate(read, userId, localStore());
	});
	probe = { userId, answer };
	return answer;
}

const library = demoLibraryLoader(async () => (await import('./library.ts')).DEMO_LIBRARY);

/**
 * The pose and how-to files, or null while the gate is off for [userId] or
 * the chunk could not be fetched. A failed fetch is not kept: the next call
 * asks for the chunk again (`library_load.ts`).
 */
export function loadExerciseDemos(userId: string | null): Promise<DemoLibrary | null> {
	return library(exerciseDemosEnabled(userId));
}
