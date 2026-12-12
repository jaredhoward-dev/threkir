import { test } from 'node:test';
import assert from 'node:assert/strict';
import { en } from '../i18n/locales/en.ts';
import { readFileSync } from 'node:fs';
import {
	COURSE_TIME_RECHECK_CAP,
	COURSE_TIME_RECHECK_INTERVAL_MS,
	courseReadsLanded,
	courseTimeLineView,
	courseTimeNeedsScoredRead,
	courseTimeScored,
} from './course_time_line.ts';
import { courseTimeStatus } from './course_time_status.ts';

test('no status renders no line, failed pass or not', () => {
	assert.equal(courseTimeLineView('none', false), null);
	assert.equal(courseTimeLineView('none', true), null);
});

test('a pending time reads as pending while the pass has not failed', () => {
	assert.deepEqual(courseTimeLineView('pending', false), {
		key: 'runDetail.courseTimePending',
		state: 'pending',
		retry: false,
	});
});

test('a pending time whose scoring pass failed says it could not be checked and offers the pass again', () => {
	const view = courseTimeLineView('pending', true);
	assert.deepEqual(view, { key: 'runDetail.courseTimeCheckFailed', state: 'failed', retry: true });
	assert.notEqual(en[view!.key], en['runDetail.courseTimePending']);
	assert.ok(en[view!.key].length > 0);
});

test('timing that never started keeps its own line when the pass failed', () => {
	const expected = { key: 'runDetail.courseTimeNotStarted', state: 'notStarted', retry: false };
	assert.deepEqual(courseTimeLineView('notStarted', false), expected);
	assert.deepEqual(courseTimeLineView('notStarted', true), expected);
});

test('the reads have landed only when both were made for the run on screen', () => {
	assert.equal(courseReadsLanded('run-a', 'run-a', 'run-a'), true);
});

test('a read that failed or has not come back means no line', () => {
	assert.equal(courseReadsLanded('run-a', 'run-a', null), false);
	assert.equal(courseReadsLanded('run-a', null, 'run-a'), false);
	assert.equal(courseReadsLanded('run-a', null, null), false);
});

test("another run's reads, or no run, never count", () => {
	assert.equal(courseReadsLanded('run-b', 'run-a', 'run-b'), false);
	assert.equal(courseReadsLanded('run-b', 'run-b', 'run-a'), false);
	assert.equal(courseReadsLanded(null, null, null), false);
});

test('the server is asked only about a run the recorder timed on a course', () => {
	assert.equal(courseTimeNeedsScoredRead('started'), true);
	assert.equal(courseTimeNeedsScoredRead('finished'), true);
	assert.equal(courseTimeNeedsScoredRead('not_started'), false);
	assert.equal(courseTimeNeedsScoredRead(null), false);
});

test("the server's yes ends the wait whatever the page's own pass did", () => {
	assert.equal(courseTimeScored(false, true), true);
	assert.equal(courseTimeScored(true, true), true);
});

test("the page's own pass still ends the wait before the server has answered", () => {
	assert.equal(courseTimeScored(true, null), true);
	assert.equal(courseTimeScored(true, false), true);
});

test('a no from the server and an answer that was never read both leave the run waiting', () => {
	assert.equal(courseTimeScored(false, false), false);
	assert.equal(courseTimeScored(false, null), false);
});

test('a failed pass on a run the server has scored shows no line and no Retry', () => {
	const base = { timing: 'finished' as const, read: true, times: 0, attempts: 0 };
	const scored = courseTimeStatus({ ...base, scored: courseTimeScored(false, true) });
	assert.equal(courseTimeLineView(scored, true), null);
	const waiting = courseTimeStatus({ ...base, scored: courseTimeScored(false, false) });
	assert.equal(courseTimeLineView(waiting, true)?.state, 'failed');
	const unknown = courseTimeStatus({ ...base, scored: courseTimeScored(false, null) });
	assert.equal(courseTimeLineView(unknown, true)?.state, 'failed');
});

test("the recheck cadence is the phone's", () => {
	const dart = readFileSync(
		new URL('../../../../mobile_android/lib/course_timing_note.dart', import.meta.url),
		'utf8',
	);
	const seconds = /const Duration kCourseTimeRecheckInterval = Duration\(seconds: (\d+)\);/.exec(dart);
	const cap = /const int kCourseTimeRecheckCap = (\d+);/.exec(dart);
	assert.ok(seconds && cap, 'Could not read the phone recheck constants — renamed?');
	assert.equal(COURSE_TIME_RECHECK_INTERVAL_MS, Number(seconds[1]) * 1000);
	assert.equal(COURSE_TIME_RECHECK_CAP, Number(cap[1]));
});
