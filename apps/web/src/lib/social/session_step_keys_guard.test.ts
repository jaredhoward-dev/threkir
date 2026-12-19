// A session step's itemId repeats once per block round, and every inserted
// rest of a block shares `<blockId>:rest` (decisions § 3033), so a keyed
// `{#each}` on itemId throws Svelte's `each_key_duplicate` on any plan with
// rounds or rests — in production too. Step lists key on `step.key`, which
// expandSessionSteps makes unique within the expansion.

import { test } from 'node:test';
import { strict as assert } from 'node:assert';
import { readdirSync, readFileSync } from 'node:fs';
import { join, resolve } from 'node:path';

function svelteFiles(dir: string): string[] {
	return readdirSync(dir, { withFileTypes: true }).flatMap((entry) => {
		const path = join(dir, entry.name);
		if (entry.isDirectory()) return svelteFiles(path);
		return entry.name.endsWith('.svelte') ? [path] : [];
	});
}

const STEP_PAGES = [
	'src/routes/sessions/[id]/+page.svelte',
	'src/routes/share/session/[id]/+page.svelte',
	'src/routes/clubs/[slug]/events/[id]/+page.svelte'
];

test('no keyed each block keys on an itemId', () => {
	const offenders = svelteFiles(resolve('src')).filter((file) =>
		/\{#each\b[^}]*\([^)]*\.itemId\b[^)]*\)\s*\}/.test(readFileSync(file, 'utf-8'))
	);
	assert.deepEqual(offenders, []);
});

test('every session step list keys on step.key', () => {
	for (const page of STEP_PAGES) {
		const source = readFileSync(resolve(page), 'utf-8');
		assert.match(source, /\{#each \w+(?:\.steps)? as step \(step\.key\)\}/, page);
	}
});
