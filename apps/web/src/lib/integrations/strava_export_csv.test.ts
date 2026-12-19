import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import {
	parseStravaExportDate,
	parseStravaNumber,
	readStravaExportHeader,
	readStravaExportRow,
} from './strava_export_csv';

const fixture = JSON.parse(
	readFileSync(
		new URL('../../../../../fixtures/strava_export_cases.json', import.meta.url),
		'utf8',
	),
) as {
	headers: {
		key: string;
		header: string[];
		rows: string[][];
		missing: string[] | null;
		expected: Record<string, unknown>[] | null;
	}[];
	dates: { raw: string; utc: string | null }[];
	numbers: { raw: string; decimal_comma: boolean; value: number | null }[];
};

test('every header is found, and its rows read the same on web and the phone', () => {
	assert.ok(fixture.headers.length > 10);
	for (const c of fixture.headers) {
		const { layout, missing } = readStravaExportHeader(c.header, c.rows);
		assert.deepEqual(missing, c.missing, c.key);
		if (layout === null) continue;
		const got = c.rows.map((row) => {
			const r = readStravaExportRow(row, layout);
			return {
				id: r.id,
				started_at: r.startedAt,
				name: r.name,
				type: r.type,
				description: r.description,
				private_note: r.privateNote,
				gear: r.gear,
				filename: r.filename,
				media: r.media,
				duration_s: r.durationS,
				elapsed_s: r.elapsedS,
				distance_m: r.distanceM,
				elevation_gain_m: r.elevationGainM,
				average_cadence: r.averageCadence,
				average_heart_rate: r.averageHeartRate,
				max_heart_rate: r.maxHeartRate,
			};
		});
		assert.deepEqual(got, c.expected, c.key);
	}
});

test('every date shape reads as UTC, in any zone this runs in', () => {
	const before = process.env.TZ;
	try {
		for (const tz of ['UTC', 'America/Los_Angeles', 'Asia/Tokyo']) {
			process.env.TZ = tz;
			for (const c of fixture.dates) assert.equal(parseStravaExportDate(c.raw), c.utc, c.raw);
		}
	} finally {
		if (before === undefined) delete process.env.TZ;
		else process.env.TZ = before;
	}
});

test('every number reads the same, and what is not a number is null', () => {
	for (const c of fixture.numbers) {
		assert.equal(parseStravaNumber(c.raw, c.decimal_comma), c.value, c.raw);
	}
});

test('a row keeps the text of a date it could not read, for the failure report', () => {
	const header = ['Activity ID', 'Activity Date', 'Activity Type', 'Moving Time', 'Distance', 'Filename'];
	const { layout } = readStravaExportHeader(header, []);
	assert.equal(readStravaExportRow(['1', 'yesterday', 'Run', '60', '1', ''], layout!).rawDate, 'yesterday');
});
