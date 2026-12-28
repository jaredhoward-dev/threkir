import { test } from 'node:test';
import assert from 'node:assert/strict';
import { effortStanding, parseSegmentEffortState } from './effort_state.ts';

test('effortStanding: an ok effort shows its rank', () => {
	assert.deepEqual(effortStanding({ state: 'ok', state_reason: null }, 4), { kind: 'rank', rank: 4 });
});

test('effortStanding: an ok effort with no rank stays unknown', () => {
	assert.deepEqual(effortStanding({ state: 'ok' }, null), { kind: 'rank', rank: null });
});

test('effortStanding: an excluded effort names its state and reason in place of the rank', () => {
	assert.deepEqual(effortStanding({ state: 'excluded', state_reason: '  GPS jumped across the park. ' }, null), {
		kind: 'held',
		labelKey: 'segmentEfforts.stateExcluded',
		reason: 'GPS jumped across the park.',
	});
});

test('effortStanding: an under-review effort with no reason names its state only', () => {
	assert.deepEqual(effortStanding({ state: 'under_review', state_reason: '   ' }, null), {
		kind: 'held',
		labelKey: 'segmentEfforts.stateUnderReview',
		reason: null,
	});
});

test('effortStanding: a held effort never shows a rank, even when one arrives', () => {
	assert.equal(effortStanding({ state: 'excluded', state_reason: null }, 1).kind, 'held');
});

test('effortStanding: a row without a state (a board row) keeps the rank', () => {
	assert.deepEqual(effortStanding({}, 2), { kind: 'rank', rank: 2 });
	assert.deepEqual(effortStanding({ state: null }, 2), { kind: 'rank', rank: 2 });
});

test('effortStanding: a state this build cannot name is no place, even when a rank arrives', () => {
	const standing = { kind: 'unknown', labelKey: 'segmentEfforts.rankUnknown' };
	assert.deepEqual(effortStanding({ state: 'something_new', state_reason: 'x' }, 1), standing);
	assert.deepEqual(effortStanding({ state: '' }, 1), standing);
});

test('effortStanding: an unclaimed time is not on the board, never a rank, even when one arrives', () => {
	const standing = { kind: 'unclaimed', labelKey: 'courseClaim.notOnBoard' };
	assert.deepEqual(effortStanding({ state: 'unclaimed', state_reason: null }, null), standing);
	assert.deepEqual(effortStanding({ state: 'unclaimed' }, 3), standing);
});

test('parseSegmentEffortState: the four states the column holds read as themselves', () => {
	for (const state of ['ok', 'excluded', 'under_review', 'unclaimed']) {
		assert.equal(parseSegmentEffortState(state), state);
	}
});

test('parseSegmentEffortState: a state this build cannot name is unknown, never ok', () => {
	for (const raw of ['held_for_audit', 'OK', ' ok', '', 'toString', 'constructor', null, undefined, 0, {}]) {
		assert.equal(parseSegmentEffortState(raw), 'unknown');
	}
});
