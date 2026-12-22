import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import {
	classifyStravaActivity,
	stravaActivityIndoor,
	STRAVA_LEFT_OUT_KINDS,
} from './strava_activity_kind';

const { sports, indoor } = JSON.parse(
	readFileSync(
		new URL('../../../../../fixtures/strava_export_cases.json', import.meta.url),
		'utf8',
	),
) as {
	sports: { raw: string; activity_type: string | null; left_out: string | null; from: string }[];
	indoor: { sport: string; file_indoor: boolean | null; trainer: boolean | null; indoor: boolean }[];
};

test('every Strava sport name, in every language, gets the shared answer', () => {
	assert.ok(sports.length > 500);
	for (const c of sports) {
		const got = classifyStravaActivity(c.raw);
		assert.deepEqual(
			{ activity_type: got.activityType, left_out: got.leftOut },
			{ activity_type: c.activity_type, left_out: c.left_out },
			`${JSON.stringify(c.raw)} (${c.from})`,
		);
	}
});

test('the cases cover every kind that is left out', () => {
	for (const kind of STRAVA_LEFT_OUT_KINDS) {
		assert.ok(
			sports.some((c) => c.left_out === kind),
			kind,
		);
	}
});

test('no type at all is left out, never a run', () => {
	assert.deepEqual(classifyStravaActivity(null), { activityType: null, leftOut: 'other' });
	assert.deepEqual(classifyStravaActivity(undefined), { activityType: null, leftOut: 'other' });
});

test('an activity is indoor by the shared rule, whichever path brought it', () => {
	assert.ok(indoor.length > 20);
	for (const c of indoor) {
		assert.equal(
			stravaActivityIndoor({ sport: c.sport, fileIndoor: c.file_indoor, trainer: c.trainer }),
			c.indoor,
			JSON.stringify(c),
		);
	}
});

test('a name that alone makes an activity indoor is a run name', () => {
	const byName = indoor.filter((c) => c.indoor && c.file_indoor !== true && c.trainer !== true);
	assert.ok(byName.length >= 12);
	for (const c of byName) assert.equal(classifyStravaActivity(c.sport).activityType, 'run', c.sport);
});

test('an absent signal is not indoor', () => {
	assert.equal(stravaActivityIndoor({ sport: 'Run' }), false);
	assert.equal(stravaActivityIndoor({ sport: null }), false);
	assert.equal(stravaActivityIndoor({ sport: undefined, trainer: true }), true);
});
