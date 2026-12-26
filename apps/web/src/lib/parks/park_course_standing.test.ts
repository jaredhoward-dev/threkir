import { test } from 'node:test';
import assert from 'node:assert/strict';
import { en } from '../i18n/locales/en.ts';
import { interpolate } from '../i18n/interpolate.ts';
import type { MessageKey } from '../i18n/messages.ts';
import type { RunParkCourseTime } from './park_courses.ts';
import {
	ON_FOOT_ACTIVITY_TYPES,
	appealNoteValid,
	appealView,
	isOnFootActivity,
	parkCourseStandingNotes,
	parkCourseTimesFor,
	parkCourseTimesRechecking,
	runBoardBlock,
} from './park_course_standing.ts';

const t = (key: MessageKey, params?: Record<string, string | number>) => interpolate(en[key], params, 'en');
const opts = { activityType: 'cycle', activityLabel: 'Ride', formatTime: (s: number) => `${Math.floor(s / 60)}:${String(s % 60).padStart(2, '0')}` };

function time(over: Partial<RunParkCourseTime> = {}): RunParkCourseTime {
	return {
		effort_id: 'e1',
		course_name: 'Lake Loop',
		course_short_name: null,
		course_slug: 'lake-loop',
		park_name: 'Pocahontas State Park',
		park_slug: 'pocahontas',
		region_code: 'US-VA',
		time_seconds: 1302,
		season: 2026,
		season_rank: null,
		month: 11,
		month_rank: null,
		state: 'ok',
		state_reason: null,
		counts_on_boards: true,
		appeal_status: null,
		added_by_runner: false,
		...over,
	};
}

test('provenance names its own reason; with none, the activity type is the one left', () => {
	assert.equal(runBoardBlock(null), 'activity');
	assert.equal(runBoardBlock({}), 'activity');
	assert.equal(runBoardBlock({ import_provenance: 'recorded' }), 'activity');
	assert.equal(runBoardBlock({ import_provenance: null }), 'activity');
	assert.equal(runBoardBlock({ import_provenance: 'manual' }), 'manual');
	assert.equal(runBoardBlock({ import_provenance: 'trainer' }), 'trainer');
	assert.equal(runBoardBlock({ import_provenance: 'flagged' }), 'flagged');
	assert.equal(runBoardBlock({ import_provenance: 'gps_watch' }), 'imported');
});

test('an ok time on a run that counts says nothing', () => {
	assert.deepEqual(parkCourseStandingNotes([time()], {}, opts, t), []);
});

test('an excluded time names the course, the time and the reason the decider wrote', () => {
	const notes = parkCourseStandingNotes(
		[time({ state: 'excluded', state_reason: 'The pace on this stretch is faster than a person can run.' })],
		{},
		opts,
		t,
	);
	assert.deepEqual(notes, [
		{
			id: 'e1',
			text: "Lake Loop: your 21:42 isn't on the board. The pace on this stretch is faster than a person can run.",
			action: { kind: 'appeal', effortId: 'e1', label: 'Lake Loop · 21:42' },
			appealStatus: null,
		},
	]);
});

test('an under-review time says it is off the board until someone has checked it', () => {
	const [note] = parkCourseStandingNotes([time({ state: 'under_review', state_reason: 'Three runners flagged it.' })], {}, opts, t);
	assert.equal(
		note.text,
		"Lake Loop: your 21:42 is under review, and it's off the board until someone has checked it. Three runners flagged it.",
	);
});

test('a blank reason falls back to the sentence without one', () => {
	const [note] = parkCourseStandingNotes([time({ state: 'excluded', state_reason: '  ' })], {}, opts, t);
	assert.equal(note.text, "Lake Loop: your 21:42 isn't on the board.");
});

test('a state this build does not know is left out', () => {
	assert.deepEqual(parkCourseStandingNotes([time({ state: 'archived' })], {}, opts, t), []);
});

test('the run-level note follows the per-time notes and names the activity', () => {
	const notes = parkCourseStandingNotes(
		[time({ state: 'excluded', state_reason: 'Wrong.' }), time({ effort_id: 'e2', counts_on_boards: false })],
		{},
		opts,
		t,
	);
	assert.deepEqual(
		notes.map((n) => n.id),
		['e1', 'run'],
	);
	assert.equal(
		notes[1].text,
		"This run's course times aren't on the boards because its activity type is Ride. Boards count only runs, walks and hikes on foot.",
	);
});

test('each provenance reason has its own sentence', () => {
	for (const [provenance, phrase] of [
		['manual', 'entered by hand'],
		['trainer', 'treadmill or trainer'],
		['flagged', 'Strava flagged'],
		['gps_watch', 'how it was imported'],
	] as const) {
		const [note] = parkCourseStandingNotes(
			[time({ counts_on_boards: false })],
			{ import_provenance: provenance },
			opts,
			t,
		);
		assert.match(note.text, new RegExp(phrase));
	}
});

test('a run with no course time, or only counted ones, gets no run-level note', () => {
	assert.deepEqual(parkCourseStandingNotes([], { import_provenance: 'manual' }, opts, t), []);
	assert.deepEqual(parkCourseStandingNotes([time()], { import_provenance: 'manual' }, opts, t), []);
});

