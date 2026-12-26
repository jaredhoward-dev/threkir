import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
	courseClaimAnnouncementKey,
	courseClaimCanRetry,
	courseClaimRefusalKey,
	courseTimeLabel,
	groupCourseTimes,
	parseCourseClaimOutcome,
	withClaimOutcome,
} from './course_claim.ts';

const time = (effort_id: string, state: string, counts_on_boards = state === 'ok') => ({
	effort_id,
	state,
	counts_on_boards,
	added_by_runner: false,
});

test('groupCourseTimes: an unclaimed time is offered, every other state is listed', () => {
	const times = [time('a', 'ok'), time('b', 'unclaimed'), time('c', 'under_review'), time('d', 'excluded')];
	const groups = groupCourseTimes(times);
	assert.deepEqual(
		groups.listed.map((t) => t.effort_id),
		['a', 'c', 'd'],
	);
	assert.deepEqual(
		groups.unclaimed.map((t) => t.effort_id),
		['b'],
	);
});

test('groupCourseTimes: a state this build does not know stays listed, never offered', () => {
	const groups = groupCourseTimes([time('a', 'something_new')]);
	assert.equal(groups.listed.length, 1);
	assert.equal(groups.unclaimed.length, 0);
});

test('groupCourseTimes: no times is two empty groups', () => {
	assert.deepEqual(groupCourseTimes([]), { listed: [], unclaimed: [] });
});

test('parseCourseClaimOutcome: the three states the claim answers', () => {
	assert.equal(parseCourseClaimOutcome('ok'), 'ok');
	assert.equal(parseCourseClaimOutcome('under_review'), 'under_review');
	assert.equal(parseCourseClaimOutcome('excluded'), 'excluded');
});

test('parseCourseClaimOutcome: anything else reads as ok, never as still unclaimed', () => {
	assert.equal(parseCourseClaimOutcome('unclaimed'), 'ok');
	assert.equal(parseCourseClaimOutcome(null), 'ok');
	assert.equal(parseCourseClaimOutcome(undefined), 'ok');
});

test('withClaimOutcome: the claimed time leaves the unclaimed group and the others are untouched', () => {
	const times = [time('a', 'unclaimed', false), time('b', 'unclaimed', false)];
	const next = withClaimOutcome(times, 'a', 'ok');
	assert.deepEqual(
		groupCourseTimes(next).unclaimed.map((t) => t.effort_id),
		['b'],
	);
	assert.equal(next[1], times[1]);
	assert.equal(times[0].state, 'unclaimed');
});

test('withClaimOutcome: an ok claim counts on the board until the reload answers', () => {
	assert.equal(withClaimOutcome([time('a', 'unclaimed', false)], 'a', 'ok')[0].counts_on_boards, true);
});

test('withClaimOutcome: the claimed time is marked as added by the runner, and no other', () => {
	const next = withClaimOutcome([time('a', 'unclaimed', false), time('b', 'ok')], 'a', 'ok');
	assert.deepEqual(
		next.map((t) => t.added_by_runner),
		[true, false],
	);
});

test('withClaimOutcome: a held claim does not count on a board', () => {
	for (const outcome of ['under_review', 'excluded'] as const) {
		const [next] = withClaimOutcome([time('a', 'unclaimed', true)], 'a', outcome);
		assert.equal(next.state, outcome);
		assert.equal(next.counts_on_boards, false);
	}
});

test('courseClaimRefusalKey: a closed course, a time that is gone, and any other failure', () => {
	assert.equal(courseClaimRefusalKey({ code: '55000', message: 'course closed' }), 'courseClaim.closed');
	assert.equal(courseClaimRefusalKey({ code: 'P0002', message: 'not found' }), 'courseClaim.gone');
	assert.equal(courseClaimRefusalKey({ code: '42501' }), 'courseClaim.failed');
	assert.equal(courseClaimRefusalKey(new TypeError('Failed to fetch')), 'courseClaim.failed');
	assert.equal(courseClaimRefusalKey(null), 'courseClaim.failed');
});

test('courseClaimCanRetry: only a refusal on the time itself ends the offer', () => {
	assert.equal(courseClaimCanRetry('courseClaim.gone'), false);
	assert.equal(courseClaimCanRetry('courseClaim.closed'), true);
	assert.equal(courseClaimCanRetry('courseClaim.failed'), true);
});

test('courseTimeLabel: the short name when the course has one, else the full name', () => {
	assert.equal(courseTimeLabel({ course_name: 'Deep Run Park, 10 km (2 laps)', course_short_name: 'Deep Run 10K' }), 'Deep Run 10K');
	assert.equal(courseTimeLabel({ course_name: 'Deep Run Park, 10 km (2 laps)', course_short_name: null }), 'Deep Run Park, 10 km (2 laps)');
});

test('courseClaimAnnouncementKey: on the board only when the time is ok and counts', () => {
	assert.equal(courseClaimAnnouncementKey({ state: 'ok', counts_on_boards: true }), 'courseClaim.addedOnBoard');
	assert.equal(courseClaimAnnouncementKey({ state: 'ok', counts_on_boards: false }), 'courseClaim.addedOffBoard');
});

test('courseClaimAnnouncementKey: a held time is under review, an excluded or missing one is off the board', () => {
	assert.equal(courseClaimAnnouncementKey({ state: 'under_review', counts_on_boards: false }), 'courseClaim.addedUnderReview');
	assert.equal(courseClaimAnnouncementKey({ state: 'excluded', counts_on_boards: false }), 'courseClaim.addedOffBoard');
	assert.equal(courseClaimAnnouncementKey(undefined), 'courseClaim.addedOffBoard');
});
