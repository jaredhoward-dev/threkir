import { test } from 'node:test';
import assert from 'node:assert/strict';

import { readFileSync } from 'node:fs';

import {
	attachTrackWhereNone,
	isSameTrack,
	mapFitsRun,
	mapMayBeCompleted,
	mapMayBePutBack,
	repairTrack,
	RUNS_BUCKET_MAX_BYTES,
	sendTrack,
	storedTrackIsCorrupt,
	storedTrackIsGone,
	TrackTooLargeError,
	type TrackAttachStore,
} from './run_track_attach';

const NOW = Date.UTC(2026, 11, 26, 12);

/// One run and the one path its track is stored at.
class Run implements TrackAttachStore {
	state: 'gone' | 'mapped' | 'no_map' = 'no_map';
	file: { by: string; at: Date | null } | null = null;
	/// Runs before the file goes up, as another client would.
	meanwhile = () => {};
	beforeLink = () => {};

	row = async () => this.state;
	upload = async (replace: boolean) => {
		this.meanwhile();
		if (this.file && !replace) return 'taken' as const;
		this.file = { by: 'import', at: new Date(NOW) };
		return 'stored' as const;
	};
	storedAt = async () => this.file?.at ?? null;
	link = async () => {
		this.beforeLink();
		if (this.state !== 'no_map') return false;
		this.state = 'mapped';
		return true;
	};
	remove = async () => {
		this.file = null;
	};
}

const minutesAgo = (n: number) => new Date(NOW - n * 60_000);

test('a run without a map gets it', async () => {
	const run = new Run();
	assert.equal(await attachTrackWhereNone(run, NOW), true);
	assert.deepEqual([run.state, run.file?.by], ['mapped', 'import']);
});

test('a map attached while this one went up keeps its file', async () => {
	const run = new Run();
	run.meanwhile = () => {
		run.file = { by: 'phone', at: new Date(NOW) };
		run.state = 'mapped';
	};
	assert.equal(await attachTrackWhereNone(run, NOW), false);
	assert.equal(run.file?.by, 'phone');
});

test('a file no row names is left while it may still be linked', async () => {
	for (const at of [minutesAgo(1), new Date(NaN)]) {
		const run = new Run();
		run.file = { by: 'phone', at };
		await assert.rejects(attachTrackWhereNone(run, NOW), /under way/);
		assert.equal(run.file.by, 'phone');
		assert.equal(run.state, 'no_map');
	}
});

test('a file an upload left behind long ago is replaced', async () => {
	const run = new Run();
	run.file = { by: 'cut off', at: minutesAgo(60) };
	assert.equal(await attachTrackWhereNone(run, NOW), true);
	assert.equal(run.file?.by, 'import');
});

test('a run deleted while the file went up leaves none behind', async () => {
	const run = new Run();
	run.beforeLink = () => {
		run.state = 'gone';
	};
	assert.equal(await attachTrackWhereNone(run, NOW), false);
	assert.equal(run.file, null);
});

test('a track over the bucket limit is never sent, and one at the limit is', async () => {
	let sent = 0;
	const send = async () => {
		sent++;
		return { error: null };
	};
	await assert.rejects(sendTrack(new Uint8Array(RUNS_BUCKET_MAX_BYTES + 1), send), TrackTooLargeError);
	assert.equal(sent, 0);
	assert.equal(await sendTrack(new Uint8Array(RUNS_BUCKET_MAX_BYTES), send), null);
	assert.equal(sent, 1);
});

test('only a 413 from Storage says the track can never land', async () => {
	const answer = (statusCode: string) => async () => ({ error: { message: 'refused', statusCode } });
	await assert.rejects(sendTrack(new Uint8Array(1), answer('413')), TrackTooLargeError);
	for (const status of ['409', '429', '500']) {
		assert.deepEqual(await sendTrack(new Uint8Array(1), answer(status)), {
			message: 'refused',
			statusCode: status,
		});
	}
});

test('the limit is the one the migration sets on the runs bucket', () => {
	const sql = readFileSync(
		new URL('../../../../backend/supabase/migrations/20260620_001_storage_bucket_limits.sql', import.meta.url),
		'utf8',
	);
	const limit = /set file_size_limit = (\d+)[^;]*?where id = 'runs'/.exec(sql);
	assert.equal(Number(limit?.[1]), RUNS_BUCKET_MAX_BYTES);
});

