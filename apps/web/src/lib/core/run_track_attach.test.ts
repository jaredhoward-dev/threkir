import { test } from 'node:test';
import assert from 'node:assert/strict';

import { attachTrackWhereNone, type TrackAttachStore } from './run_track_attach';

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
