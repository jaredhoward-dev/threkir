import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';

import { NEEDS_MORE, guardCommands } from './run_ci_guards.mjs';

const workflow = readFileSync(new URL('../.github/workflows/ci.yml', import.meta.url), 'utf8');

test('both forms a guard step takes are read, once each', () => {
	const text = [
		'        run: node scripts/a.mjs',
		'      - run: node --test scripts/a.test.mjs',
		'          if ! node scripts/b.mjs --strict; then',
		'          if ! node scripts/b.mjs --strict; then',
		'        run: node scripts/c.mjs "$BASE"',
	].join('\n');
	assert.deepEqual(guardCommands(text), [
		'node --test scripts/a.test.mjs',
		'node scripts/a.mjs',
		'node scripts/b.mjs --strict',
	]);
});

test('the real workflow yields its guards, and none that needs more than the tree', () => {
	const commands = guardCommands(workflow);
	assert.ok(commands.length > 100, `only ${commands.length} guards found; did the step form change?`);
	assert.ok(commands.includes('node scripts/check_doc_links.mjs'));
	for (const command of commands) {
		for (const script of Object.keys(NEEDS_MORE)) assert.ok(!command.includes(script), command);
	}
});

test('every left-out guard is still one ci.yml names', () => {
	for (const script of Object.keys(NEEDS_MORE)) assert.ok(workflow.includes(script), `${script} is stale`);
});