test('a map counts as gone only when nothing says it may still be there (decisions § 3523)', async () => {
	const missing = { statusCode: '404', message: 'Object not found' };
	const gone = (error: unknown, over: { own?: boolean; listed?: boolean; named?: boolean } = {}) =>
		storedTrackIsGone(error, {
			own: over.own ?? true,
			listed: async () => over.listed ?? false,
			named: async () => over.named ?? true,
		});
	assert.equal(await gone(missing), true);
	for (const error of [
		null,
		new Error('Failed to fetch'),
		{ statusCode: '403', message: 'new row violates row-level security policy' },
		{ statusCode: '404', message: 'Bucket not found' },
		{ statusCode: '500', message: 'Object not found' },
	]) {
		assert.equal(await gone(error), false, JSON.stringify(error));
	}
	assert.equal(await gone(missing, { own: false }), false);
	assert.equal(await gone(missing, { listed: true }), false);
	assert.equal(await gone(missing, { named: false }), false);
	const unlisted = storedTrackIsGone(missing, {
		own: true,
		listed: () => Promise.reject(new Error('Failed to fetch')),
		named: async () => true,
	});
	await assert.rejects(unlisted, /Failed to fetch/);
});

test('a lost map is put back, and nothing else is written over (decisions § 3657)', async () => {
	const repair = async (
		map: 'good' | 'gone' | 'corrupt' | 'short' | Error,
		over: { unchanged?: boolean; taken?: boolean; named?: boolean } = {},
	) => {
		const did: string[] = [];
		const done = repairTrack({
			map: async () => {
				if (map instanceof Error) throw map;
				return map;
			},
			unchanged: async () => over.unchanged ?? true,
			upload: async (replace) => {
				if (over.taken) return 'taken';
				did.push(replace ? 'replaced' : 'added');
				return 'stored';
			},
			named: async () => over.named ?? true,
			remove: async () => void did.push('removed'),
		});
		return [await done.catch((e: Error) => e.message), ...did];
	};
	assert.deepEqual(await repair('gone'), [true, 'added'], 'never told to replace a file');
	assert.deepEqual(await repair('corrupt'), [true, 'replaced']);
	assert.deepEqual(await repair('short'), [true, 'replaced']);
	assert.deepEqual(await repair('short', { unchanged: false }), [false]);
	assert.deepEqual(await repair('good'), [false]);
	assert.deepEqual(await repair(new Error('Failed to fetch')), ['Failed to fetch']);
	assert.deepEqual(await repair('corrupt', { unchanged: false }), [false], 'another client wrote one meanwhile');
	assert.deepEqual(await repair('gone', { taken: true }), [false]);
	assert.deepEqual(await repair('gone', { named: false }), [false, 'added', 'removed'], 'the run was deleted meanwhile');
});

test('bytes that give no track are a corrupt file only when they are the whole of it', () => {
	assert.equal(storedTrackIsCorrupt(100, { size: 100 }), true);
	for (const stored of [null, { size: null }, { size: 101 }]) assert.equal(storedTrackIsCorrupt(100, stored), false);
});

test('a run cropped on Strava does not get back what the crop took off', () => {
	const run = { source: 'strava', started_at: '2019-03-10T01:15:00+00:00', duration_s: 1800, distances_m: [5000, null] };
	const archive = { startedAt: '2019-03-10T01:15:00.000Z', durationS: 1800, distanceM: 5000, elapsedS: 2000, source: 'strava' } as const;
	const at = (seconds: number, lat = 0) => ({ lat, lng: 0, ts: new Date(Date.UTC(2019, 2, 10, 1, 15, seconds)).toISOString() });
	const track = [at(0), at(2000)];
	assert.equal(mapFitsRun(run, track, archive), true);
	assert.equal(mapFitsRun(run, track, { ...archive, durationS: 1801, distanceM: 5004 }), true, 'rounded elsewhere');
	for (const cropped of [
		{ started_at: '2019-03-10T01:16:00+00:00' },
		{ duration_s: 1740 },
		{ distances_m: [4900, null] },
	]) {
		assert.equal(mapFitsRun({ ...run, ...cropped }, track, archive), false, JSON.stringify(cropped));
		assert.equal(mapFitsRun({ ...run, ...cropped, source: 'garmin' }, track, archive), true);
	}
	assert.equal(mapFitsRun({ ...run, distances_m: [5120, 5000] }, track, archive), true, 'its distance was recomputed here');

	// The archive has the cropped figures and the file as it was recorded.
	for (const whole of [
		[at(-60), at(2000)],
		[at(0), at(2060)],
	]) {
		assert.equal(mapFitsRun(run, whole, archive), false);
		assert.equal(mapFitsRun({ ...run, source: 'garmin' }, whole, archive), true);
	}
	const line = (metres: number) => [0, metres / 111_195].map((lat) => ({ lat, lng: 0 }));
	assert.equal(mapFitsRun(run, line(5005), archive), true);
	assert.equal(mapFitsRun(run, line(5100), archive), false, 'no times: its length says');
	assert.equal(mapFitsRun(run, [{ ...line(1)[0] }, { ...line(1)[1], distM: 5100 }], archive), false);

	// An import that states no figures has the run's to go by.
	assert.equal(mapFitsRun(run, [at(0), at(1800)]), true);
	assert.equal(mapFitsRun(run, [at(0), at(2000, 5000 / 111_195)]), true, 'it stopped on the way');
	assert.equal(mapFitsRun(run, [at(0), at(2000, 5100 / 111_195)]), false);
	assert.equal(mapFitsRun(run, [at(-60), at(1800)]), false);
});

