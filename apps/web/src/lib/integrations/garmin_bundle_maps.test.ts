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
import { restoredCopyId } from '../backup/copy_id';
import { RUN_ID_NAMESPACE } from './exported_run_id';
import { ImportRefusedError } from './import_refusal';
import { installDomParser } from './xml_test_dom';

installDomParser();

type SavedInput = Parameters<typeof import('../core/data').saveRun>[0];
type FileHeartRate = Parameters<typeof import('../core/data').fillRunHeartRate>[1];
type AttachInput = Parameters<typeof import('../core/data').attachRunTrack>[1];

interface StoredRun {
	id: string;
	user_id: string;
	source: string;
	started_at: string;
	distance_m: number;
	duration_s?: number;
	metadata: Record<string, unknown> | null;
	track_url: string | null;
	hr_series_url?: string | null;
	avg_bpm?: string | null;
	garmin_id?: string | null;
}

const UID = 'user-1';
const account = {
	runs: [] as StoredRun[],
	attached: [] as Array<{ id: string; input: AttachInput }>,
	heartRate: [] as Array<{ id: string; file: FileHeartRate }>,
	heartRateFails: false,
	/// Whether other people can see a run that is given a map.
	shown: false,
	/// The runs whose map file the folder's list has; null when it was not read.
	stored: null as string[] | null,
	/// The runs that refuse a track of fewer points than this.
	refuses: {} as Record<string, number>,
	/// Whether the map of a run is found corrupt when it is opened for heart rate.
	corrupt: false,
	/// What Storage answers an upload with; null when it takes the file.
	refusal: null as unknown,
	trashed: false,
	/// The run the account got while the import ran.
	arrived: null as StoredRun | null,
	/// Recently deleted, as `list_deleted_items` answers; an error when set to one.
	deleted: [] as Array<{ item_id: string; item_date: string | null; distance_m?: number | null; duration_s?: number | null }> | { code: string; message: string },
};

