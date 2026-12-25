/**
 * Holds the pose and how-to library once it has loaded
 * (docs/features/exercise_demos.md § With no connection on web).
 *
 * The import is asked for only after the gate answers on. Callers that ask
 * while it is in flight share it, a loaded library is kept for the tab, and
 * a failed import is not kept: the next caller asks again.
 */
import { thrownMessage } from '../core/supabase_error.ts';
import type { DemoLibrary } from './match.ts';

export type DemoLibraryImporter = () => Promise<DemoLibrary>;

export function demoLibraryLoader(importLibrary: DemoLibraryImporter): (gate: Promise<boolean>) => Promise<DemoLibrary | null> {
	let loaded: DemoLibrary | null = null;
	let inFlight: Promise<DemoLibrary | null> | null = null;
	return async (gate) => {
		if (!(await gate)) return null;
		if (loaded) return loaded;
		inFlight ??= Promise.resolve()
			.then(importLibrary)
			.then(
				(library) => {
					loaded = library;
					return library;
				},
				(e: unknown) => {
					console.warn('exercise demos failed to load', thrownMessage(e));
					return null;
				}
			)
			.finally(() => {
				inFlight = null;
			});
		return inFlight;
	};
}
