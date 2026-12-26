// What the Garmin bundle import says and does about a map that did not reach
// the account, through the real `importGarminBundle`:
//   npx tsx --test src/lib/integrations/garmin_bundle_maps.test.ts
//
// `garmin-zip.ts` loads the browser client, the auth store and `data.ts` with
// its module, so those are replaced as they are resolved.

import { registerHooks } from 'node:module';
import { beforeEach, test } from 'node:test';
import assert from 'node:assert/strict';

import JSZip from 'jszip';

import { TrackTooLargeError } from '../core/run_track_attach';
import { installDomParser } from './xml_test_dom';

installDomParser();

type SavedInput = Parameters<typeof import('../core/data').saveRun>[0];
type AttachInput = Parameters<typeof import('../core/data').attachRunTrack>[1];

interface StoredRun {
	id: string;
	user_id: string;
	source: string;
	started_at: string;
	distance_m: number;
	metadata: Record<string, unknown> | null;
	track_url: string | null;
}

const UID = 'user-1';
const account = {
	runs: [] as StoredRun[],
	attached: [] as Array<{ id: string; input: AttachInput }>,
	/// What Storage answers an upload with; null when it takes the file.
	refusal: null as unknown,
	trashed: false,
};

beforeEach(() => {
	account.runs = [];
	account.attached = [];
	account.refusal = null;
	account.trashed = false;
});

function runsQuery() {
	const filters: Array<[string, unknown]> = [];
	let paged = false;
	const q = {
		select: () => q,
		order: () => q,
		limit: () => q,
		eq(column: string, value: unknown) {
			filters.push([column, value]);
			return q;
		},
		or() {
			paged = true;
			return q;
		},
		then<T>(resolve: (page: { data: StoredRun[]; error: null }) => T) {
			const rows = account.runs.filter((r) =>
				filters.every(([c, v]) => (r as unknown as Record<string, unknown>)[c] === v),
			);
			return Promise.resolve({ data: paged ? [] : rows, error: null }).then(resolve);
		},
	};
	return q;
}

(globalThis as Record<string, unknown>).__garminMaps = {
	supabase: { from: () => runsQuery() },
	auth: { user: { id: UID } },
	saveRun: async (input: SavedInput) => {
		if (account.trashed) return null;
		const id = `run-${account.runs.length + 1}`;
		const sends = (input.track?.length ?? 0) >= 2;
		const trackUploaded = sends && account.refusal === null;
		account.runs.push({
			id,
			user_id: UID,
			source: 'garmin',
			started_at: input.started_at.replace(/(\.\d+)?Z$/, '+00:00'),
			distance_m: input.distance_m,
			metadata: input.metadata ?? null,
			track_url: trackUploaded ? `${UID}/${id}.json.gz` : null,
		});
		return {
			id,
			trackUploaded,
			trackError: sends && !trackUploaded ? account.refusal : undefined,
			heartRateDropped: false,
		};
	},
	attachRunTrack: async (id: string, input: AttachInput) => {
		account.attached.push({ id, input });
		if (account.refusal !== null) throw account.refusal;
		const run = account.runs.find((r) => r.id === id);
		if (!run || run.track_url !== null) return false;
		run.track_url = `${UID}/${id}.json.gz`;
		return true;
	},
};

const STUB = 'stub:garmin-maps';

registerHooks({
	resolve(specifier, context, next) {
		const stubbed =
			specifier.startsWith('$app/') ||
			/(^|\/)supabase(\.ts)?$/.test(specifier) ||
			/\.svelte(\.ts)?$/.test(specifier) ||
			(specifier === '../core/data' && (context.parentURL ?? '').endsWith('/garmin-zip.ts'));
		return stubbed ? { url: STUB, format: 'module', shortCircuit: true } : next(specifier, context);
	},
	load(url, context, next) {
		if (url !== STUB) return next(url, context);
		return {
			format: 'module',
			shortCircuit: true,
			source: `
				const seam = globalThis.__garminMaps;
				export const supabase = seam.supabase;
				export const auth = seam.auth;
				export const saveRun = seam.saveRun;
				export const attachRunTrack = seam.attachRunTrack;
				export const browser = false;
			`,
		};
	},
});

const { importGarminBundle } = await import('./garmin-zip.ts');

