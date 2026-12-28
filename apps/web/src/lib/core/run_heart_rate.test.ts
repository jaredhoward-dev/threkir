import { test } from 'node:test';
import assert from 'node:assert/strict';

import {
	fillHeartRateWhereNone,
	heartRateReadings,
	mayLackHeartRate,
	storedReadings,
	type FileHeartRate,
	type HeartRateStore,
} from './run_heart_rate';

const FILE: FileHeartRate = { avgBpm: 150, maxBpm: 171, series: [{ bpm: 149 }, { bpm: 151 }] };

class Run implements HeartRateStore {
	given: string[] = [];
	consent = true;
	state: { hasAverage: boolean; hasSeries: boolean; hasTrack: boolean } | null;
	constructor(
		state: Partial<{ hasAverage: boolean; hasSeries: boolean; hasTrack: boolean }> | null = {},
		readonly map: 'with' | 'without' | 'unreadable' = 'without',
	) {
		this.state = state && { hasAverage: false, hasSeries: false, hasTrack: false, ...state };
	}
	seriesFails = false;
	withdrawnBeforeAverage = false;
	consented = async () => this.consent;
	row = async () => this.state;
	trackHasHeartRate = async () => {
		if (this.map === 'unreadable') throw new Error('Failed to fetch');
		return this.map === 'with';
	};
	giveAverage = async () => {
		if (this.withdrawnBeforeAverage) {
			this.consent = false;
			return false;
		}
		this.given.push('average');
		return true;
	};
	giveSeries = async () => {
		if (this.seriesFails) throw new Error('Failed to fetch');
		this.given.push('series');
		return true;
	};
}

test('a run is given only the heart rate it lacks', async () => {
	const cases: Array<[string, Run, string[]]> = [
		['a treadmill run with none', new Run(), ['series', 'average']],
		['one with an average', new Run({ hasAverage: true }), ['series']],
		['one with a series', new Run({ hasSeries: true }), ['average']],
		['one with both', new Run({ hasAverage: true, hasSeries: true }), []],
		['a map without heart rate', new Run({ hasTrack: true }), ['series', 'average']],
		['a map with heart rate', new Run({ hasTrack: true }, 'with'), ['average']],
		['a run that is gone', new Run(null), []],
	];
	for (const [name, run, given] of cases) {
		assert.equal(await fillHeartRateWhereNone(run, FILE), given.length > 0, name);
		assert.deepEqual(run.given, given, name);
	}
});

test('nothing is given without consent, or from a file with no heart rate', async () => {
	const refused = new Run();
	refused.consent = false;
	assert.equal(await fillHeartRateWhereNone(refused, FILE), false);
	const run = new Run();
	assert.equal(await fillHeartRateWhereNone(run, { avgBpm: null, maxBpm: null, series: [] }), false);
	assert.deepEqual([refused.given, run.given], [[], []]);
});

test('no average is given while the readings are owed, so the next import still looks at the run (decisions § 3507)', async () => {
	const unreadable = new Run({ hasTrack: true }, 'unreadable');
	const refused = new Run();
	refused.seriesFails = true;
	for (const run of [unreadable, refused]) {
		await assert.rejects(fillHeartRateWhereNone(run, FILE), /Failed to fetch/);
		assert.deepEqual(run.given, []);
		const held = { hasAverage: run.state!.hasAverage, hasTrack: run.state!.hasTrack, sameSource: true };
		assert.equal(mayLackHeartRate(held, FILE), true);
	}
});

test('what a withdrawal part-way took back is not counted as given', async () => {
	const run = new Run();
	run.withdrawnBeforeAverage = true;
	assert.equal(await fillHeartRateWhereNone(run, FILE), false);
	assert.deepEqual(run.given, ['series']);
});

test('the readings are those along the track, or else the ones apart from it', () => {
	const apart = [{ bpm: 120, ts: '2026-06-01T06:00:00Z' }];
	assert.deepEqual(heartRateReadings([{ bpm: 140, ts: '2026-06-01T06:30:00Z' }, {}, { bpm: 141 }], apart), [
		{ bpm: 140, ts: '2026-06-01T06:30:00Z' },
		{ bpm: 141 },
	]);
	assert.deepEqual(heartRateReadings([{}, {}], apart), apart);
	assert.deepEqual(heartRateReadings(null, []), []);
});

test('the account is asked only about a run that may lack what the file has', () => {
	const whole = { hasAverage: true, hasSeries: false, hasTrack: true, sameSource: true };
	const cases: Array<[string, Parameters<typeof mayLackHeartRate>[0], boolean]> = [
		['an earlier import with its map and average', whole, false],
		['one with no average, imported before consent', { ...whole, hasAverage: false }, true],
		['one with no map', { ...whole, hasTrack: false }, true],
		["another source's map, which has to be opened", { ...whole, sameSource: false }, true],
		["another source's with a series", { ...whole, sameSource: false, hasSeries: true }, false],
		['one this import added with an average and no readings', { ...whole, hasReadings: false }, true],
		['one this import added with both', { ...whole, sameSource: false, hasReadings: true }, false],
		['a run read without these', { hasTrack: true, sameSource: true }, true],
	];
	for (const [name, held, expected] of cases) assert.equal(mayLackHeartRate(held, FILE), expected, name);
	assert.equal(mayLackHeartRate({ hasTrack: false, sameSource: false }, { avgBpm: null, maxBpm: null, series: [] }), false);
});

test('the readings of a run just added are known only when its map landed with them (decisions § 3523)', () => {
	const landed = { trackUploaded: true, heartRateDropped: false };
	assert.equal(storedReadings([{ bpm: 140 }, {}], landed), true);
	assert.equal(storedReadings([{}, {}], landed), false);
	assert.equal(storedReadings([{ bpm: 140 }], { ...landed, trackUploaded: false }), undefined);
	assert.equal(storedReadings([{ bpm: 140 }], { ...landed, heartRateDropped: true }), undefined);
});
