import { test } from 'node:test';
import assert from 'node:assert/strict';
import { en } from '../i18n/locales/en.ts';
import {
	courseTimeLineKey,
	courseTimeStatus,
	readCourseTiming,
	type CourseTimeInput,
	courseStampsChanged,
} from './course_time_status.ts';

const at = (state: string, added_by_runner = false) => ({ state, added_by_runner });
const ok = at('ok');
const unclaimed = at('unclaimed');

function input(over: Partial<CourseTimeInput> = {}): CourseTimeInput {
	return { timing: 'finished', read: true, scored: false, times: [], attempts: 0, ...over };
}

test('readCourseTiming reads the three known values', () => {
	assert.equal(readCourseTiming({ course_timing: 'not_started' }), 'not_started');
	assert.equal(readCourseTiming({ course_timing: 'started' }), 'started');
	assert.equal(readCourseTiming({ course_timing: 'finished' }), 'finished');
});

test('readCourseTiming answers null for an absent, unknown or malformed value', () => {
	assert.equal(readCourseTiming(null), null);
	assert.equal(readCourseTiming(undefined), null);
	assert.equal(readCourseTiming({}), null);
	assert.equal(readCourseTiming({ course_timing: 'paused' }), null);
	assert.equal(readCourseTiming({ course_timing: 1 }), null);
	assert.equal(readCourseTiming(['finished']), null);
	assert.equal(readCourseTiming('finished'), null);
});

test('a run on no course says nothing', () => {
	assert.equal(courseTimeStatus(input({ timing: null })), 'none');
	assert.equal(courseTimeStatus(input({ timing: null, scored: true })), 'none');
});

test('nothing shows before the times and attempts have been read', () => {
	assert.equal(courseTimeStatus(input({ read: false })), 'none');
	assert.equal(courseTimeStatus(input({ read: false, timing: 'not_started' })), 'none');
});

test('a finished or started course is pending until the run is scored', () => {
	assert.equal(courseTimeStatus(input({ timing: 'finished' })), 'pending');
	assert.equal(courseTimeStatus(input({ timing: 'started' })), 'pending');
});

test('a scored run with no time and no attempt says nothing', () => {
	assert.equal(courseTimeStatus(input({ timing: 'finished', scored: true })), 'none');
	assert.equal(courseTimeStatus(input({ timing: 'started', scored: true })), 'none');
});

test('timing that never started says so, scored or not', () => {
	assert.equal(courseTimeStatus(input({ timing: 'not_started' })), 'notStarted');
	assert.equal(courseTimeStatus(input({ timing: 'not_started', scored: true })), 'notStarted');
});

test('a time on the run wins over every line', () => {
	assert.equal(courseTimeStatus(input({ times: [ok] })), 'none');
	assert.equal(courseTimeStatus(input({ timing: 'started', times: [ok, at('under_review')] })), 'none');
	assert.equal(courseTimeStatus(input({ timing: 'not_started', times: [at('excluded')] })), 'none');
});

test('a time on a course the run did not choose leaves the line for the chosen one', () => {
	assert.equal(courseTimeStatus(input({ times: [unclaimed] })), 'pending');
	assert.equal(courseTimeStatus(input({ timing: 'started', times: [unclaimed, unclaimed] })), 'pending');
	assert.equal(courseTimeStatus(input({ timing: 'not_started', times: [unclaimed] })), 'notStarted');
	assert.equal(courseTimeStatus(input({ times: [unclaimed], scored: true })), 'none');
	assert.equal(courseTimeStatus(input({ times: [unclaimed], attempts: 1 })), 'none');
	assert.equal(courseTimeStatus(input({ times: [unclaimed, ok] })), 'none');
});

test('a time the runner added to the board leaves the line for the chosen course', () => {
	const added = at('ok', true);
	assert.equal(courseTimeStatus(input({ times: [added] })), 'pending');
	assert.equal(courseTimeStatus(input({ times: [at('under_review', true)] })), 'pending');
	assert.equal(courseTimeStatus(input({ timing: 'not_started', times: [added] })), 'notStarted');
	assert.equal(courseTimeStatus(input({ times: [added], scored: true })), 'none');
	assert.equal(courseTimeStatus(input({ times: [added, ok] })), 'none');
});

test('an attempt card wins over every line', () => {
	assert.equal(courseTimeStatus(input({ attempts: 1 })), 'none');
	assert.equal(courseTimeStatus(input({ timing: 'started', attempts: 1 })), 'none');
	assert.equal(courseTimeStatus(input({ timing: 'not_started', attempts: 1 })), 'none');
});

test('each shown status has its own sentence and none has no key', () => {
	assert.equal(courseTimeLineKey('none'), null);
	const pending = courseTimeLineKey('pending');
	const notStarted = courseTimeLineKey('notStarted');
	assert.equal(pending, 'runDetail.courseTimePending');
	assert.equal(notStarted, 'runDetail.courseTimeNotStarted');
	assert.ok(en[pending!].length > 0);
	assert.ok(en[notStarted!].length > 0);
	assert.notEqual(en[pending!], en[notStarted!]);
});

test('a re-score shows as a rewritten stamp, an effort gone or an effort added', () => {
	assert.equal(courseStampsChanged({ a: '1', b: null }, { a: '2', b: null }), true);
	assert.equal(courseStampsChanged({ a: '1', b: null }, { a: '1', b: '2' }), true);
	assert.equal(courseStampsChanged({ a: '1', b: '1' }, { a: '1' }), true);
	assert.equal(courseStampsChanged({ a: '1' }, {}), true);
	assert.equal(courseStampsChanged({ a: '1' }, { a: '1', b: '1' }), true);
	assert.equal(courseStampsChanged({ a: null }, { b: null }), true);
});

test('the same stamps are a re-score still waiting', () => {
	assert.equal(courseStampsChanged({ a: '1', b: null }, { b: null, a: '1' }), false);
	assert.equal(courseStampsChanged({}, {}), false);
});
