import { test } from 'node:test';
import assert from 'node:assert/strict';
import { en } from '../i18n/locales/en.ts';
import { courseTimeLineView } from './course_time_line.ts';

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
