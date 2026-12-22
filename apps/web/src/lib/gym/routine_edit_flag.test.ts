import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { test } from 'node:test';

const read = (path: string) => readFileSync(resolve(path), 'utf-8');

test('editing a routine is off unless the flag is truthy, on the button and on the page itself', () => {
	assert.match(read('src/lib/gym/routine_edit_flag.ts'), /isTruthyFlagValue\(PUBLIC_GYM_ROUTINE_EDIT_ENABLED\)/);
	assert.match(read('src/routes/gym/routines/[id]/+page.svelte'), /\{#if isOwner && gymRoutineEditEnabled\(\)\}\s*<a[^>]*\/edit/);
	const edit = read('src/routes/gym/routines/[id]/edit/+page.svelte');
	const guard = edit.indexOf('if (!gymRoutineEditEnabled())');
	assert.ok(guard > 0 && guard < edit.indexOf('await load();\n\t\tif (isOwner)'), 'the page leaves before it loads anything');
});
