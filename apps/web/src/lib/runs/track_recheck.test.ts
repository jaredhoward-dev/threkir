// npx tsx --test src/lib/runs/track_recheck.test.ts
import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { test } from 'node:test';
import { strict as assert } from 'node:assert';

import { recheckTrack, trackMayHaveMoved, type RunTrackFigures } from './track_recheck.ts';

const figures: RunTrackFigures = {
	started_at: '2026-04-15T07:30:00+00:00',
	duration_s: 1500,
	distance_m: 5000,
	track_url: 'u/r.json.gz',
};
const shown = { ...figures, title: 'Morning', track: [1, 2, 3] as number[] | null };
const cropped = { ...figures, distance_m: 4000, duration_s: 1200 };

const check = (now: RunTrackFigures | null | Error, fresh: typeof shown | null | Error = null) => {
	let read = 0;
	return recheckTrack(shown, {
		figures: async () => {
			if (now instanceof Error) throw now;
			return now;
		},
		run: async () => {
			read++;
			if (fresh instanceof Error) throw fresh;
			return { run: fresh };
		},
	}).then((found) => ({ ...found, read }));
};

test('a run that has not moved keeps its track, and the track is not read again', async () => {
	const same = { ...figures, started_at: '2026-04-15T07:30:00.400Z', duration_s: 1501, distance_m: 5009 };
	assert.deepEqual(await check(same), { check: 'unchanged', run: shown, read: 0 });
});

test('no answer, or no such run, is not a change', async () => {
	assert.equal((await check(new Error('offline'))).check, 'unchanged');
	assert.equal((await check(null)).check, 'unchanged');
});

test('a run whose map is gone has no track to act on', async () => {
	const now = { ...figures, track_url: null };
	const found = await check(now, { ...shown, ...now, track: null });
	assert.equal(found.check, 'held_back');
	assert.equal(found.run.track, null);
});

test("a cropped run is acted on with the account's track", async () => {
	const fresh = { ...shown, ...cropped, track: [7, 8] };
	const found = await check(cropped, fresh);
	assert.equal(found.check, 'replaced');
	assert.equal(found.run, fresh);
});

test('a moved run that cannot be read loses the old track', async () => {
	for (const fresh of [null, new Error('offline'), { ...shown, ...cropped, track: null }]) {
		const found = await check(cropped, fresh);
		assert.equal(found.check, 'held_back');
		assert.equal(found.run.track, null);
		assert.equal(found.run.distance_m, 4000);
		assert.equal(found.run.title, 'Morning');
	}
});

test('each figure counts', () => {
	assert.equal(trackMayHaveMoved(figures, { ...figures, started_at: '2026-04-15T07:30:01Z' }), true);
	assert.equal(trackMayHaveMoved(figures, { ...figures, duration_s: 1502 }), true);
	assert.equal(trackMayHaveMoved(figures, { ...figures, distance_m: 4989 }), true);
});

test('the run page checks before every action that takes the track off it', () => {
	const page = readFileSync(resolve(import.meta.dirname, '../../routes/runs/[id]/+page.svelte'), 'utf-8');
	for (const name of ['handleSaveAsRoute', 'confirmSaveAsRoute', 'handleShareImage', 'handleDownloadGpx']) {
		const start = page.indexOf(`async function ${name}(`);
		assert.ok(start > 0, name);
		const body = page.slice(start, page.indexOf('\n\t}\n', start));
		assert.match(body, /\(await recheckRunTrack\(\)\) === 'held_back'/, name);
	}
	assert.match(page, /unchanged=\{async \(\) => \(await recheckRunTrack\(\)\) === 'unchanged'\}/);
	const dialog = readFileSync(resolve(import.meta.dirname, '../components/RunShareImageDialog.svelte'), 'utf-8');
	const deliver = dialog.slice(dialog.indexOf('async function deliver('));
	const asks = deliver.indexOf('await unchanged()');
	assert.ok(asks > 0 && asks < deliver.indexOf('new File('));
	assert.match(dialog, /preview\?\.key === key && drawnLine === forLine/, 'another line is drawn again');
});
