import { test } from 'node:test';
import assert from 'node:assert/strict';

import { readFileSync } from 'node:fs';

import {
	attachTrackWhereNone,
	RUNS_BUCKET_MAX_BYTES,
	sendTrack,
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
