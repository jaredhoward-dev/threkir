import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
	SESSION_CHECKIN_SCORES,
	isSessionCheckinScore,
	lastSessionCheckin,
	parseSessionCheckin,
	sessionCheckinLabel,
	shouldAskSessionCheckin
} from './session_checkin.ts';

test('the picker offers 0 through 10', () => {
	assert.deepEqual(SESSION_CHECKIN_SCORES, [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10]);
});

test('a score is an integer from 0 to 10', () => {
	assert.equal(isSessionCheckinScore(0), true);
	assert.equal(isSessionCheckinScore(10), true);
	assert.equal(isSessionCheckinScore(11), false);
	assert.equal(isSessionCheckinScore(-1), false);
	assert.equal(isSessionCheckinScore(4.5), false);
	assert.equal(isSessionCheckinScore('4'), false);
});

test('parseSessionCheckin keeps a well-formed check-in', () => {
	assert.deepEqual(parseSessionCheckin({ label: 'Back?', score: 3 }), { label: 'Back?', score: 3 });
});

test('parseSessionCheckin fails closed on a bad shape', () => {
	assert.equal(parseSessionCheckin(null), null);
	assert.equal(parseSessionCheckin([]), null);
	assert.equal(parseSessionCheckin({ label: '', score: 3 }), null);
	assert.equal(parseSessionCheckin({ label: 'Back?', score: 12 }), null);
	assert.equal(parseSessionCheckin({ score: 3 }), null);
});

test('a blank or missing label means the plan does not ask', () => {
	assert.equal(sessionCheckinLabel({ checkin_label: null }), null);
	assert.equal(sessionCheckinLabel({ checkin_label: '   ' }), null);
	assert.equal(sessionCheckinLabel({}), null);
	assert.equal(sessionCheckinLabel({ checkin_label: ' Back? ' }), 'Back?');
});

test('the picker is shown only with health-data consent', () => {
	assert.equal(shouldAskSessionCheckin({ checkin_label: 'Back?' }, true), true);
	assert.equal(shouldAskSessionCheckin({ checkin_label: 'Back?' }, false), false);
	assert.equal(shouldAskSessionCheckin({ checkin_label: null }, true), false);
});

test('the last check-in is the newest valid one of this plan', () => {
	const rows = [
		{ metadata: { session_plan_id: 'other', session_checkin: { label: 'x', score: 9 } } },
		{ metadata: { session_plan_id: 'p1' } },
		{ metadata: { session_plan_id: 'p1', session_checkin: { label: 'x', score: 4 } } },
		{ metadata: { session_plan_id: 'p1', session_checkin: { label: 'x', score: 2 } } }
	];
	assert.deepEqual(lastSessionCheckin(rows, 'p1'), { label: 'x', score: 4 });
});

test('the last check-in passes over a blank label, a bad score and a bad shape', () => {
	const rows = [
		{ metadata: { session_plan_id: 'p1', session_checkin: { label: '  ', score: 3 } } },
		{ metadata: { session_plan_id: 'p1', session_checkin: { label: 'x', score: 11 } } },
		{ metadata: { session_plan_id: 'p1', session_checkin: 'bad' } },
		{ metadata: null },
		{}
	];
	assert.equal(lastSessionCheckin(rows, 'p1'), null);
	const later = [...rows, { metadata: { session_plan_id: 'p1', session_checkin: { label: 'y', score: 0 } } }];
	assert.deepEqual(lastSessionCheckin(later, 'p1'), { label: 'y', score: 0 });
});
