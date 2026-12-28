import { readFileSync } from 'node:fs';
import { transformSync } from 'esbuild';
import { compileModule } from 'svelte/compiler';

/// A `.svelte.ts` module as browser JavaScript, for a test that bundles a real
/// component with esbuild, which leaves runes as they are.
export function svelteModuleJs(path: string): string {
	const { code } = transformSync(readFileSync(path, 'utf8'), { loader: 'ts', tsconfigRaw: {}, target: 'esnext' });
	return compileModule(code, { generate: 'client', filename: path }).js.code;
}