beforeEach(() => {
	account.runs = [];
	account.attached = [];
	account.heartRate = [];
	account.heartRateFails = false;
	account.refusal = null;
	account.shown = false;
	account.stored = null;
	account.refuses = {};
	account.corrupt = false;
	account.trashed = false;
	account.arrived = null;
	account.deleted = [];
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
	supabase: {
		from: () => runsQuery(),
		rpc: async () =>
			Array.isArray(account.deleted)
				? { data: account.deleted.map((d) => ({ item_kind: 'run', name: null, deleted_at: '2026-06-02T00:00:00Z', expires_at: '2026-06-30T00:00:00Z', ...d })), error: null }
				: { data: null, error: account.deleted },
	},
	auth: { user: { id: UID } },
	saveRun: async (input: SavedInput) => {
		if (account.trashed) return null;
		if (account.arrived !== null) {
			account.runs.push(account.arrived);
			return { alreadyHere: account.arrived.id };
		}
		const id = `run-${account.runs.length + 1}`;
		const sends = (input.track?.length ?? 0) >= 2;
		const trackUploaded = sends && account.refusal === null;
		account.runs.push({
			id,
			user_id: UID,
			source: 'garmin',
			started_at: input.started_at.replace(/(\.\d+)?Z$/, '+00:00'),
			distance_m: input.distance_m,
			duration_s: input.duration_s,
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
	fetchStoredMapIds: async () => account.stored && new Set(account.stored),
	fillRunHeartRate: async (id: string, file: FileHeartRate, putBack?: () => Promise<boolean>) => {
		if (account.heartRateFails) throw new Error('Failed to fetch');
		if (account.corrupt) {
			account.runs.find((r) => r.id === id)!.track_url = null;
			if (await putBack?.()) file = { ...file, series: [] };
		}
		account.heartRate.push({ id, file });
		return true;
	},
	attachRunTrack: async (id: string, input: AttachInput) => {
		account.attached.push({ id, input });
		if (account.refusal !== null) throw account.refusal;
		if (input.track.length < (account.refuses[id] ?? 0)) return 'unfit';
		const run = account.runs.find((r) => r.id === id);
		const lost = input.recorded !== undefined && account.stored !== null && !account.stored.includes(id);
		if (!run || (run.track_url !== null && !lost)) return false;
		run.track_url = `${UID}/${id}.json.gz`;
		return account.shown ? 'shown' : true;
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
				export const fillRunHeartRate = seam.fillRunHeartRate;
				export const fetchStoredMapIds = seam.fetchStoredMapIds;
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

test("another provider's run without a map is given the file's, and one with a map keeps its own (decisions § 3507)", async () => {
	const file = await bundle({ 'a.gpx': gpx('2026-06-01'), 'b.gpx': gpx('2026-06-01') });
	await importGarminBundle(file);
	const { distance_m } = account.runs[0];
	const run = (id: string, started_at: string, track_url: string | null): StoredRun => ({
		id, user_id: UID, source: 'strava', started_at, distance_m, duration_s: 180, metadata: null, track_url,
	});
	account.runs = [run('further', '2026-06-01T06:32:00+00:00', null), run('closest', '2026-06-01T06:30:05+00:00', null)];
	account.refusal = new Error('Failed to fetch');
	const failed = await importGarminBundle(file);
	assert.deepEqual([failed.skipped, failed.filledMaps, names(failed.missingMaps).length], [2, 0, 1]);
	assert.deepEqual(account.attached.map((a) => a.id), ['closest'], 'tried once for the two files');

	account.refusal = null;
	const out = await importGarminBundle(file);
	assert.deepEqual([out.skipped, out.filledMaps, out.missingMaps.items.length], [2, 1, 0]);
	assert.equal(account.attached.at(-1)!.input.track.length, 4);

	account.attached = [];
	account.runs = [run('further', '2026-06-01T06:32:00+00:00', null), run('closest', '2026-06-01T06:30:05+00:00', 'its-own')];
	assert.equal((await importGarminBundle(file)).filledMaps, 0);
	assert.deepEqual(account.attached, []);
});

test('a second file of a run the bundle just added does not give its map to the lap before', async () => {
	const day = gpx('2026-06-01');
	await importGarminBundle(await bundle({ 'a.gpx': day }));
	const { distance_m } = account.runs[0];
	account.runs = [
		{ id: 'lap-1', user_id: UID, source: 'strava', started_at: '2026-06-01T06:28:40+00:00', distance_m, duration_s: 80, metadata: null, track_url: null },
	];
	const out = await importGarminBundle(await bundle({ 'a.gpx': day, 'b.gpx': day.replace('06:30:00', '06:29:59') }));
	assert.deepEqual([out.imported, out.skipped, out.filledMaps], [1, 1, 0]);
	assert.deepEqual(account.attached, []);
});

const RUN_ID = '0b6f2d3e-6c1a-4f7e-9a51-2f9b0d2c7e11';
const named = (body: string) => {
	const mark = `<extensions><threkir:run xmlns:threkir="${RUN_ID_NAMESPACE}">${RUN_ID}</threkir:run></extensions>`;
	return body.replace('<trkseg>', `${mark}<trkseg>`).replace('</Activity>', `${mark}</Activity>`);
};
const tally = (p: Awaited<ReturnType<typeof importGarminBundle>>) => [p.imported, p.skipped, p.trashed ?? 0, p.failed];

test('a file this app wrote is known by its run id, deleted or not, whatever its start says', async () => {
	const file = await bundle({ 'one.gpx': named(gpx('2026-06-01')), 'two.tcx': named(treadmill) });
	for (const id of [RUN_ID, await restoredCopyId(UID, RUN_ID)]) {
		account.deleted = [{ item_id: id, item_date: '2020-01-01T00:00:00+00:00' }];
		assert.deepEqual(tally(await importGarminBundle(file)), [0, 0, 2, 0]);
		account.deleted = [];
		account.runs = [{ id, user_id: UID, source: 'app', started_at: '2020-01-01T00:00:00+00:00', distance_m: 1, metadata: null, track_url: null }];
		account.attached = [];
		const out = await importGarminBundle(file);
		assert.deepEqual([...tally(out), out.filledMaps], [0, 2, 0, 0, 1]);
		assert.deepEqual(account.attached.map((a) => a.id), [id]);
		account.runs = [];
	}
	assert.deepEqual(tally(await importGarminBundle(file)), [2, 0, 0, 0], 'a run neither here nor deleted is added');
});

test('a file with no id is left out when a deleted run started that second, or when one near it went as far', async () => {
	const file = await bundle({ 'one.gpx': gpx('2026-06-01'), 'two.tcx': treadmill });
	const other = { item_id: 'a', item_date: null };
	account.deleted = [other, { item_id: 'b', item_date: '2026-06-01T06:30:00.4+00:00' }, { item_id: 'c', item_date: '2026-06-03T06:00:00+00:00' }];
	assert.deepEqual(tally(await importGarminBundle(file)), [0, 0, 2, 0]);
	account.deleted = [other, { item_id: 'b', item_date: '2026-06-01T06:28:00+00:00' }, { item_id: 'c', item_date: '2026-06-03T06:03:01+00:00' }];
	assert.deepEqual(tally(await importGarminBundle(file)), [2, 0, 0, 0], 'a database that gives no distance decides nothing nearer than the second');
	const [route, indoor] = account.deleted.slice(1);
	const added = account.runs.map((r) => r.distance_m);
	account.runs = [];
	for (const [by, expected] of [[1.04, [1, 0, 1, 0]], [1.06, [2, 0, 0, 0]]] as const) {
		account.deleted = [{ ...route, distance_m: added[0] * by }, { ...indoor, distance_m: added[1] }];
		assert.deepEqual(tally(await importGarminBundle(file)), expected, `${by}: the second started three minutes and a second off`);
		account.runs = [];
	}
});

test('a file that starts after a deleted run had ended is a run of its own', async () => {
	const file = await bundle({ 'one.gpx': gpx('2026-06-01'), 'two.tcx': treadmill });
	assert.equal((await importGarminBundle(file)).imported, 2);
	const near = account.runs.map((r, i) => ({
		item_id: `${i}`,
		item_date: new Date(Date.parse(r.started_at) - 90_000).toISOString(),
		distance_m: r.distance_m,
	}));
	for (const [duration_s, expected] of [[60, [2, 0, 0, 0]], [91, [0, 0, 2, 0]], [0, [0, 0, 2, 0]]] as const) {
		account.runs = [];
		account.deleted = near.map((d) => ({ ...d, duration_s }));
		assert.deepEqual(tally(await importGarminBundle(file)), expected, `${duration_s} s`);
	}
});

test('an import that cannot read Recently deleted adds nothing, and one where it is off goes on', async () => {
	const file = await bundle({ 'one.gpx': gpx('2026-06-01') });
	account.deleted = { code: '57014', message: 'timeout' };
	await assert.rejects(importGarminBundle(file), (e: unknown) => e instanceof ImportRefusedError && e.reason === 'existing_runs_unread');
	assert.equal(account.runs.length, 0);
	account.deleted = { code: '0A000', message: 'off' };
	assert.equal((await importGarminBundle(file)).imported, 1);
});

test('a run the account got while the import ran is given the map of the file (decisions § 3448)', async () => {
	const file = await bundle({ 'one.gpx': gpx('2026-06-01') });
	const arrived = { id: 'by-event', user_id: UID, source: 'strava', started_at: '2026-06-01T06:30:00+00:00', distance_m: 1, metadata: null };
	account.arrived = { ...arrived, track_url: null };
	let out = await importGarminBundle(file);
	assert.deepEqual([...tally(out), out.filledMaps], [0, 1, 0, 0, 1]);
	assert.deepEqual(account.attached.map((a) => a.id), ['by-event']);
	account.runs = [];
	account.arrived = { ...arrived, track_url: null };
	account.refusal = new TrackTooLargeError();
	out = await importGarminBundle(file);
	assert.deepEqual([out.skipped, out.filledMaps, out.tooLargeMaps.items.length], [1, 0, 1]);
});

const treadmillWithHeartRate = treadmill.replace(
	'</Lap>',
	`<Track>${[140, 142]
		.map((bpm, i) => `<Trackpoint><Time>2026-06-03T06:0${i}:00Z</Time><HeartRateBpm><Value>${bpm}</Value></HeartRateBpm></Trackpoint>`)
		.join('')}</Track></Lap>`,
);

test("a treadmill file's heart rate goes to the closest run it matched, whichever source brought it (decisions § 3495)", async () => {
	const file = await bundle({ 'treadmill.tcx': treadmillWithHeartRate });
	const run = (id: string, started_at: string, over: Partial<StoredRun> = {}): StoredRun => ({
		id, user_id: UID, source: 'strava', started_at, distance_m: 5000, duration_s: 1800, metadata: null, track_url: null, ...over,
	});
	account.runs = [
		run('further', '2026-06-03T06:02:00+00:00'),
		run('closest', '2026-06-03T06:00:05+00:00'),
		run('other-day', '2026-06-04T06:00:00+00:00'),
	];
	const out = await importGarminBundle(file);
	assert.deepEqual([...tally(out), out.filledHeartRate, out.missingHeartRate], [0, 1, 0, 0, 1, 0]);
	assert.deepEqual(account.heartRate.map((h) => h.id), ['closest']);
	assert.deepEqual(account.heartRate[0].file.series.map((r) => r.bpm), [140, 142]);

	account.heartRate = [];
	account.runs = [run('has-one', '2026-06-03T06:00:05+00:00', { hr_series_url: `${UID}/has-one.hr.json.gz` })];
	assert.equal((await importGarminBundle(file)).filledHeartRate, 0);
	assert.deepEqual(account.heartRate, []);
});

test('the run a file of ours names is given the heart rate it lacks', async () => {
	account.runs = [{ id: RUN_ID, user_id: UID, source: 'app', started_at: '2020-01-01T00:00:00+00:00', distance_m: 1, metadata: null, track_url: null }];
	const out = await importGarminBundle(await bundle({ 'treadmill.tcx': named(treadmillWithHeartRate) }));
	assert.deepEqual([...tally(out), out.filledHeartRate], [0, 1, 0, 0, 1]);
	assert.deepEqual(account.heartRate.map((h) => [h.id, h.file.series.length]), [[RUN_ID, 2]]);
});

test('a run the account got while the import ran is given the heart rate too, and one that did not land is counted', async () => {
	const file = await bundle({ 'treadmill.tcx': treadmillWithHeartRate });
	account.arrived = { id: 'by-event', user_id: UID, source: 'strava', started_at: '2026-06-03T06:00:00+00:00', distance_m: 5000, metadata: null, track_url: null };
	const out = await importGarminBundle(file);
	assert.deepEqual([...tally(out), out.filledHeartRate], [0, 1, 0, 0, 1]);
	assert.deepEqual(account.heartRate.map((h) => h.id), ['by-event']);
	account.heartRateFails = true;
	const again = await importGarminBundle(file);
	assert.deepEqual([...tally(again), again.filledHeartRate, again.missingHeartRate], [0, 1, 0, 0, 0, 1]);
});

test('a repeat of a track session is a run of its own, whichever source brought the other', async () => {
	const file = await bundle({ 'one.gpx': gpx('2026-06-01') });
	await importGarminBundle(file);
	const first = { ...account.runs[0], id: 'lap-1', duration_s: 80 };
	const at = (ms: number) => new Date(Date.parse(first.started_at) + ms).toISOString();
	for (const [run, expected] of [
		[{ ...first, started_at: at(-120_000) }, [1, 0, 0, 0]],
		[{ ...first, started_at: at(-60_000) }, [0, 1, 0, 0]],
		[{ ...first, started_at: at(-120_000), source: 'strava' }, [1, 0, 0, 0]],
		[{ ...first, started_at: at(-60_000), source: 'strava' }, [0, 1, 0, 0]],
		[{ ...first, started_at: at(-120_000), duration_s: 0 }, [0, 1, 0, 0]],
	] as const) {
		account.runs = [run];
		assert.deepEqual(tally(await importGarminBundle(file)), expected);
	}
});

test('a second file of a run the bundle just added gives it the map or heart rate its first lacked, and nothing it has (decisions § 3523)', async () => {
	const indoor = treadmill.replaceAll('2026-06-03T06:00:00Z', '2026-06-01T06:30:00Z');
	const route = gpx('2026-06-01');
	await importGarminBundle(await bundle({ 'a.gpx': route }));
	const { distance_m } = account.runs[0];
	const bare = indoor
		.replace('<DistanceMeters>5000<', `<DistanceMeters>${distance_m}<`)
		.replace('<TotalTimeSeconds>1800<', '<TotalTimeSeconds>180<');
	account.runs = [];
	const mapped = await importGarminBundle(await bundle({ 'a.tcx': bare, 'b.gpx': route }));
	assert.deepEqual([mapped.imported, mapped.skipped, mapped.filledMaps, mapped.shownMaps], [1, 1, 1, 0]);
	assert.deepEqual(account.attached.map((a) => [a.id, a.input.track.length]), [['run-1', 4]]);

	const readings = [140, 142]
		.map((bpm, i) => `<Trackpoint><Time>2026-06-01T06:3${i}:00Z</Time><HeartRateBpm><Value>${bpm}</Value></HeartRateBpm></Trackpoint>`)
		.join('');
	Object.assign(account, { runs: [], attached: [], heartRate: [] });
	const rated = await importGarminBundle(
		await bundle({ 'a.gpx': route, 'b.tcx': bare.replace('</Lap>', `<Track>${readings}</Track></Lap>`) }),
	);
	assert.deepEqual([rated.imported, rated.skipped, rated.filledMaps, rated.filledHeartRate], [1, 1, 0, 1]);
	assert.deepEqual(account.heartRate.map((h) => [h.id, h.file.series.map((r) => r.bpm)]), [['run-1', [140, 142]]]);
	assert.deepEqual(account.attached, []);

	Object.assign(account, { runs: [], heartRate: [] });
	await importGarminBundle(await bundle({ 'a.gpx': route, 'b.gpx': route }));
	assert.deepEqual([account.attached, account.heartRate], [[], []]);
});

test('maps given to runs other people can see are counted (decisions § 3523)', async () => {
	const file = await bundle({ 'one.gpx': gpx('2026-06-01') });
	account.refusal = new Error('Failed to fetch');
	await importGarminBundle(file);
	Object.assign(account, { refusal: null, shown: true });
	const out = await importGarminBundle(file);
	assert.deepEqual([out.filledMaps, out.shownMaps], [1, 1]);
});

test('a map the run lost is put back, with the figures the file states, and a stored one is not looked at', async () => {
	const file = await bundle({ 'one.gpx': gpx('2026-06-01') });
	await importGarminBundle(file);
	const [run] = account.runs;
	for (const [stored, filled] of [[[run.id], 0], [null, 0], [[], 1]] as const) {
		account.stored = stored && [...stored];
		account.attached = [];
		const out = await importGarminBundle(file);
		assert.deepEqual([out.skipped, out.filledMaps, account.attached.length], [1, filled, filled]);
	}
	const { recorded } = account.attached[0].input;
	assert.ok(recorded);
	const { distanceM, otherDistancesM = [], ...stated } = recorded;
	assert.deepEqual(stated, { source: 'garmin', startedAt: '2026-06-01T06:30:00Z', durationS: 180 });
	assert.deepEqual([distanceM, ...otherDistancesM].map(Math.round), [run.distance_m, run.distance_m]);
});

test('a map found corrupt while heart rate is given is put back from the same file', async () => {
	const rated = gpx('2026-06-01').replace(/<\/time>/g, '</time><extensions><hr>140</hr></extensions>');
	const file = await bundle({ 'one.gpx': rated });
	await importGarminBundle(file);
	account.runs[0].source = 'strava';
	account.corrupt = true;
	const out = await importGarminBundle(file);
	assert.deepEqual([out.skipped, out.filledMaps, out.filledHeartRate], [1, 1, 1]);
	assert.deepEqual(account.heartRate.map((h) => h.file.series.length), [0], 'the readings are in the map');
});

test('a run that refused the map of every file is named once, and not when one of them fits', async () => {
	const day = gpx('2026-06-01');
	const short = day.replace(/<trkpt lat="12.342".*?<\/trkpt>/, '');
	const file = await bundle({ 'a.gpx': short, 'b.gpx': day });
	await importGarminBundle(await bundle({ 'b.gpx': day }));
	const held = { ...account.runs[0], source: 'strava', track_url: null };
	for (const [points, unfit, filled] of [[5, ['a.gpx'], 0], [4, [], 1]] as const) {
		account.runs = [{ ...held }];
		account.refuses = { [held.id]: points };
		const out = await importGarminBundle(file);
		assert.deepEqual([out.skipped, out.filledMaps, out.unfitMaps.items.map((f) => f.name)], [2, filled, unfit]);
		assert.equal(out.missingMaps.items.length, 0);
	}
});
