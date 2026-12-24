import { test } from 'node:test';
import assert from 'node:assert/strict';
import { resumeShift } from './plan_resume.ts';

const base = { startIso: '2026-06-01', lastWeekIndex: 11 };

test('paused in week 2, resumed three weeks later: weeks 3 on move back three weeks', () => {
	assert.deepEqual(resumeShift({ ...base, pausedOnIso: '2026-06-17', todayIso: '2026-07-08' }), {
		fromWeekIndex: 3,
		weeks: 3
	});
});

test('paused and resumed inside the same plan week offers nothing', () => {
	assert.equal(resumeShift({ ...base, pausedOnIso: '2026-06-15', todayIso: '2026-06-20' }), null);
});

test('resumed in the very next plan week moves the rest back one week', () => {
	assert.deepEqual(resumeShift({ ...base, pausedOnIso: '2026-06-20', todayIso: '2026-06-22' }), {
		fromWeekIndex: 3,
		weeks: 1
	});
});

test('a pause before the plan started, or an unknown pause date, offers nothing', () => {
	assert.equal(resumeShift({ ...base, pausedOnIso: '2026-05-20', todayIso: '2026-06-22' }), null);
	assert.equal(resumeShift({ ...base, pausedOnIso: null, todayIso: '2026-06-22' }), null);
});

test('a pause in the last week has no later week to move', () => {
	assert.equal(resumeShift({ ...base, pausedOnIso: '2026-08-18', todayIso: '2026-09-15' }), null);
});

test('a second pause past the number of weeks still moves the weeks an earlier resume pushed out', () => {
	// Twelve weeks, the last nine moved back three: indexes 0 to 2 and 6 to 14.
	const moved = { ...base, lastWeekIndex: 14 };
	assert.deepEqual(resumeShift({ ...moved, pausedOnIso: '2026-08-26', todayIso: '2026-09-09' }), {
		fromWeekIndex: 13,
		weeks: 2
	});
	assert.deepEqual(resumeShift({ ...moved, pausedOnIso: '2026-09-02', todayIso: '2026-09-09' }), {
		fromWeekIndex: 14,
		weeks: 1
	});
	assert.equal(resumeShift({ ...moved, pausedOnIso: '2026-09-09', todayIso: '2026-09-23' }), null);
});

test('a plan with no weeks offers nothing', () => {
	assert.equal(
		resumeShift({ ...base, lastWeekIndex: -1, pausedOnIso: '2026-06-02', todayIso: '2026-06-22' }),
		null
	);
});

test('a very long pause is capped at 52 weeks', () => {
	assert.deepEqual(resumeShift({ ...base, pausedOnIso: '2026-06-02', todayIso: '2028-06-02' }), {
		fromWeekIndex: 1,
		weeks: 52
	});
});

test('an unreadable date offers nothing rather than reading as week 0', () => {
	assert.equal(resumeShift({ ...base, pausedOnIso: 'not-a-date', todayIso: '2026-07-08' }), null);
});
