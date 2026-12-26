// Invocation: npx tsx --test src/lib/parks/alert_activity.test.ts

import { test } from 'node:test';
import { strict as assert } from 'node:assert';

import { isQuiet, outcomeRows, parseParkAlertActivity } from './alert_activity.ts';

const course = {
	id: 4,
	at: '2026-12-20T11:41:09.5+00:00',
	course_name: 'Meadow Loop',
	course_slug: 'meadow-loop',
	park_name: 'Test Park',
	park_slug: 'test-park',
	region_code: 'US-VA',
	alert_title: 'Fire closure',
	url: 'https://www.nps.gov/zzzz/conditions.htm',
};
const none = { closed: 0, dismissed: 0, reviewed: 0, waiting: 0, ambiguous: 0 };
const answer = (over: Record<string, unknown> = {}) => ({
	reopen_enabled: false,
	close_enabled: false,
	outcomes: none,
	changes: [],
	held: [],
	would_close: [],
	...over,
});

test('a full answer is read whole', () => {
	const a = parseParkAlertActivity(
		answer({
			reopen_enabled: true,
			outcomes: { ...none, closed: 2, ambiguous: 1 },
			changes: [{ ...course, action: 'reopen', source: 'alert', note: 'NPS alert ended: Fire closure' }],
			held: [{ ...course, reason: 'end_date', reopens_on: '2026-12-20' }],
		}),
	);
	assert.equal(a.reopenEnabled, true);
	assert.equal(a.outcomes.closed, 2);
	assert.equal(a.changes[0].source, 'alert');
	assert.equal(a.changes[0].url, course.url);
	assert.deepEqual([a.held[0].reason, a.held[0].reopens_on], ['end_date', '2026-12-20']);
	assert.equal(isQuiet(a), false);
});

test('a change no alert made has no title or link', () => {
	const { alert_title: _title, url: _url, ...bare } = course;
	const a = parseParkAlertActivity(
		answer({ changes: [{ ...bare, url: null, action: 'close', source: 'season', note: null }] }),
	);
	assert.deepEqual([a.changes[0].alert_title, a.changes[0].url, a.changes[0].note], [null, null, null]);
});

test('a job this build does not know is shown as other, not dropped', () => {
	const a = parseParkAlertActivity(answer({ changes: [{ ...course, action: 'close', source: 'page_watch', note: null }] }));
	assert.equal(a.changes[0].source, 'other');
});

test('an answer that cannot be read throws rather than reading as nothing happened', () => {
	const { ambiguous: _ambiguous, ...short } = none;
	for (const bad of [
		null,
		[],
		{},
		answer({ outcomes: short }),
		answer({ outcomes: { ...none, waiting: '3' } }),
		answer({ changes: null }),
		answer({ changes: [{ ...course, action: 'hide', source: 'alert', note: null }] }),
		answer({ held: [{ ...course, reason: 'because', reopens_on: null }] }),
		answer({ held: [{ ...course, course_slug: 7, reason: 'end_date', reopens_on: null }] }),
		answer({ close_enabled: 'no' }),
		answer({ would_close: undefined }),
		answer({ would_close: [{ ...course, matched_trail: 4 }] }),
	]) {
		assert.throws(() => parseParkAlertActivity(bad), /unreadable/);
	}
});

test('a would-be closure is read with its alert, its course and the trail the alert closes', () => {
	const a = parseParkAlertActivity(
		answer({ close_enabled: true, would_close: [{ ...course, matched_trail: 'Limberlost Trail' }, { ...course, id: 5 }] }),
	);
	assert.equal(a.closeEnabled, true);
	assert.deepEqual(
		a.wouldClose.map((r) => [r.id, r.course_slug, r.alert_title, r.url, r.matched_trail]),
		[
			[4, 'meadow-loop', 'Fire closure', course.url, 'Limberlost Trail'],
			[5, 'meadow-loop', 'Fire closure', course.url, null],
		],
	);
	assert.equal(isQuiet(a), false);
});

test('the counts put what still needs a person first', () => {
	assert.deepEqual(
		outcomeRows({ closed: 1, dismissed: 2, reviewed: 3, waiting: 4, ambiguous: 5 }).map((r) => [r.outcome, r.count]),
		[['waiting', 4], ['ambiguous', 5], ['closed', 1], ['reviewed', 3], ['dismissed', 2]],
	);
});

test('nothing at all is quiet, and one waiting alert is not', () => {
	assert.equal(isQuiet(parseParkAlertActivity(answer())), true);
	assert.equal(isQuiet(parseParkAlertActivity(answer({ outcomes: { ...none, waiting: 1 } }))), false);
});
