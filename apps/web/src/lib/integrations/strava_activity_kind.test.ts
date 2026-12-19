import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { classifyStravaActivity, STRAVA_LEFT_OUT_KINDS } from './strava_activity_kind';

const { sports } = JSON.parse(
	readFileSync(
		new URL('../../../../../fixtures/strava_export_cases.json', import.meta.url),
		'utf8',
	),
) as {
	sports: { raw: string; activity_type: string | null; left_out: string | null; from: string }[];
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
