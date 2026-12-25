/**
 * The demonstrations library for the signed-in user, for a surface that
 * lists movements (docs/features/exercise_demos.md § Where a movement is
 * picked). One read per component, shared by its rows: null while the gate
 * is off or the chunk has not arrived, so nothing is shown and nothing is
 * downloaded. Call it while the component is being set up.
 */
import { auth } from '../stores/auth.svelte.ts';
import { loadExerciseDemos } from './load.ts';
import type { DemoLibrary } from './match.ts';

export function exerciseDemoLibrary(): { readonly current: DemoLibrary | null } {
	let library = $state<DemoLibrary | null>(null);
	$effect(() => {
		const userId = auth.user?.id ?? null;
		library = null;
		let live = true;
		loadExerciseDemos(userId).then(
			(loaded) => {
				if (live) library = loaded;
			},
			(e) => console.warn('exercise demos failed to load', e)
		);
		return () => {
			live = false;
		};
	});
	return {
		get current() {
			return library;
		}
	};
}