test("another service's file is held to the run's own figures, and a run edited here is not repaired", () => {
	const run = { source: 'garmin', started_at: '2019-03-10T01:15:00+00:00', duration_s: 1800, distances_m: [5000, null] };
	const file = { source: 'garmin', startedAt: '2019-03-10T01:15:00.000Z', durationS: 1800, distanceM: 5000 } as const;
	const at = (seconds: number) => ({ lat: 0, lng: 0, ts: new Date(Date.UTC(2019, 2, 10, 1, 15, seconds)).toISOString() });
	const track = [at(0), at(1800)];
	assert.equal(mapMayBePutBack(run, track, file), true);
	assert.equal(mapMayBePutBack({ ...run, distances_m: [5120, 5000] }, track, file), true, 'its distance was recomputed here');
	assert.equal(
		mapMayBePutBack({ ...run, distances_m: [5030, 5120] }, track, { ...file, otherDistancesM: [5120] }),
		true,
		'it came with the other distance of the file',
	);
	for (const edited of [{ started_at: '2019-03-10T01:16:00+00:00' }, { duration_s: 1740 }, { distances_m: [4900, null] }]) {
		assert.equal(mapMayBePutBack({ ...run, ...edited }, track, file), false, JSON.stringify(edited));
		assert.equal(mapFitsRun({ ...run, ...edited }, track, file), true, 'one that never had a map is given it');
		assert.equal(mapMayBePutBack({ ...run, ...edited, source: 'app' }, track, file), true, 'the figures were never this file\'s');
	}

	const strava = { ...run, source: 'strava', duration_s: 1795, distances_m: [4950, null] };
	assert.equal(mapMayBePutBack(strava, track, file), true, 'Strava has figures of its own');
	assert.equal(mapMayBePutBack(strava, [at(-60), at(1800)], file), false);
	assert.equal(mapMayBePutBack(strava, track, { ...file, source: 'strava' }), false);
});

test('a map is the first track of a file only when every point is, at its place and time (decisions § 3764)', () => {
	const at = (seconds: number, lat: number) => ({ lat, lng: 8.54, ts: new Date(Date.UTC(2019, 2, 10, 1, 15, seconds)).toISOString() });
	const first = [at(0, 47.37), at(60, 47.371), at(120, 47.372)];
	assert.equal(isSameTrack(structuredClone(first), first), true);
	assert.equal(isSameTrack(first.map((p) => ({ ...p, ts: p.ts.replace('.000Z', '+00:00') })), first), true, 'another spelling of the time');
	assert.equal(isSameTrack(first.map((p) => ({ ...p, lat: p.lat + 5e-8 })), first), true, 'rounded when it was written');
	for (const [what, stored] of [
		['cropped at its end', first.slice(0, 2)],
		['cropped at its start', first.slice(1)],
		['the whole file', [...first, at(180, 47.373)]],
		['a point elsewhere', [first[0], at(60, 47.3711), first[2]]],
		['a point at another time', [first[0], at(61, 47.371), first[2]]],
		['a point without a time', [first[0], { lat: 47.371, lng: 8.54 }, first[2]]],
		['nothing', []],
	] as const) {
		assert.equal(isSameTrack(stored, first), false, what);
	}
	assert.equal(isSameTrack([first[0]], [first[0]]), false, 'one point is no line');
	assert.equal(isSameTrack([], []), false);
});

test('a readable map is completed only on a Strava run nothing but an archive brought', () => {
	const run = { source: 'strava', started_at: '2019-03-10T01:15:00+00:00', duration_s: 1800, distances_m: [5000, null], linked: false };
	const archive = { startedAt: '2019-03-10T01:15:00.000Z', durationS: 1800, distanceM: 5000, elapsedS: 1800, source: 'strava' } as const;
	const at = (seconds: number) => ({ lat: 0, lng: 0, ts: new Date(Date.UTC(2019, 2, 10, 1, 15, seconds)).toISOString() });
	const track = [at(0), at(1800)];
	assert.equal(mapMayBeCompleted(run, track, archive), true);
	assert.equal(mapMayBeCompleted({ ...run, linked: true }, track, archive), false, 'a crop may have got half-way');
	assert.equal(mapMayBeCompleted({ ...run, stravaMap: true }, track, archive), false, 'a sync stored Strava\'s own track');
	assert.equal(mapMayBePutBack({ ...run, stravaMap: true }, track, archive), false);
	assert.equal(mapMayBeCompleted({ ...run, duration_s: 1740 }, track, archive), false);
	assert.equal(mapMayBeCompleted(run, [at(0), at(1900)], archive), false, 'the archive states a crop');
	assert.equal(mapMayBeCompleted({ ...run, source: 'garmin' }, track, archive), false);
	assert.equal(mapMayBeCompleted(run, track, { ...archive, source: 'garmin' }), false);
});
