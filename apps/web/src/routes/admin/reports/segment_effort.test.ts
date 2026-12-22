import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
	EFFORT_REASON_MAX,
	EFFORT_STATE_LABELS,
	effortActions,
	effortReasonValid,
	trimEffortReason,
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

test('effortReasonValid: counts characters, not UTF-16 units', () => {
	// Each emoji is two UTF-16 units; the server's length() counts one.
	assert.equal(effortReasonValid('\u{1F3C3}'.repeat(EFFORT_REASON_MAX)), true);
	assert.equal(effortReasonValid('\u{1F3C3}'.repeat(EFFORT_REASON_MAX + 1)), false);
});

test('trimEffortReason: trims tabs and newlines, keeps inner whitespace', () => {
	assert.equal(trimEffortReason('\t\n Recorded as a ride. \r\n'), 'Recorded as a ride.');
	assert.equal(trimEffortReason('two  words'), 'two  words');
	assert.equal(effortReasonValid('\t\n\r '), false);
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
	assert.equal(new Set(keys).size, 4);
});

test('effortActions: an unclaimed time offers no decision', () => {
	assert.deepEqual(effortActions('unclaimed'), []);
});

test('EFFORT_STATE_LABELS: an unclaimed time has its own label, not the ok one', () => {
	assert.equal(EFFORT_STATE_LABELS.unclaimed, 'courseClaim.adminState');
});
