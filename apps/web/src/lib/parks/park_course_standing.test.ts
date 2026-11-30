import { test } from 'node:test';
import assert from 'node:assert/strict';
import { en } from '../i18n/locales/en.ts';
import { interpolate } from '../i18n/interpolate.ts';
import type { MessageKey } from '../i18n/messages.ts';
import type { RunParkCourseTime } from './park_courses.ts';
import { ON_FOOT_ACTIVITIES, parkCourseStandingNotes, runBoardBlock } from './park_course_standing.ts';

const t = (key: MessageKey, params?: Record<string, string | number>) => interpolate(en[key], params, 'en');
const opts = { activityLabel: 'Ride', formatTime: (s: number) => `${Math.floor(s / 60)}:${String(s % 60).padStart(2, '0')}` };

function time(over: Partial<RunParkCourseTime> = {}): RunParkCourseTime {
	return {
		effort_id: 'e1',
		course_name: 'Lake Loop',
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
		...over,
	};
}

test('the on-foot list is the SQL allowlist, and a missing type reads as a run', () => {
	assert.deepEqual([...ON_FOOT_ACTIVITIES], ['run', 'walk', 'hike', 'stroller']);
	assert.equal(runBoardBlock(null, null), null);
	assert.equal(runBoardBlock('walk', {}), null);
});

test('a ride, or an import marked manual, trainer or flagged, keeps the run off the boards', () => {
	assert.deepEqual(runBoardBlock('cycle', null), { kind: 'activity' });
	assert.deepEqual(runBoardBlock('run', { import_provenance: 'manual' }), { kind: 'manual' });
	assert.deepEqual(runBoardBlock('run', { import_provenance: 'trainer' }), { kind: 'trainer' });
	assert.deepEqual(runBoardBlock('run', { import_provenance: 'flagged' }), { kind: 'flagged' });
});

test('recorded, absent and JSON null provenance count; an unclassified value counts nowhere', () => {
	assert.equal(runBoardBlock('run', { import_provenance: 'recorded' }), null);
	assert.equal(runBoardBlock('run', { import_provenance: null }), null);
	assert.deepEqual(runBoardBlock('run', { import_provenance: 'gps_watch' }), { kind: 'imported' });
});

test('an ok time on a run that counts says nothing', () => {
	assert.deepEqual(parkCourseStandingNotes([time()], null, opts, t), []);
});

test('an excluded time names the course, the time and the reason the decider wrote', () => {
	const notes = parkCourseStandingNotes(
		[time({ state: 'excluded', state_reason: 'The pace on this stretch is faster than a person can run.' })],
		null,
		opts,
		t,
	);
	assert.deepEqual(notes, [
		{ id: 'e1', text: "Lake Loop: your 21:42 isn't on the board. The pace on this stretch is faster than a person can run." },
	]);
});

test('an under-review time says it is off the board until someone has checked it', () => {
	const [note] = parkCourseStandingNotes([time({ state: 'under_review', state_reason: 'Three runners flagged it.' })], null, opts, t);
	assert.equal(
		note.text,
		"Lake Loop: your 21:42 is under review, and it's off the board until someone has checked it. Three runners flagged it.",
	);
});

test('a blank reason falls back to the sentence without one', () => {
	const [note] = parkCourseStandingNotes([time({ state: 'excluded', state_reason: '  ' })], null, opts, t);
	assert.equal(note.text, "Lake Loop: your 21:42 isn't on the board.");
});

test('a state this build does not know is left out', () => {
	assert.deepEqual(parkCourseStandingNotes([time({ state: 'archived' })], null, opts, t), []);
});

test('the run-level note follows the per-time notes and names the activity', () => {
	const notes = parkCourseStandingNotes([time({ state: 'excluded', state_reason: 'Wrong.' })], { kind: 'activity' }, opts, t);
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
	for (const [kind, phrase] of [
		['manual', 'entered by hand'],
		['trainer', 'treadmill or trainer'],
		['flagged', 'Strava flagged'],
		['imported', 'how it was imported'],
	] as const) {
		const [note] = parkCourseStandingNotes([time()], { kind }, opts, t);
		assert.match(note.text, new RegExp(phrase));
	}
});

test('a run with no course time gets no run-level note', () => {
	assert.deepEqual(parkCourseStandingNotes([], { kind: 'manual' }, opts, t), []);
});
