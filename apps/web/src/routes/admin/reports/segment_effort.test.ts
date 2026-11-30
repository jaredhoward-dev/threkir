import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
	EFFORT_REASON_MAX,
	EFFORT_STATE_LABELS,
	effortActions,
	effortReasonValid,
	parseEffortId,
} from './segment_effort.ts';

test('effortActions: an ok effort can be excluded or held, not restored', () => {
	assert.deepEqual(
		effortActions('ok').map((a) => a.state),
		['excluded', 'under_review'],
	);
	assert.ok(effortActions('ok').every((a) => a.destructive));
});

test('effortActions: an excluded effort can be restored or moved to review', () => {
	const actions = effortActions('excluded');
	assert.deepEqual(
		actions.map((a) => a.state),
		['under_review', 'ok'],
	);
	assert.equal(actions.find((a) => a.state === 'ok')?.destructive, false);
});

test('effortActions: an effort under review can be excluded or restored', () => {
	assert.deepEqual(
		effortActions('under_review').map((a) => a.state),
		['excluded', 'ok'],
	);
});

test('effortReasonValid: the server bound, after trimming', () => {
	assert.equal(effortReasonValid(''), false);
	assert.equal(effortReasonValid('   '), false);
	assert.equal(effortReasonValid('Recorded as a ride.'), true);
	assert.equal(effortReasonValid('x'.repeat(EFFORT_REASON_MAX)), true);
	assert.equal(effortReasonValid(`  ${'x'.repeat(EFFORT_REASON_MAX)}  `), true);
	assert.equal(effortReasonValid('x'.repeat(EFFORT_REASON_MAX + 1)), false);
});

test('parseEffortId: a uuid, trimmed and lowercased, or null', () => {
	assert.equal(
		parseEffortId(' AEA3AEA3-0000-0000-0000-0000000000F2 '),
		'aea3aea3-0000-0000-0000-0000000000f2',
	);
	assert.equal(parseEffortId('not-an-id'), null);
	assert.equal(parseEffortId(null), null);
	assert.equal(parseEffortId(''), null);
});

test('EFFORT_STATE_LABELS: one label per state, all distinct', () => {
	const keys = Object.values(EFFORT_STATE_LABELS);
	assert.equal(new Set(keys).size, 3);
});
