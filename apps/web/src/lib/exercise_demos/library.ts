/**
 * Every pose and how-to file, in one chunk. Reached only through the dynamic
 * import in `load.ts`, so a visitor with the gate off downloads none of it.
 */
import type { DemoLibrary, ExerciseHowto } from './match.ts';
import type { DemoMovement } from './pose.ts';

const HOWTOS = import.meta.glob<ExerciseHowto>('./howto/en/*.json', { eager: true, import: 'default' });
const MOVEMENTS = import.meta.glob<DemoMovement>('./movements/*.json', { eager: true, import: 'default' });

export const DEMO_LIBRARY: DemoLibrary = {
	howtos: Object.values(HOWTOS),
	movements: Object.values(MOVEMENTS),
};