test('an excluded or under-review time offers an appeal; an ok one does not', () => {
	const notes = parkCourseStandingNotes(
		[time({ state: 'under_review' }), time({ effort_id: 'e2' }), time({ effort_id: 'e3', state: 'excluded' })],
		{},
		opts,
		t,
	);
	assert.deepEqual(
		notes.map((n) => [n.id, n.action?.kind]),
		[
			['e1', 'appeal'],
			['e3', 'appeal'],
		],
	);
});

test('the activity note offers the activity change; a provenance note offers nothing', () => {
	const [activity] = parkCourseStandingNotes([time({ counts_on_boards: false })], {}, opts, t);
	assert.deepEqual(activity.action, { kind: 'activity' });
	for (const provenance of ['manual', 'trainer', 'flagged', 'gps_watch']) {
		const [note] = parkCourseStandingNotes([time({ counts_on_boards: false })], { import_provenance: provenance }, opts, t);
		assert.equal(note.action, undefined);
	}
});

test('a run already on foot says its times are being checked again and offers nothing', () => {
	for (const activityType of [...ON_FOOT_ACTIVITY_TYPES, null]) {
		const [note] = parkCourseStandingNotes([time({ counts_on_boards: false })], {}, { ...opts, activityType }, t);
		assert.equal(note.action, undefined);
		assert.equal(note.text, en['runDetail.parkCourseRechecking']);
	}
});

test('parkCourseTimesRechecking: only an uncounted ok time on a run already on foot', () => {
	const off = [time({ counts_on_boards: false })];
	assert.equal(parkCourseTimesRechecking(off, {}, 'run'), true);
	assert.equal(parkCourseTimesRechecking(off, {}, null), true);
	assert.equal(parkCourseTimesRechecking(off, {}, 'cycle'), false);
	assert.equal(parkCourseTimesRechecking(off, { import_provenance: 'manual' }, 'run'), false);
	assert.equal(parkCourseTimesRechecking([time()], {}, 'run'), false);
	assert.equal(parkCourseTimesRechecking([time({ state: 'excluded', counts_on_boards: false })], {}, 'run'), false);
	assert.equal(parkCourseTimesRechecking([], {}, 'run'), false);
});

test('isOnFootActivity: the four on-foot types and a missing type count; a ride does not', () => {
	assert.deepEqual(ON_FOOT_ACTIVITY_TYPES, ['run', 'walk', 'hike', 'stroller']);
	assert.equal(isOnFootActivity(null), true);
	assert.equal(isOnFootActivity(undefined), true);
	assert.equal(isOnFootActivity('hike'), true);
	assert.equal(isOnFootActivity('cycle'), false);
	assert.equal(isOnFootActivity('ski'), false);
});

test("parkCourseTimesFor: run A's read never explains run B", () => {
	const read = { runId: 'run-a', times: [time({ state: 'excluded', state_reason: 'Recorded as a ride.' })] };
	assert.equal(parkCourseTimesFor(read, 'run-a').length, 1);
	assert.deepEqual(parkCourseTimesFor(read, 'run-b'), []);
	assert.deepEqual(parkCourseTimesFor(read, null), []);
	assert.deepEqual(parkCourseTimesFor(null, 'run-a'), []);
});

test('the appeal note carries the server\'s appeal state (decisions § 2669)', () => {
	const [pending, reviewed, none] = parkCourseStandingNotes(
		[
			time({ effort_id: 'p', state: 'excluded', appeal_status: 'pending' }),
			time({ effort_id: 'r', state: 'excluded', state_reason: 'Faster than the course allows.', appeal_status: 'reviewed' }),
			time({ effort_id: 'n', state: 'under_review' }),
		],
		{},
		opts,
		t,
	);
	assert.equal(pending.appealStatus, 'pending');
	assert.equal(reviewed.appealStatus, 'reviewed');
	assert.match(reviewed.text, /Faster than the course allows\.$/);
	assert.equal(none.appealStatus, null);
});

test('appealView: reviewed outranks requested; a request sent on this page reads as requested', () => {
	const note = (appealStatus: 'pending' | 'reviewed' | null) => ({ id: 'e1', text: '', appealStatus });
	assert.equal(appealView(note(null), new Set()), 'ask');
	assert.equal(appealView(note(null), new Set(['e1'])), 'requested');
	assert.equal(appealView(note(null), new Set(['e2'])), 'ask');
	assert.equal(appealView(note('pending'), new Set()), 'requested');
	assert.equal(appealView(note('reviewed'), new Set(['e1'])), 'reviewed');
});

test('appealNoteValid: the note is optional and at most 500 code points after trimming', () => {
	assert.equal(appealNoteValid(''), true);
	assert.equal(appealNoteValid('   '), true);
	assert.equal(appealNoteValid('x'.repeat(500)), true);
	assert.equal(appealNoteValid(` ${'x'.repeat(500)} `), true);
	assert.equal(appealNoteValid('x'.repeat(501)), false);
	assert.equal(appealNoteValid('🏃'.repeat(500)), true);
});
