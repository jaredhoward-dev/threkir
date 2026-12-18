import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
	SESSION_CHECKIN_SCORES,
	isSessionCheckinScore,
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
