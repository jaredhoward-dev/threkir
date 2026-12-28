import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import {
	COURSE_LINK_RECHECK_CAP,
	COURSE_TIME_PENDING_WINDOW_MS,
	COURSE_TIME_RECHECK_CAP,
	COURSE_TIME_RECHECK_INTERVAL_MS,
	courseLinkCheckAfter,
	courseReadsLanded,
	courseRunEndedAtMs,
	courseTimeLineView,
	courseTimeNeedsScoredRead,
	courseTimeScored,
} from './course_time_line.ts';
import { courseTimeStatus } from './course_time_status.ts';

test('no status renders no line', () => {
	assert.equal(courseTimeLineView('none'), null);
});

test('a pending time reads as pending', () => {
	assert.deepEqual(courseTimeLineView('pending'), { key: 'runDetail.courseTimePending', state: 'pending' });
});

test('timing that never started has its own line', () => {
	assert.deepEqual(courseTimeLineView('notStarted'), { key: 'runDetail.courseTimeNotStarted', state: 'notStarted' });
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

const ENDED = Date.parse('2026-12-14T08:00:00Z');

test("the server's yes ends the wait at once", () => {
	assert.equal(courseTimeScored(true, ENDED, ENDED + 1_000), true);
});

test('a no, or an answer never read, leaves a recent run waiting', () => {
	assert.equal(courseTimeScored(false, ENDED, ENDED + 60_000), false);
	assert.equal(courseTimeScored(null, ENDED, ENDED + 60_000), false);
	assert.equal(courseTimeScored(null, ENDED, ENDED + COURSE_TIME_PENDING_WINDOW_MS - 1), false);
});

test('24 hours after the run ended the line stops promising a time', () => {
	assert.equal(courseTimeScored(false, ENDED, ENDED + COURSE_TIME_PENDING_WINDOW_MS), true);
	assert.equal(courseTimeScored(null, ENDED, ENDED + COURSE_TIME_PENDING_WINDOW_MS + 1), true);
});

test('a run with no readable end is not held as pending', () => {
	assert.equal(courseTimeScored(null, null, ENDED), true);
});

test('the run ends at the later of start plus duration and its last fix', () => {
	assert.equal(courseRunEndedAtMs('2026-12-14T07:00:00Z', 1800, null), Date.parse('2026-12-14T07:30:00Z'));
	assert.equal(
		courseRunEndedAtMs('2026-12-14T07:00:00Z', 1800, '2026-12-14T07:40:00Z'),
		Date.parse('2026-12-14T07:40:00Z'),
	);
	assert.equal(
		courseRunEndedAtMs('2026-12-14T07:00:00Z', 1800, '2026-12-14T07:10:00Z'),
		Date.parse('2026-12-14T07:30:00Z'),
	);
	assert.equal(courseRunEndedAtMs('not a date', 1800, null), null);
});

test('only a scored run drops the pending line', () => {
	const base = { timing: 'finished' as const, read: true, times: [], attempts: 0 };
	assert.equal(courseTimeLineView(courseTimeStatus({ ...base, scored: true })), null);
	assert.equal(courseTimeLineView(courseTimeStatus({ ...base, scored: false }))?.state, 'pending');
});

test("the recheck cadence and the pending window are the phone's", () => {
	const dart = readFileSync(
		new URL('../../../../mobile_android/lib/course_timing_note.dart', import.meta.url),
		'utf8',
	);
	const seconds = /const Duration kCourseTimeRecheckInterval = Duration\(seconds: (\d+)\);/.exec(dart);
	const cap = /const int kCourseTimeRecheckCap = (\d+);/.exec(dart);
	assert.ok(seconds && cap, 'Could not read the phone recheck constants — renamed?');
	assert.equal(COURSE_TIME_RECHECK_INTERVAL_MS, Number(seconds[1]) * 1000);
	assert.equal(COURSE_TIME_RECHECK_CAP, Number(cap[1]));
	const linkCap = /const int kCourseLinkRecheckCap = (\d+);/.exec(dart);
	assert.ok(linkCap, 'Could not read the phone link recheck cap — renamed?');
	assert.equal(COURSE_LINK_RECHECK_CAP, Number(linkCap[1]));
	const window = /const Duration kCourseTimePendingWindow = Duration\(hours: (\d+)\);/.exec(dart);
	assert.ok(window, 'Could not read the phone pending window — renamed?');
	assert.equal(COURSE_TIME_PENDING_WINDOW_MS, Number(window[1]) * 3_600_000);
});

test('after a link, only times read after the server said it scored the run settle them', () => {
	assert.equal(courseLinkCheckAfter({ scored: true, timesRead: true, checks: 1 }), 'settled');
	assert.equal(courseLinkCheckAfter({ scored: false, timesRead: true, checks: 1 }), 'checking');
	assert.equal(courseLinkCheckAfter({ scored: true, timesRead: false, checks: 1 }), 'checking');
});

test('the checks after a link end at the cap, and the last one can still settle them', () => {
	const last = COURSE_LINK_RECHECK_CAP;
	assert.equal(courseLinkCheckAfter({ scored: false, timesRead: true, checks: last - 1 }), 'checking');
	assert.equal(courseLinkCheckAfter({ scored: false, timesRead: true, checks: last }), 'slow');
	assert.equal(courseLinkCheckAfter({ scored: true, timesRead: false, checks: last }), 'slow');
	assert.equal(courseLinkCheckAfter({ scored: true, timesRead: true, checks: last }), 'settled');
});