const gpx = (day: string) =>
	`<?xml version="1.0"?><gpx xmlns="http://www.topografix.com/GPX/1/1"><trk><name>Morning</name><trkseg>${[0, 1, 2, 3]
		.map((i) => `<trkpt lat="${(12.34 + i * 0.001).toFixed(3)}" lon="45.67"><time>${day}T06:3${i}:00Z</time></trkpt>`)
		.join('')}</trkseg></trk></gpx>`;

const treadmill = `<?xml version="1.0"?><TrainingCenterDatabase xmlns="http://www.garmin.com/xmlschemas/TrainingCenterDatabase/v2"><Activities><Activity Sport="Running"><Id>2026-06-03T06:00:00Z</Id><Lap StartTime="2026-06-03T06:00:00Z"><TotalTimeSeconds>1800</TotalTimeSeconds><DistanceMeters>5000</DistanceMeters></Lap></Activity></Activities></TrainingCenterDatabase>`;

async function bundle(files: Record<string, string>): Promise<File> {
	const zip = new JSZip();
	for (const [path, body] of Object.entries(files)) zip.file(`DI_CONNECT/${path}`, body);
	return new File([(await zip.generateAsync({ type: 'uint8array' })) as BlobPart], 'garmin.zip');
}

const names = (log: { items: Array<{ name: string; startedAt: string | null }> }) =>
	log.items.map((f) => [f.name, f.startedAt]);

test('a map that did not upload is reported, and choosing the same file again adds it', async () => {
	const file = await bundle({ 'one.gpx': gpx('2026-06-01'), 'treadmill.tcx': treadmill });
	account.refusal = new Error('Failed to fetch');
	const first = await importGarminBundle(file);
	assert.deepEqual([first.imported, first.failed], [2, 0]);
	assert.deepEqual(names(first.missingMaps), [['one.gpx', '2026-06-01T06:30:00Z']]);
	assert.deepEqual([first.tooLargeMaps.items.length, first.filledMaps], [0, 0]);

	const again = await importGarminBundle(file);
	assert.deepEqual([again.imported, again.skipped, again.failed], [0, 2, 0]);
	assert.deepEqual(names(again.missingMaps), names(first.missingMaps));

	account.refusal = null;
	const third = await importGarminBundle(file);
	assert.deepEqual([third.imported, third.skipped, third.filledMaps], [0, 2, 1]);
	assert.equal(third.missingMaps.items.length, 0);
	assert.equal(account.runs.length, 2);
	const { id, input } = account.attached.at(-1)!;
	assert.equal(id, account.runs.find((r) => r.metadata?.source_file === 'one.gpx')!.id);
	assert.equal(input.track.length, 4);

	const fourth = await importGarminBundle(file);
	assert.equal(fourth.filledMaps, 0);
	assert.equal(account.attached.length, 2, 'a run with its map is not sent it again');
});

test('a map too large to store is told apart, on the first import and on the next', async () => {
	const file = await bundle({ 'one.gpx': gpx('2026-06-01') });
	account.refusal = new TrackTooLargeError();
	for (const imported of [1, 0]) {
		const out = await importGarminBundle(file);
		assert.equal(out.imported, imported);
		assert.deepEqual(names(out.tooLargeMaps), [['one.gpx', '2026-06-01T06:30:00Z']]);
		assert.equal(out.missingMaps.items.length, 0);
	}
});

test('an activity the bundle holds twice is tried and reported once', async () => {
	const file = await bundle({ 'a.gpx': gpx('2026-06-01'), 'b.gpx': gpx('2026-06-01') });
	account.refusal = new Error('Failed to fetch');
	for (const attached of [0, 1]) {
		const out = await importGarminBundle(file);
		assert.equal(out.missingMaps.items.length, 1);
		assert.equal(account.attached.length, attached);
	}
});

test('nothing is said of a map for a run that was not added or came with its map', async () => {
	account.trashed = true;
	const file = await bundle({ 'one.gpx': gpx('2026-06-01') });
	let out = await importGarminBundle(file);
	assert.deepEqual([out.trashed, out.missingMaps.items.length], [1, 0]);
	account.trashed = false;
	out = await importGarminBundle(file);
	assert.deepEqual([out.imported, out.missingMaps.items.length, out.filledMaps], [1, 0, 0]);
});

test("another provider's run without a map is left alone", async () => {
	const file = await bundle({ 'one.gpx': gpx('2026-06-01') });
	await importGarminBundle(file);
	Object.assign(account.runs[0], { source: 'strava', track_url: null });
	const out = await importGarminBundle(file);
	assert.deepEqual([out.skipped, out.filledMaps, account.attached.length], [1, 0, 0]);
});
