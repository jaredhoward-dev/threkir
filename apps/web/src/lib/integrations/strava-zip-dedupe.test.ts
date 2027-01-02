// How a stored run reads to the Strava archive import. Persona-hunt
// Intermediate #1: rows from before the strava_id tag, or that lost it in a
// partial restore, slipped past the dedupe and imported a second time.

import { test } from 'node:test';
import assert from 'node:assert/strict';

import { toExistingRun, type StoredRunRow } from './strava-zip-dedupe';

const row = (over: Partial<StoredRunRow>): StoredRunRow => ({
	id: 'r1',
	source: 'strava',
	started_at: '2026-04-15T13:00:00+00:00',
	distance_m: 5000,
	duration_s: 1800,
	external_id: null,
	track_url: null,
	metadata: null,
	...over,
});

test('the Strava id is read from the metadata tag or from external_id', () => {
	assert.equal(toExistingRun(row({ metadata: { strava_id: '12345' } })).stravaId, '12345');
	assert.equal(toExistingRun(row({ external_id: 'strava:42', metadata: { title: 'x' } })).stravaId, '42');
	assert.equal(toExistingRun(row({ external_id: 'strava:99', metadata: { strava_id: '99' } })).stravaId, '99');
	assert.equal(toExistingRun(row({ metadata: { strava_id: 100 } })).stravaId, '100', 'a number is the same id');
});

test('a run from anywhere else has no Strava id', () => {
	for (const external_id of [null, '', 'strava:', 'parkrun:1234-2026-04-15', 'csv:2026-04-15-5000-1800', 'healthconnect:abc']) {
		assert.equal(toExistingRun(row({ external_id })).stravaId, null, String(external_id));
	}
	assert.equal(toExistingRun(row({ metadata: {} })).stravaId, null);
});

test('a run says whether it still lacks heart rate or a shoe', () => {
	const read = (over: Partial<StoredRunRow>) => {
		const r = toExistingRun(row(over));
		return [r.hasAverageHeartRate, r.hasHeartRateSeries, r.hasGear];
	};
	assert.deepEqual(read({ hr_series_url: null, run_gear: [] }), [false, false, false]);
	assert.deepEqual(read({ metadata: { avg_bpm: 150 } }), [true, false, false]);
	assert.deepEqual(read({ hr_series_url: 'u/r1.hr.json.gz', run_gear: [{ gear_id: 'g' }] }), [false, true, true]);
});

test('a run says whether it still lacks its map or photos', () => {
	assert.equal(toExistingRun(row({})).hasTrack, false);
	assert.equal(toExistingRun(row({ track_url: 'u/r1.json.gz' })).hasTrack, true);
	assert.deepEqual(toExistingRun(row({})).pendingPhotos, []);
	assert.deepEqual(
		toExistingRun(row({ metadata: { import_pending_photos: ['media/a.jpg', 7] } })).pendingPhotos,
		['media/a.jpg'],
	);
	assert.deepEqual(toExistingRun(row({ metadata: { import_pending_photos: 'media/a.jpg' } })).pendingPhotos, []);
});

test('a run Strava gave its map is told from one only an archive brought (decisions § 3764)', () => {
	const linked = (metadata: Record<string, unknown>) => toExistingRun(row({ metadata })).linked;
	assert.equal(linked({ strava_id: '1' }), false);
	assert.equal(linked({ strava_track: 'none' }), false);
	assert.equal(linked({ import_provenance: 'recorded' }), true);
	assert.equal(linked({ strava_track: 'stored' }), true, 'a sync stored the track later');
});

test('a run whose map file is not in the folder is one to look at', () => {
	const lost = (track_url: string | null, maps: ReadonlySet<string> | null) => toExistingRun(row({ track_url }), maps).mapMayBeLost;
	const id = row({}).id;
	assert.equal(lost('u/r1.json.gz', new Set()), true);
	assert.equal(lost('u/r1.json.gz', new Set([id])), false);
	assert.equal(lost('u/r1.json.gz', null), false, 'the folder was not read');
	assert.equal(lost(null, new Set()), false);
});
