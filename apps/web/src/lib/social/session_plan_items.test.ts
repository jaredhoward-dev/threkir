import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { savableSessionItems } from './session_plan_items';

test('an unnamed rest is kept; an unnamed move is dropped', () => {
	const rows = [
		{ movement_name: 'Squat', kind: 'hold' as const },
		{ movement_name: '', kind: 'rest' as const },
		{ movement_name: '  ', kind: 'reps' as const },
		{ movement_name: 'Breathe', kind: 'rest' as const }
	];
	assert.deepEqual(
		savableSessionItems(rows).map((r) => r.movement_name),
		['Squat', '', 'Breathe']
	);
});

test('the session plan editor saves through savableSessionItems', () => {
	const source = readFileSync(resolve('src/lib/components/SessionPlanEditor.svelte'), 'utf-8');
	assert.match(source, /const validItems = savableSessionItems\(items\);/);
});
