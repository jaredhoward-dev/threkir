// The Strava archive import end to end against an account held in memory:
//   npx tsx --test src/lib/integrations/strava_archive_import.test.ts
//
// Tracks here are GeoJSON or FIT members. GPX and TCX ones are in
// strava_archive_xml_members.test.ts, through the DOMParser xml_test_dom.ts
// supplies, and in a browser in tests-e2e/settings/strava-archive-import.spec.ts.

import { test } from 'node:test';
import assert from 'node:assert/strict';

import { readFileSync } from 'node:fs';
import { gzipSync } from 'node:zlib';

import JSZip from 'jszip';

import type { FileHeartRate } from '../core/run_heart_rate';
import { MAX_MEMBER_BYTES } from '../core/unpack_limit';
import { declaringSize } from './zip_test_sizes';
import { TrackTooLargeError } from '../core/run_track_attach';
import { asImportRefusal } from './import_refusal';
import {
	importStravaZip,
	leftOutTotal,
	type ExistingRun,
	type StravaArchiveStore,
	type StravaRunInput,
} from './strava-zip';
import { toExistingRun } from './strava-zip-dedupe';
import type { ShoeLike } from './strava_gear';
import { isOtherUpload, type StravaEffort } from './strava_other_upload';
import { installDomParser } from './xml_test_dom';

// node has no DOMParser; the GPX members below need one.
installDomParser();

const HEADER =
	'Activity ID,Activity Date,Activity Name,Activity Type,Activity Description,Activity Gear,Filename,Elapsed Time,Distance,Elapsed Time,Moving Time,Distance,Elevation Gain,Media';

interface Row {
	id: string;
	date?: string;
	name?: string;
	type?: string;
	description?: string;
	gear?: string;
	file?: string;
	metres?: number;
	seconds?: number;
	media?: string;
}

const TRACK = JSON.stringify({
	type: 'LineString',
	coordinates: Array.from({ length: 5 }, (_, i) => [-0.1278 + i * 0.001, 51.5 + i * 0.001, 10 + i]),
});

const q = (s: string) => `"${s.replace(/"/g, '""')}"`;

function csv(rows: Row[], header = HEADER): string {
	return [
		header,
		...rows.map((r) =>
			[
				r.id,
				q(r.date ?? 'Mar 10, 2019, 1:15:00 AM'),
				q(r.name ?? `Run ${r.id}`),
				r.type ?? 'Run',
				q(r.description ?? ''),
				q(r.gear ?? ''),
				r.file ?? '',
				r.seconds ?? 2400,
				((r.metres ?? 5000) / 1000).toFixed(2),
				r.seconds ?? 2400,
				r.seconds ?? 1800,
				r.metres ?? 5000,
				42,
				q(r.media ?? ''),
			].join(','),
		),
		'',
	].join('\n');
}

async function zipOf(files: Record<string, string | Uint8Array>): Promise<Blob> {
	const zip = new JSZip();
	for (const [path, body] of Object.entries(files)) zip.file(path, body);
	return new Blob([(await zip.generateAsync({ type: 'uint8array' })) as BlobPart]);
}

/// An account that behaves like the real one: an id is unique, and what was
/// saved is what the next import reads back.
class Account implements StravaArchiveStore {
	runs: { id: string; input: StravaRunInput; track: boolean; photos: string[]; pending: string[] }[] = [];
	others: ExistingRun[] = [];
	gear: ShoeLike[] = [];
	worn: [string, string][] = [];
	given: [string, FileHeartRate][] = [];
	online = true;
	here = true;
	/// Whether other people can see a run that is given a map.
	shown = false;
	failPhoto = (_path: string) => false;
	unusable = (_path: string) => false;
	/// How many of the next records of what a run is owed fail.
	clearsFailing = 0;
	onSave = () => {};
	/// External ids the runner deleted and can still restore.
	trash = new Set<string>();

	signedIn = () => this.here;
	existingRuns = async () => [
		...this.others,
		...this.runs.map((r) =>
			toExistingRun({
				id: r.id,
				source: r.input.source,
				started_at: r.input.started_at,
				distance_m: r.input.distance_m,
				duration_s: r.input.duration_s,
				external_id: r.input.external_id,
				track_url: r.track ? 'x' : null,
				run_gear: this.worn.filter(([id]) => id === r.id),
				metadata: { ...r.input.metadata, import_pending_photos: r.pending },
			}),
		),
	];
	shoes = async () => this.gear;
	saveRun: StravaArchiveStore['saveRun'] = async (input: StravaRunInput) => {
		this.onSave();
		if (this.trash.has(input.external_id)) return null;
		if (this.runs.some((r) => r.input.external_id === input.external_id)) {
			throw Object.assign(new Error('duplicate key'), { code: '23505' });
		}
		const id = `run-${this.runs.length + 1}`;
		const trackUploaded = input.track !== undefined && this.online;
		const pending = (input.metadata.import_pending_photos as string[] | undefined) ?? [];
		this.runs.push({ id, input, track: trackUploaded, photos: [], pending });
		return {
			id,
			trackUploaded,
			trackError: (input.track && !trackUploaded ? new Error('Failed to fetch') : undefined) as unknown,
			heartRateDropped: false,
		};
	};
	attachTrack: StravaArchiveStore['attachTrack'] = async (runId) => {
		if (!this.online) throw new Error('Failed to fetch');
		this.run(runId).track = true;
		return this.shown ? 'shown' : true;
	};
	addPhoto = async (runId: string, path: string): Promise<'added' | 'already_there' | 'unusable'> => {
		if (!this.online || this.failPhoto(path)) throw new Error('Failed to fetch');
		if (this.unusable(path)) return 'unusable';
		if (this.run(runId).photos.includes(path)) return 'already_there';
		this.run(runId).photos.push(path);
		return 'added';
	};
	knownRun = async () => null;
	setPendingPhotos: StravaArchiveStore['setPendingPhotos'] = async (runId, paths) => {
		if (this.clearsFailing > 0) {
			this.clearsFailing--;
			throw new Error('Failed to fetch');
		}
		this.run(runId).pending = [...paths];
	};
	setShoe = async (runId: string, shoeId: string) => {
		this.worn.push([runId, shoeId]);
	};
	giveShoe = async (runId: string, shoeId: string) => {
		if (!this.online) throw new Error('Failed to fetch');
		this.worn.push([runId, shoeId]);
		return true;
	};
	giveHeartRate: StravaArchiveStore['giveHeartRate'] = async (runId, file) => {
		if (!this.online) throw new Error('Failed to fetch');
		this.given.push([runId, file]);
		return true;
	};
	run = (id: string) => this.runs.find((r) => r.id === id)!;
}

async function refusalOf(p: Promise<unknown>) {
	try {
		await p;
	} catch (err) {
		return asImportRefusal(err);
	}
	return null;
}

test('a run recorded in the app two seconds and a few metres apart is not imported again', async () => {
	const account = new Account();
	account.others = [
		{
			id: 'app-1',
			source: 'app',
			started_at: '2019-03-10T01:15:02+00:00',
			distance_m: 4993,
			duration_s: 1800,
			stravaId: null,
			hasTrack: true,
			pendingPhotos: [],
		},
	];
	const out = await importStravaZip(
		await zipOf({
			'activities.csv': csv([{ id: '1' }, { id: '2', date: 'Mar 11, 2019, 1:15:00 AM' }]),
		}),
		account,
	);
	assert.deepEqual([out.imported, out.skipped, out.failed], [1, 1, 0]);
	assert.deepEqual(account.runs.map((r) => r.input.external_id), ['strava:2']);
});

test('a second upload of one run is told apart by the case table every copy of the rule replays', () => {
	type Effort = { start_s: number; distance_m: number; duration_s: number };
	const { cases } = JSON.parse(
		readFileSync(new URL('../../../../../fixtures/strava_other_upload_cases.json', import.meta.url), 'utf8'),
	) as { cases: { name: string; candidate: Effort; held: Effort[]; other_upload: boolean }[] };
	assert.ok(cases.length >= 18);
	const t0 = Date.parse('2026-04-15T07:00:00Z');
	const effort = (e: Effort): StravaEffort => ({
		startedAtMs: t0 + e.start_s * 1000,
		distanceM: e.distance_m,
		durationS: e.duration_s,
	});
	for (const c of cases) {
		assert.equal(isOtherUpload(effort(c.candidate), c.held.map(effort)), c.other_upload, c.name);
	}
});

test('repeats of a track session, one after another, are each their own run', async () => {
	const account = new Account();
	const rep = { metres: 400, seconds: 90 };
	const rows = [
		{ id: '1', ...rep },
		{ id: '2', date: 'Mar 10, 2019, 1:17:30 AM', ...rep },
		{ id: '3', date: 'Mar 10, 2019, 1:20:00 AM', ...rep },
	];
	const file = await zipOf({ 'activities.csv': csv(rows) });
	assert.equal((await importStravaZip(file, account)).imported, 3);
	const again = await importStravaZip(file, account);
	assert.deepEqual([again.imported, again.skipped], [0, 3]);
});

test('one run uploaded to Strava twice, by a watch and by a phone, is added once', async () => {
	const account = new Account();
	const rows = [{ id: '1' }, { id: '2', date: 'Mar 10, 2019, 1:15:20 AM', metres: 5050 }];
	const file = await zipOf({ 'activities.csv': csv(rows) });
	const out = await importStravaZip(file, account);
	assert.deepEqual([out.imported, out.skipped], [1, 1]);
	assert.deepEqual(account.runs.map((r) => r.input.external_id), ['strava:1']);

	// The other upload of a run that is already here from Strava, and the
	// repeat that follows one already here.
	const later = await importStravaZip(
		await zipOf({
			'activities.csv': csv([
				{ id: '3', date: 'Mar 10, 2019, 1:14:50 AM', metres: 4980 },
				{ id: '4', date: 'Mar 12, 2019, 1:15:00 AM', metres: 400, seconds: 90 },
				{ id: '5', date: 'Mar 12, 2019, 1:17:30 AM', metres: 400, seconds: 90 },
			]),
		}),
		account,
	);
	assert.deepEqual([later.imported, later.skipped], [2, 1]);
});

const GPX_HALF_HOUR = `<?xml version="1.0"?>
<gpx version="1.1" creator="test"><trk><trkseg>
  <trkpt lat="47.37" lon="8.54"><ele>400</ele><time>2019-03-10T01:15:00Z</time></trkpt>
  <trkpt lat="47.371" lon="8.541"><ele>405</ele><time>2019-03-10T01:45:00Z</time></trkpt>
</trkseg></trk></gpx>`;

test('one run uploaded twice with no time in either row is added once, by the time its file spans', async () => {
	const account = new Account();
	const out = await importStravaZip(
		await zipOf({
			'activities.csv': csv([
				{ id: '1', seconds: 0, file: 'activities/1.gpx' },
				{ id: '2', seconds: 0, file: 'activities/2.gpx' },
			]),
			'activities/1.gpx': GPX_HALF_HOUR,
			'activities/2.gpx': GPX_HALF_HOUR,
		}),
		account,
	);
	assert.deepEqual([out.imported, out.skipped], [1, 1]);
	assert.deepEqual(account.runs.map((r) => [r.input.external_id, r.input.duration_s]), [['strava:1', 1800]]);

	// With no file there is no span: neither lasted any time, so both are kept.
	const bare = await importStravaZip(
		await zipOf({
			'activities.csv': csv([
				{ id: '3', date: 'Mar 12, 2019, 1:15:00 AM', seconds: 0 },
				{ id: '4', date: 'Mar 12, 2019, 1:15:00 AM', seconds: 0 },
			]),
		}),
		account,
	);
	assert.deepEqual([bare.imported, bare.skipped], [2, 0]);
	assert.deepEqual(account.runs.slice(1).map((r) => r.input.duration_s), [0, 0]);
});

test('a map that did not upload is reported, and running the archive again fills it in', async () => {
	const account = new Account();
	const file = await zipOf({
		'activities.csv': csv([{ id: '1', file: 'activities/1.geojson' }]),
		'activities/1.geojson': TRACK,
	});
	account.online = false;
	const first = await importStravaZip(file, account);
	assert.deepEqual([first.imported, first.failed], [1, 0]);
	assert.deepEqual(
		first.missingMaps.items.map((f) => [f.name, f.reason]),
		[['Run 1', 'network']],
	);

	const stillOffline = await importStravaZip(file, account);
	assert.equal(stillOffline.missingMaps.items.length, 1, 'a second failure is still reported');
	assert.equal(stillOffline.filledMaps, 0);

	account.online = true;
	const second = await importStravaZip(file, account);
	assert.deepEqual([second.imported, second.skipped, second.filledMaps], [0, 1, 1]);
	assert.equal(second.missingMaps.items.length, 0);
	assert.equal(account.runs[0].track, true);

	const third = await importStravaZip(file, account);
	assert.equal(third.filledMaps, 0, 'a run with its map is left alone');
});

test('a map too large for the account is kept apart from the maps to try again, on every pass', async () => {
	const account = new Account();
	const saveRun = account.saveRun;
	account.saveRun = async (input) => {
		account.online = false;
		const saved = await saveRun(input);
		return saved === null || 'alreadyHere' in saved ? saved : { ...saved, trackError: new TrackTooLargeError() };
	};
	account.attachTrack = async () => {
		throw new TrackTooLargeError();
	};
	const file = await zipOf({
		'activities.csv': csv([{ id: '1', file: 'activities/1.geojson' }]),
		'activities/1.geojson': TRACK,
	});
	const first = await importStravaZip(file, account);
	assert.deepEqual([first.imported, first.failed], [1, 0]);
	const again = await importStravaZip(file, account);
	assert.deepEqual([again.imported, again.skipped, again.filledMaps], [0, 1, 0]);
	for (const out of [first, again]) {
		assert.deepEqual(
			out.tooLargeMaps.items.map((f) => [f.name, f.reason]),
			[['Run 1', 'too_large']],
		);
		assert.equal(out.missingMaps.items.length + out.unreadableMaps.items.length, 0);
	}
});

test('an activity the account got while the import ran is given its map, photos and words (decisions § 3448)', async () => {
	const account = new Account();
	const arrive = (id: string, track: boolean, metadata: StravaRunInput['metadata']) => {
		account.runs = [{ id, input: { ...arrived, metadata }, track, photos: [], pending: [] }];
		account.saveRun = async () => ({ alreadyHere: id });
	};
	const arrived: StravaRunInput = {
		started_at: '2026-05-01T10:00:00Z',
		distance_m: 5000,
		duration_s: 1500,
		elevation_m: null,
		source: 'strava',
		activity_type: 'run',
		metadata: {},
		title: null,
		external_id: 'other:1',
		isPublic: false,
		followersOnly: false,
	};
	const file = await zipOf({
		'activities.csv': csv([{ id: '1', file: 'activities/1.geojson', media: 'media/a.jpg|media/b.jpg' }]),
		'activities/1.geojson': TRACK,
		'media/a.jpg': 'a',
		'media/b.jpg': 'b',
	});
	const spy: Array<[string, readonly string[], unknown]> = [];
	const setPending = account.setPendingPhotos;
	account.setPendingPhotos = async (id, paths, own) => {
		spy.push([id, [...paths], own]);
		return setPending(id, paths, own);
	};
	account.failPhoto = (p) => p === 'media/b.jpg';
	arrive('by-event', false, {});
	// The list this import compares with is read before the event lands.
	account.existingRuns = async () => [];
	const out = await importStravaZip(file, account);
	assert.deepEqual([out.imported, out.skipped, out.trashed, out.failed], [0, 1, 0, 0]);
	assert.equal(out.filledMaps, 1);
	assert.equal(account.runs[0].track, true);
	assert.deepEqual(account.runs[0].photos, ['media/a.jpg']);
	assert.deepEqual(account.runs[0].pending, ['media/b.jpg']);
	assert.equal(out.missingPhotos.items.length, 1);
	assert.deepEqual(spy[0].slice(0, 2), ['by-event', ['media/a.jpg', 'media/b.jpg']]);
	assert.equal((spy[0][2] as { title?: string }).title, 'Run 1');
});

test('photos go up though recording them as owed fails, and the activity is said to have failed', async () => {
	const account = new Account();
	const arrived: StravaRunInput = {
		started_at: '2026-05-01T10:00:00Z', distance_m: 5000, duration_s: 1500, elevation_m: null, source: 'strava',
		activity_type: 'run', metadata: {}, title: null, external_id: 'other:1', isPublic: false, followersOnly: false,
	};
	account.runs = [{ id: 'by-event', input: arrived, track: false, photos: [], pending: [] }];
	account.existingRuns = async () => [];
	account.saveRun = async () => ({ alreadyHere: 'by-event' });
	account.clearsFailing = 1;
	const out = await importStravaZip(
		await zipOf({
			'activities.csv': csv([{ id: '1', file: 'activities/1.geojson', media: 'media/a.jpg' }]),
			'activities/1.geojson': TRACK,
			'media/a.jpg': 'a',
		}),
		account,
	);
	assert.deepEqual(account.runs[0].photos, ['media/a.jpg']);
	assert.deepEqual([out.failed, out.skipped, out.filledMaps], [1, 0, 1]);
});

test("another source's run is given the photos it is still owed, the closest one when two could be it", async () => {
	const account = new Account();
	const at = (s: number) => new Date(Date.parse('2019-03-10T01:15:00Z') + s * 1000).toISOString();
	const run = (id: string, s: number, pending: string[]) => ({
		id,
		input: { started_at: at(s), distance_m: 5000, duration_s: 2400, source: 'garmin', metadata: {}, external_id: id } as unknown as StravaRunInput,
		track: true,
		photos: [],
		pending,
	});
	account.runs = [run('far', 100, []), run('it', 2, ['media/a.jpg']), run('other', -90, [])];
	const out = await importStravaZip(
		await zipOf({ 'activities.csv': csv([{ id: '1', media: 'media/a.jpg' }]), 'media/a.jpg': 'a' }),
		account,
	);
	assert.deepEqual([out.imported, out.skipped, out.filledPhotos], [0, 1, 1]);
	assert.deepEqual(account.run('it').photos, ['media/a.jpg']);
	assert.deepEqual(account.run('it').pending, []);
});

test('a lap another source brought before the import does not take the next lap', async () => {
	const lap = async (duration_s: number) => {
		const account = new Account();
		account.others = [
			toExistingRun({ id: 'lap-1', source: 'garmin', started_at: '2019-03-10T01:12:30Z', distance_m: 400, duration_s, external_id: null, track_url: 'x', metadata: null }),
		];
		return importStravaZip(await zipOf({ 'activities.csv': csv([{ id: '1', metres: 400, seconds: 80 }]) }), account);
	};
	assert.equal((await lap(80)).imported, 1);
	assert.equal((await lap(0)).skipped, 1);
});

test('photos that did not upload are remembered and only they are tried again', async () => {
	const account = new Account();
	const file = await zipOf({
		'activities.csv': csv([{ id: '1', media: 'media/a.jpg|media/b.jpg|media/gone.jpg|media/c.mp4' }]),
		'media/a.jpg': 'a',
		'media/b.jpg': 'b',
		'media/c.mp4': 'c',
	});
	account.failPhoto = (p) => p === 'media/b.jpg';
	const first = await importStravaZip(file, account);
	assert.equal(first.missingPhotos.items.length, 1);
	assert.deepEqual(account.runs[0].photos, ['media/a.jpg']);
	assert.deepEqual(account.runs[0].pending, ['media/b.jpg']);

	account.failPhoto = () => false;
	const second = await importStravaZip(file, account);
	assert.equal(second.filledPhotos, 1);
	assert.deepEqual(account.runs[0].photos, ['media/a.jpg', 'media/b.jpg']);
	assert.deepEqual(account.runs[0].pending, []);
	assert.equal((await importStravaZip(file, account)).filledPhotos, 0);
});

test('a photo that can never be stored is given up, and one this archive lacks stays owed', async () => {
	const account = new Account();
	const rows = csv([{ id: '1', media: 'media/a.jpg|media/b.jpg' }]);
	const file = await zipOf({ 'activities.csv': rows, 'media/a.jpg': 'a', 'media/b.jpg': 'b' });
	account.failPhoto = () => true;
	await importStravaZip(file, account);
	assert.deepEqual(account.runs[0].pending, ['media/a.jpg', 'media/b.jpg']);

	account.failPhoto = () => false;
	account.unusable = (p) => p === 'media/a.jpg';
	const lacking = await importStravaZip(await zipOf({ 'activities.csv': rows, 'media/a.jpg': 'a' }), account);
	assert.deepEqual([lacking.lostPhotos, lacking.filledPhotos], [2, 0]);
	assert.equal(lacking.missingPhotos.items.length, 0, 'this file has nothing more to give');
	assert.deepEqual(account.runs[0].pending, ['media/b.jpg']);

	const whole = await importStravaZip(file, account);
	assert.deepEqual([whole.lostPhotos, whole.filledPhotos], [0, 1]);
	assert.deepEqual(account.runs[0].pending, []);
});

test('a photo already there is not counted as added, and the list is cleared on a second try', async () => {
	const account = new Account();
	const file = await zipOf({
		'activities.csv': csv([{ id: '1', media: 'media/a.jpg' }]),
		'media/a.jpg': 'a',
	});
	account.clearsFailing = 2;
	await importStravaZip(file, account);
	assert.deepEqual(account.runs[0].pending, ['media/a.jpg']);

	account.clearsFailing = 1;
	assert.equal((await importStravaZip(file, account)).filledPhotos, 0);
	assert.deepEqual(account.runs[0].pending, []);
});

test('a tab closed part-way leaves nothing a second import cannot finish', async () => {
	const account = new Account();
	const file = await zipOf({
		'activities.csv': csv([
			{ id: '1', file: 'activities/1.geojson', media: 'media/a.jpg' },
			{ id: '2', date: 'Mar 12, 2019, 1:15:00 AM' },
		]),
		'activities/1.geojson': TRACK,
		'media/a.jpg': 'a',
	});
	// The row landed and the tab went: no map, the photo still owed.
	account.online = false;
	account.onSave = () => {
		if (account.runs.length === 1) account.here = false;
	};
	await importStravaZip(file, account).catch(() => {});
	account.runs = account.runs.slice(0, 1);
	Object.assign(account, { online: true, here: true, onSave: () => {} });

	const out = await importStravaZip(file, account);
	assert.deepEqual([out.imported, out.skipped, out.filledMaps, out.filledPhotos], [1, 1, 1, 1]);
	assert.equal(account.runs.length, 2);
});

test('a run another tab added first counts as already here', async () => {
	const account = new Account();
	const file = await zipOf({ 'activities.csv': csv([{ id: '1' }]) });
	await importStravaZip(file, account);
	account.existingRuns = async () => [];
	const out = await importStravaZip(file, account);
	assert.deepEqual([out.imported, out.skipped, out.failed], [0, 1, 0]);
});

test('a run waiting in Recently deleted is counted as that, not added and not failed', async () => {
	const account = new Account();
	account.trash.add('strava:1');
	const file = await zipOf({
		'activities.csv': csv([
			{ id: '1', file: 'activities/1.geojson', media: 'media/a.jpg' },
			{ id: '2', date: 'Mar 12, 2019, 1:15:00 AM' },
		]),
		'activities/1.geojson': TRACK,
		'media/a.jpg': 'a',
	});
	const out = await importStravaZip(file, account);
	assert.deepEqual([out.imported, out.skipped, out.trashed, out.failed], [1, 0, 1, 0]);
	assert.equal(out.missingMaps.items.length + out.missingPhotos.items.length, 0);
	assert.deepEqual(account.runs.map((r) => r.input.external_id), ['strava:2']);
});

/// A FIT recorded on a treadmill: three heart-rate records with no position,
/// and a session of 1800 s over 5000 m whose sub_sport is treadmill (1) unless
/// another is given.
function treadmillFit(subSport = 1, { session: withSession = true } = {}): Uint8Array {
	const chunks: Buffer[] = [];
	const define = (local: number, global: number, fields: [number, number, number][]) => {
		const def = Buffer.alloc(6 + fields.length * 3);
		def[0] = 0x40 | local;
		def.writeUInt16LE(global, 3);
		def[5] = fields.length;
		fields.forEach((f, i) => def.set(f, 6 + i * 3));
		chunks.push(def);
	};
	const t0 = 1000000000;
	define(0, 20, [[253, 4, 0x86], [3, 1, 0x02]]);
	for (const [dt, bpm] of [[0, 140], [1, 150], [2, 160]] as const) {
		const d = Buffer.alloc(6);
		d.writeUInt32LE(t0 + dt, 1);
		d[5] = bpm;
		chunks.push(d);
	}
	if (!withSession) return fitFile(chunks);
	define(1, 18, [[2, 4, 0x86], [5, 1, 0x00], [6, 1, 0x00], [7, 4, 0x86], [9, 4, 0x86]]);
	const session = Buffer.alloc(15);
	session[0] = 1;
	session.writeUInt32LE(t0, 1);
	session[5] = 1;
	session[6] = subSport;
	session.writeUInt32LE(1800 * 1000, 7);
	session.writeUInt32LE(5000 * 100, 11);
	chunks.push(session);
	return fitFile(chunks);
}

function fitFile(chunks: Buffer[]): Uint8Array {
	const body = Buffer.concat(chunks);
	const header = Buffer.alloc(12);
	header[0] = 12;
	header[1] = 0x10;
	header.writeUInt16LE(2140, 2);
	header.writeUInt32LE(body.length, 4);
	header.write('.FIT', 8, 'ascii');
	return new Uint8Array(Buffer.concat([header, body, Buffer.alloc(2)]));
}

test('a treadmill file comes in without a map, with its heart rate and Strava\'s distance and time', async () => {
	const account = new Account();
	const out = await importStravaZip(
		await zipOf({
			'activities.csv': csv([{ id: '1', file: 'activities/1.fit', metres: 4800 }]),
			'activities/1.fit': treadmillFit(),
		}),
		account,
	);
	assert.deepEqual([out.imported, out.failed, out.missingMaps.items.length], [1, 0, 0]);
	const { input } = account.runs[0];
	assert.equal(input.track, undefined);
	assert.deepEqual(input.hrSeries?.map((s) => s.bpm), [140, 150, 160]);
	assert.deepEqual([input.distance_m, input.duration_s], [4800, 1800]);
});

test('a treadmill file gives the distance when the csv row has none', async () => {
	const account = new Account();
	await importStravaZip(
		await zipOf({
			'activities.csv': csv([{ id: '1', file: 'activities/1.fit', metres: 0 }]),
			'activities/1.fit': treadmillFit(),
		}),
		account,
	);
	assert.equal(account.runs[0].input.distance_m, 5000);
});

test('a FIT whose session says treadmill, indoor or virtual is an indoor run', async () => {
	for (const subSport of [1, 45, 58]) {
		const account = new Account();
		await importStravaZip(
			await zipOf({
				'activities.csv': csv([{ id: '1', file: 'activities/1.fit', metres: 4800 }]),
				'activities/1.fit': treadmillFit(subSport),
			}),
			account,
		);
		assert.equal(account.runs[0].input.metadata.indoor, true, `sub_sport ${subSport}`);
	}
});

test('a file with no positions and no indoor sub_sport is not marked indoor', async () => {
	const account = new Account();
	await importStravaZip(
		await zipOf({
			'activities.csv': csv([
				{ id: '1', file: 'activities/1.fit', metres: 4800 },
				{ id: '2', date: 'Mar 12, 2019, 1:15:00 AM' },
				{ id: '3', date: 'Mar 13, 2019, 1:15:00 AM', file: 'activities/3.geojson' },
			]),
			'activities/1.fit': treadmillFit(0),
			'activities/3.geojson': TRACK,
		}),
		account,
	);
	assert.equal(account.runs.length, 3);
	for (const run of account.runs) assert.equal('indoor' in run.input.metadata, false);
});

test('a row Strava names a virtual run is an indoor run, with or without a file', async () => {
	const account = new Account();
	await importStravaZip(
		await zipOf({
			'activities.csv': csv([
				{ id: '1', type: 'Virtual Run' },
				{ id: '2', type: 'Virtueller Lauf', date: 'Mar 12, 2019, 1:15:00 AM', file: 'activities/2.geojson' },
				{ id: '3', type: 'Trail Run', date: 'Mar 13, 2019, 1:15:00 AM' },
			]),
			'activities/2.geojson': TRACK,
		}),
		account,
	);
	assert.equal(account.runs.length, 3);
	const indoorById = Object.fromEntries(
		account.runs.map((r) => [r.input.metadata.strava_id, r.input.metadata.indoor === true]),
	);
	assert.deepEqual(indoorById, { '1': true, '2': true, '3': false });
});

test('an archive zipped again from its folder imports with its tracks', async () => {
	const account = new Account();
	const out = await importStravaZip(
		await zipOf({
			'export_1/activities.csv': csv([{ id: '1', file: 'activities/1.geojson' }]),
			'export_1/activities/1.geojson': TRACK,
			'__MACOSX/export_1/._activities.csv': 'x',
		}),
		account,
	);
	assert.equal(out.imported, 1);
	assert.equal(account.runs[0].track, true);
});

test('the description becomes the notes and the gear the shoe of that name', async () => {
	const account = new Account();
	account.gear = [
		{ id: 'shoe-1', kind: 'shoe', name: 'Pegasus 39', brand: 'Nike', model: null, retired_at: '2021-01-01' },
	];
	await importStravaZip(
		await zipOf({
			'activities.csv': csv([
				{ id: '1', description: 'line one\nline "two"', gear: 'Nike Pegasus 39' },
				{ id: '2', date: 'Mar 12, 2019, 1:15:00 AM', gear: 'Something else' },
			]),
		}),
		account,
	);
	assert.equal(account.runs[0].input.metadata.notes, 'line one\nline "two"');
	assert.equal('notes' in account.runs[1].input.metadata, false);
	assert.deepEqual(account.worn, [['run-1', 'shoe-1']]);
});

test('heart rate and cadence come from the csv, cadence as steps of both feet', async () => {
	const account = new Account();
	const header = 'Activity ID,Activity Date,Activity Type,Filename,Moving Time,Distance,Average Cadence,Max Heart Rate,Average Heart Rate';
	await importStravaZip(
		await zipOf({ 'activities.csv': `${header}\n1,"Mar 10, 2019, 1:15:00 AM",Run,,1800,5.00,85.4,171.0,150.6\n` }),
		account,
	);
	const { cadence_spm, max_bpm, avg_bpm } = account.runs[0].input.metadata;
	assert.deepEqual({ cadence_spm, max_bpm, avg_bpm }, { cadence_spm: 171, max_bpm: 171, avg_bpm: 151 });
});

test('a run already here is given the heart rate and the shoe it lacks, and nothing it has (decisions § 3495)', async () => {
	const header = 'Activity ID,Activity Date,Activity Type,Activity Gear,Filename,Moving Time,Distance,Max Heart Rate,Average Heart Rate';
	const file = await zipOf({
		'activities.csv': `${header}\n1,"Mar 10, 2019, 1:15:00 AM",Run,Pegasus,activities/1.gpx,1800,5.00,171.0,150.6\n`,
		'activities/1.gpx': `<?xml version="1.0"?><gpx xmlns="http://www.topografix.com/GPX/1/1" xmlns:gpxtpx="http://www.garmin.com/xmlschemas/TrackPointExtension/v1"><trk><trkseg>${[0, 1, 2]
			.map((i) => `<trkpt lat="51.50${i}" lon="-0.127"><time>2019-03-10T01:15:0${i}Z</time><extensions><gpxtpx:TrackPointExtension><gpxtpx:hr>${140 + i}</gpxtpx:hr></gpxtpx:TrackPointExtension></extensions></trkpt>`)
			.join('')}</trkseg></trk></gpx>`,
	});
	const run: ExistingRun = {
		id: 'watch-1', source: 'garmin', started_at: '2019-03-10T01:15:02+00:00', distance_m: 5000, duration_s: 1800, stravaId: null,
		hasTrack: true, hasAverageHeartRate: false, hasHeartRateSeries: false, hasGear: false, pendingPhotos: [],
	};
	const given = async (over: Partial<ExistingRun>, online = true) => {
		const account = new Account();
		account.gear = [{ id: 'shoe-1', kind: 'shoe', name: 'Pegasus', brand: null, model: null, retired_at: null }];
		account.others = [{ ...run, ...over }];
		account.online = online;
		return { account, out: await importStravaZip(file, account) };
	};
	const { account, out } = await given({});
	assert.deepEqual([out.imported, out.skipped, out.failed, out.filledHeartRate, out.filledShoes, out.missingHeartRate], [0, 1, 0, 1, 1, 0]);
	assert.deepEqual(account.worn, [['watch-1', 'shoe-1']]);
	const [[id, rate]] = account.given;
	assert.deepEqual([id, rate.avgBpm, rate.maxBpm, rate.series.map((r) => r.bpm)], ['watch-1', 151, 171, [140, 141, 142]]);

	const whole = await given({ hasAverageHeartRate: true, hasHeartRateSeries: true, hasGear: true });
	assert.deepEqual([whole.account.given, whole.account.worn], [[], []]);
	const earlier = await given({ source: 'strava', stravaId: '1', hasAverageHeartRate: true, hasGear: true });
	assert.deepEqual(earlier.account.given, [], 'an earlier import brought its map with the heart rate along it');

	const offline = await given({}, false);
	assert.deepEqual([offline.out.skipped, offline.out.failed, offline.out.filledHeartRate, offline.out.missingHeartRate], [1, 0, 0, 1]);
});

test('a second Strava upload gives the run already here what its own row does not (decisions § 3507)', async () => {
	const header = 'Activity ID,Activity Date,Activity Type,Activity Gear,Filename,Moving Time,Distance,Max Heart Rate,Average Heart Rate';
	const row = (id: string, at: string, rest: string) => `${id},"Mar 10, 2019, ${at} AM",Run,${rest}\n`;
	const file = (rows: string) => zipOf({ 'activities.csv': `${header}\n${rows}`, 'activities/2.geojson': TRACK });
	const upload = row('2', '1:15:20', 'Vaporfly,activities/2.geojson,1800,5.00,171.0,150.6');
	const own = row('1', '1:15:00', 'Pegasus,,1800,5.00,,');
	const run = { started_at: '2019-03-10T01:15:00Z', distance_m: 5000, duration_s: 1800, source: 'strava', metadata: {} };
	const arrive = async (rows: string) => {
		const account = new Account();
		account.gear = ['Pegasus', 'Vaporfly'].map((name) => ({ id: name, kind: 'shoe', name, brand: null, model: null, retired_at: null }));
		account.runs = [
			{ id: 'other-day', input: { ...run, started_at: '2019-03-11T01:15:00Z', external_id: 'strava:9' } as unknown as StravaRunInput, track: false, photos: [], pending: [] },
			{ id: 'watch', input: { ...run, external_id: 'strava:1' } as unknown as StravaRunInput, track: false, photos: [], pending: ['media/own.jpg'] },
		];
		account.giveShoe = async (runId, shoeId) => {
			if (account.worn.some(([id]) => id === runId)) return false;
			account.worn.push([runId, shoeId]);
			return true;
		};
		return { account, out: await importStravaZip(await file(rows), account) };
	};
	for (const [rows, skipped, shoe, lostPhotos] of [
		[upload, 1, 'Vaporfly', 0],
		[upload + own, 2, 'Pegasus', 1],
	] as const) {
		const { account, out } = await arrive(rows);
		assert.deepEqual([out.imported, out.skipped, out.failed], [0, skipped, 0]);
		assert.deepEqual([out.filledMaps, out.filledHeartRate, out.filledShoes, out.lostPhotos], [1, 1, 1, lostPhotos]);
		assert.deepEqual(account.runs.map((r) => r.track), [false, true]);
		assert.deepEqual(account.given.map(([id, rate]) => [id, rate.avgBpm, rate.maxBpm]), [['watch', 151, 171]]);
		assert.deepEqual(account.worn, [['watch', shoe]]);
	}
});

test('a second upload in the archive gives the run just added what its own row lacks, and nothing it has (decisions § 3523)', async () => {
	const header = 'Activity ID,Activity Date,Activity Type,Activity Gear,Filename,Moving Time,Distance,Max Heart Rate,Average Heart Rate';
	const row = (id: string, at: string, rest: string) => `${id},"Mar 10, 2019, ${at} AM",Run,${rest}\n`;
	const archive = (rows: string) =>
		zipOf({
			'activities.csv': `${header}\n${rows}`,
			'activities/1.fit.gz': 'this is not gzip',
			'activities/1.geojson': TRACK,
			'activities/2.geojson': TRACK,
		});
	const fresh = () => {
		const account = new Account();
		account.gear = ['Pegasus', 'Vaporfly'].map((name) => ({ id: name, kind: 'shoe', name, brand: null, model: null, retired_at: null }));
		return account;
	};
	const other = row('2', '1:15:20', 'Vaporfly,activities/2.geojson,1800,5.00,171.0,150.6');

	const lacking = fresh();
	lacking.shown = true;
	const out = await importStravaZip(await archive(row('1', '1:15:00', ',activities/1.fit.gz,1800,5.00,,') + other), lacking);
	assert.deepEqual([out.imported, out.skipped, out.failed], [1, 1, 0]);
	assert.deepEqual([out.filledMaps, out.shownMaps, out.filledHeartRate, out.filledShoes], [1, 1, 1, 1]);
	assert.equal(out.unreadableMaps.items.length, 0, 'it has a map by now');
	assert.deepEqual(lacking.given.map(([id, rate]) => [id, rate.avgBpm]), [['run-1', 151]]);
	assert.deepEqual(lacking.worn, [['run-1', 'Vaporfly']]);

	const whole = fresh();
	const own = row('1', '1:15:00', 'Pegasus,activities/1.geojson,1800,5.00,160.0,140.0');
	whole.attachTrack = async () => assert.fail('it came with its map');
	const kept = await importStravaZip(await archive(own + other), whole);
	assert.deepEqual([kept.imported, kept.skipped, kept.filledMaps, kept.shownMaps, kept.filledShoes], [1, 1, 0, 0, 0]);
	assert.deepEqual(whole.worn, [['run-1', 'Pegasus']]);

	const unread = fresh();
	const missing = row('2', '1:15:20', ',activities/1.fit.gz,1800,5.00,,');
	const none = await importStravaZip(await archive(row('1', '1:15:00', ',activities/1.fit.gz,1800,5.00,,') + missing), unread);
	assert.equal(none.unreadableMaps.items.length, 1, 'one run without a map is named once');
});

test('an imported run is never more open than the archive can say it was', async () => {
	const account = new Account();
	await importStravaZip(await zipOf({ 'activities.csv': csv([{ id: '1' }]) }), account);
	assert.equal(account.runs[0].input.isPublic, false);
	assert.equal(account.runs[0].input.followersOnly, false);
});

test('what is left out is counted by kind, apart from what is already here', async () => {
	const account = new Account();
	const out = await importStravaZip(
		await zipOf({
			'activities.csv': csv([
				{ id: '1' },
				{ id: '2', type: 'Ride' },
				{ id: '3', type: 'Virtual Ride' },
				{ id: '4', type: 'Swim' },
				{ id: '5', type: 'Hike', date: 'Apr 2, 2020, 1:15:00 PM' },
			]),
		}),
		account,
	);
	assert.deepEqual(out.leftOut, { ride: 2, swim: 1 });
	assert.equal(leftOutTotal(out), 3);
	assert.deepEqual([out.imported, out.skipped, out.total], [2, 0, 5]);
	assert.deepEqual([out.firstStart, out.lastStart], ['2019-03-10T01:15:00.000Z', '2020-04-02T13:15:00.000Z']);
});

test('a row that names a file the archive does not hold fails and is named', async () => {
	const account = new Account();
	const out = await importStravaZip(
		await zipOf({
			'activities.csv': csv([
				{ id: '1', name: 'Broken', file: 'activities/1.gpx' },
				{ id: '2', name: 'No date', date: 'sometime' },
				{ id: '3' },
			]),
		}),
		account,
	);
	assert.deepEqual([out.imported, out.failed], [1, 2]);
	assert.deepEqual(out.failures.items.map((f) => [f.name, f.reason]), [
		['Broken', 'unparseable'],
		['No date', 'unparseable'],
	]);
});

test('a track that cannot be unpacked still brings the run, and says its map cannot be read', async () => {
	const account = new Account();
	const file = await zipOf({
		'activities.csv': csv([{ id: '1', file: 'activities/1.fit.gz' }]),
		'activities/1.fit.gz': 'not gzip',
	});
	const out = await importStravaZip(file, account);
	assert.deepEqual([out.imported, out.failed, out.missingMaps.items.length], [1, 0, 0]);
	assert.deepEqual(out.unreadableMaps.items.map((f) => f.reason), ['unparseable']);

	const again = await importStravaZip(file, account);
	assert.deepEqual([again.skipped, again.filledMaps, again.missingMaps.items.length], [1, 0, 0]);
	assert.equal(again.unreadableMaps.items.length, 1, 'a second pass still says so');
});

test('a gzip track cut short is a run without a map, wherever the cut falls', async () => {
	const packed = gzipSync(TRACK);
	for (const kept of [10, Math.floor(packed.length / 2), packed.length - 4]) {
		const account = new Account();
		const out = await importStravaZip(
			await zipOf({
				'activities.csv': csv([{ id: '1', file: 'activities/1.fit.gz' }]),
				'activities/1.fit.gz': packed.subarray(0, kept),
			}),
			account,
		);
		assert.deepEqual([out.imported, out.failed, out.unreadableMaps.items.length], [1, 0, 1], `${kept} bytes`);
		assert.match(out.unreadableMaps.items[0].detail, /Corrupt gzip member/, `${kept} bytes`);
	}
});

test('a track file too large to open leaves its run without a map, named, and the rest import', async () => {
	const zip = await zipOf({
		'activities.csv': csv([
			{ id: '1', name: 'Big', file: 'activities/1.fit.gz' },
			{ id: '2', date: 'Mar 11, 2019, 1:15:00 AM' },
		]),
		'activities/1.fit.gz': gzipSync(TRACK),
	});
	const file = declaringSize(new Uint8Array(await zip.arrayBuffer()), 'activities/1.fit.gz', MAX_MEMBER_BYTES + 1);
	const out = await importStravaZip(new Blob([file]), new Account());
	assert.deepEqual([out.imported, out.failed], [2, 0]);
	assert.deepEqual(out.unreadableMaps.items.map((f) => [f.name, f.reason]), [['Big', 'too_large']]);
});

test('a row with no Activity ID fails alone, and the rest import', async () => {
	const account = new Account();
	const out = await importStravaZip(
		await zipOf({ 'activities.csv': csv([{ id: '', name: 'No id' }, { id: '2' }]) }),
		account,
	);
	assert.deepEqual([out.imported, out.failed], [1, 1]);
	assert.deepEqual(out.failures.items.map((f) => f.name), ['No id']);
	assert.deepEqual(account.runs.map((r) => r.input.external_id), ['strava:2']);
});

test('a file that is no export, an empty one and one missing columns are refused whole', async () => {
	const account = new Account();
	const refused = async (files: Record<string, string>) =>
		refusalOf(importStravaZip(await zipOf(files), account));
	assert.equal((await refused({ 'x.txt': 'x' }))?.reason, 'strava_zip_not_an_export');
	assert.equal((await refused({ 'activities.csv': `${HEADER}\n` }))?.reason, 'strava_zip_no_rows');
	assert.deepEqual(await refused({ 'activities.csv': 'Activity ID,Activity Date\n1,x\n' }), {
		reason: 'strava_zip_missing_columns',
		data: { columns: ['Activity Type', 'Filename', 'Moving Time', 'Distance'] },
	});
	assert.equal(account.runs.length, 0);
});

test('an account whose runs could not be read is not imported into', async () => {
	const account = new Account();
	account.existingRuns = async () => {
		throw new Error('reset');
	};
	await assert.rejects(importStravaZip(await zipOf({ 'activities.csv': csv([{ id: '1' }]) }), account));
	assert.equal(account.runs.length, 0);
});

test('signing out part-way stops the import', async () => {
	const account = new Account();
	account.onSave = () => {
		account.here = false;
	};
	const rows = [{ id: '1' }, { id: '2', date: 'Mar 12, 2019, 1:15:00 AM' }];
	const refusal = await refusalOf(importStravaZip(await zipOf({ 'activities.csv': csv(rows) }), account));
	assert.equal(refusal?.reason, 'not_signed_in');
	assert.equal(account.runs.length, 1);
});

// --- A whole archive, as Strava writes one (issue #1638) ---
//
// Invented data in the real column set. GPX and TCX members are read through
// DOMParser, which node does not have, so the tracks here are FIT and the
// other two formats stay with tests-e2e/settings/strava-archive-import.spec.ts.

const FULL_HEADER =
	'Activity ID,Activity Date,Activity Name,Activity Type,Activity Description,Elapsed Time,Distance,Max Heart Rate,Relative Effort,Commute,Activity Private Note,Activity Gear,Filename,Athlete Weight,Bike Weight,Elapsed Time,Moving Time,Distance,Max Speed,Average Speed,Elevation Gain,Elevation Loss,Elevation Low,Elevation High,Max Grade,Average Grade,Average Positive Grade,Average Negative Grade,Max Cadence,Average Cadence,Max Heart Rate,Average Heart Rate,Max Watts,Average Watts,Calories,Max Temperature,Average Temperature,Relative Effort,Total Work,Number of Runs,Uphill Time,Downhill Time,Other Time,Perceived Exertion,Type,Start Time,Weighted Average Power,Power Count,Prefer Perceived Exertion,Perceived Relative Effort,Commute,Total Weight Lifted,From Upload,Grade Adjusted Distance,Weather Observation Time,Weather Condition,Weather Temperature,Apparent Temperature,Dewpoint,Humidity,Weather Pressure,Wind Speed,Wind Gust,Wind Bearing,Precipitation Intensity,Sunrise Time,Sunset Time,Moon Phase,Bike,Gear,Precipitation Probability,Precipitation Type,Cloud Cover,Weather Visibility,UV Index,Weather Ozone,Jump Count,Total Grit,Average Flow,Flagged,Average Elapsed Speed,Dirt Distance,Newly Explored Distance,Newly Explored Dirt Distance,Activity Count,Total Steps,Carbon Saved,Pool Length,Training Load,Intensity,Average Grade Adjusted Pace,Timer Time,Total Cycles,Recovery,With Pet,Competition,Long Run,For a Cause,Media';

const FULL_WIDTH = FULL_HEADER.split(',').length;

/// The same columns under names in a language the reader has no names for.
const SPANISH_HEADER = [
	'ID de actividad,Fecha de la actividad,Nombre de la actividad,Tipo de actividad,Descripción de la actividad,Tiempo transcurrido,Distancia,Ritmo cardiaco máx.,Esfuerzo Relativo,Desplazamiento,Nota privada de la actividad,Equipamiento de la actividad,Nombre del archivo,Peso del deportista,Peso de la bicicleta,Tiempo transcurrido,Tiempo en movimiento,Distancia,Velocidad máx.,Velocidad promedio,Desnivel positivo,Desnivel negativo,Altura mínima,Altura máxima,Pendiente máx.,Pendiente promedio,Pendiente positiva promedio,Pendiente negativa promedio,Cadencia máx.,Cadencia promedio,Ritmo cardiaco máx.,Ritmo cardiaco promedio',
	...Array.from({ length: FULL_WIDTH - 33 }, (_, i) => `Columna ${i + 33}`),
	'Multimedia',
].join(',');

interface FullRow {
	id: string;
	date: string;
	name: string;
	type: string;
	description?: string;
	privateNote?: string;
	gear?: string;
	file?: string;
	elapsedS?: number;
	movingS?: number;
	metres?: number;
	/// The first block's distance, in the account's own unit and decimals.
	shown?: string;
	gainM?: number;
	cadence?: number;
	maxHr?: number;
	avgHr?: number;
	media?: string;
}

function fullCsv(rows: FullRow[], header = FULL_HEADER): string {
	const lines = rows.map((r) => {
		const cells = new Array<string>(FULL_WIDTH).fill('');
		const metres = r.metres ?? 5000;
		const moving = r.movingS ?? 1800;
		const elapsed = r.elapsedS ?? moving + 100;
		cells[0] = r.id;
		cells[1] = q(r.date);
		cells[2] = q(r.name);
		cells[3] = r.type;
		cells[4] = q(r.description ?? '');
		cells[5] = String(elapsed);
		cells[6] = q(r.shown ?? (metres / 1000).toFixed(2));
		cells[7] = r.maxHr === undefined ? '' : r.maxHr.toFixed(1);
		cells[9] = 'false';
		cells[10] = q(r.privateNote ?? '');
		cells[11] = q(r.gear ?? '');
		cells[12] = r.file ?? '';
		cells[15] = elapsed.toFixed(1);
		cells[16] = moving.toFixed(1);
		cells[17] = metres.toFixed(1);
		cells[20] = r.gainM === undefined ? '' : r.gainM.toFixed(1);
		cells[29] = r.cadence === undefined ? '' : r.cadence.toFixed(1);
		cells[30] = r.maxHr === undefined ? '' : r.maxHr.toFixed(1);
		cells[31] = r.avgHr === undefined ? '' : r.avgHr.toFixed(1);
		cells[FULL_WIDTH - 1] = q(r.media ?? '');
		return cells.join(',');
	});
	return ['\ufeff' + header, ...lines, ''].join('\r\n');
}

/// A FIT recorded outdoors: five positions a second apart with the watch's
/// own distance and heart rate, and a generic running session.
function gpsFit({ session: withSession = true, points = 5, stream = true, sessionM = 44 } = {}): Uint8Array {
	const chunks: Buffer[] = [];
	const t0 = 1000000000;
	const semicircles = (deg: number) => Math.round((deg * 2 ** 31) / 180);
	const fields = [[253, 4, 0x86], [0, 4, 0x85], [1, 4, 0x85], [5, 4, 0x86], [3, 1, 0x02]];
	const def = Buffer.alloc(6 + fields.length * 3);
	def[0] = 0x40;
	def.writeUInt16LE(20, 3);
	def[5] = fields.length;
	fields.forEach((f, i) => def.set(f, 6 + i * 3));
	chunks.push(def);
	for (let i = 0; i < points; i++) {
		const d = Buffer.alloc(18);
		d.writeUInt32LE(t0 + i, 1);
		d.writeInt32LE(semicircles(51.5 + i * 0.0001), 5);
		d.writeInt32LE(semicircles(-0.1278), 9);
		d.writeUInt32LE(stream ? i * 1100 : 0xffffffff, 13);
		d[17] = 140 + i;
		chunks.push(d);
	}
	if (!withSession) return fitFile(chunks);
	const sessionFields = [[2, 4, 0x86], [5, 1, 0x00], [6, 1, 0x00], [7, 4, 0x86], [9, 4, 0x86]];
	const sdef = Buffer.alloc(6 + sessionFields.length * 3);
	sdef[0] = 0x41;
	sdef.writeUInt16LE(18, 3);
	sdef[5] = sessionFields.length;
	sessionFields.forEach((f, i) => sdef.set(f, 6 + i * 3));
	chunks.push(sdef);
	const session = Buffer.alloc(15);
	session[0] = 1;
	session.writeUInt32LE(t0, 1);
	session[5] = 1;
	session.writeUInt32LE(4 * 1000, 7);
	session.writeUInt32LE(sessionM * 100, 11);
	chunks.push(session);
	return fitFile(chunks);
}

const RIDE_ID = '9000000005';

/// `memberPath` rewrites each member's name; the csv keeps naming its files
/// with `/`, as Strava wrote it.
async function englishArchive(memberPath = (path: string) => path): Promise<Blob> {
	const run = (n: number, extra: Partial<FullRow> = {}): FullRow => ({
		id: `90000000${String(n).padStart(2, '0')}`,
		date: `Mar ${n}, 2024, 6:30:00 AM`,
		name: `Activity ${n}`,
		type: 'Run',
		...extra,
	});
	const files: Record<string, string | Uint8Array> = {
		'activities.csv': fullCsv([
			run(1, {
				name: 'Morning Run',
				file: 'activities/9000000001.fit.gz',
				description: 'Felt strong, "negative" split.\nWindy on the way back',
				privateNote: 'left knee again',
				gear: 'Aurora Glide 4',
				elapsedS: 1900,
				movingS: 1800,
				metres: 5012.3,
				gainM: 42.4,
				cadence: 86,
				maxHr: 172,
				avgHr: 151.4,
				media: 'media/a1.jpg',
			}),
			run(2, { file: 'activities/9000000002.fit' }),
			run(3, { name: 'Treadmill', file: 'activities/9000000003.fit', metres: 4800 }),
			run(4, { name: 'Typed in by hand' }),
			run(5, { type: 'Ride', file: 'activities/9000000005.fit.gz', metres: 40000 }),
			run(6, { type: 'Virtual Ride' }),
			run(7, { type: 'Swim', metres: 1500 }),
			run(8, { type: 'Yoga', metres: 0 }),
			run(9, { type: 'Weight Training', metres: 0 }),
			run(10, { type: 'Workout', metres: 0 }),
			run(11, { type: 'Walk', metres: 3000 }),
			run(12, { type: 'Hike', metres: 12000 }),
			run(13, { name: 'Also on the watch', metres: 10000 }),
			run(14, { name: 'Synced before', file: 'activities/9000000014.fit' }),
			run(15, { name: 'File missing', file: 'activities/9000000015.gpx.gz' }),
			run(16, { name: 'File corrupt', file: 'activities/9000000016.fit' }),
			run(17, { name: 'Gzip corrupt', file: 'activities/9000000017.fit.gz' }),
			run(18, { name: 'No date', date: '' }),
			run(20, { name: 'Watch died', file: 'activities/9000000020.fit' }),
			run(19, { type: 'Virtual Run' }),
		]),
		'activities/9000000001.fit.gz': gzipSync(gpsFit()),
		'activities/9000000002.fit': gpsFit(),
		'activities/9000000003.fit': treadmillFit(),
		[`activities/${RIDE_ID}.fit.gz`]: gzipSync(gpsFit()),
		'activities/9000000014.fit': gpsFit(),
		'activities/9000000016.fit': 'this is not a FIT file',
		'activities/9000000017.fit.gz': 'this is not gzip',
		'activities/9000000020.fit': gpsFit({ session: false }),
		'media/a1.jpg': 'a',
	};
	return zipOf(Object.fromEntries(Object.entries(files).map(([path, data]) => [memberPath(path), data])));
}

function accountWithHistory(): Account {
	const account = new Account();
	account.gear = [
		{ id: 'shoe-1', kind: 'shoe', name: 'Glide 4', brand: 'Aurora', model: null, retired_at: null },
	];
	account.others = [
		{
			id: 'watch-1',
			source: 'garmin',
			started_at: '2024-03-13T06:30:40+00:00',
			distance_m: 10120,
			duration_s: 3600,
			stravaId: null,
			hasTrack: true,
			pendingPhotos: [],
		},
		{
			id: 'linked-1',
			source: 'strava',
			started_at: '2024-03-14T06:30:00+00:00',
			distance_m: 5000,
			duration_s: 1800,
			stravaId: '9000000014',
			hasTrack: false,
			pendingPhotos: [],
		},
	];
	return account;
}

test('a whole English archive: what is added, left out, already here and failed', async () => {
	const account = accountWithHistory();
	let filled = 0;
	account.attachTrack = async () => {
		filled++;
		return true;
	};
	const out = await importStravaZip(await englishArchive(), account);

	assert.deepEqual(
		{ total: out.total, imported: out.imported, skipped: out.skipped, failed: out.failed },
		{ total: 20, imported: 9, skipped: 2, failed: 3 },
	);
	assert.deepEqual(out.leftOut, { ride: 2, swim: 1, yoga: 1, gym: 2 });
	assert.deepEqual(
		out.failures.items.map((f) => [f.name, f.reason]),
		[
			['File missing', 'unparseable'],
			['File corrupt', 'unparseable'],
			['No date', 'unparseable'],
		],
	);
	assert.equal(out.missingMaps.items.length, 0);
	assert.deepEqual(
		out.unreadableMaps.items.map((f) => [f.name, f.reason]),
		[['Gzip corrupt', 'unparseable']],
	);
	assert.deepEqual([out.filledMaps, filled], [1, 1]);
	assert.deepEqual([out.firstStart, out.lastStart], ['2024-03-01T06:30:00.000Z', '2024-03-20T06:30:00.000Z']);

	const saved = Object.fromEntries(account.runs.map((r) => [r.input.metadata.strava_id as string, r]));
	assert.deepEqual(Object.keys(saved).sort(), [
		'9000000001', '9000000002', '9000000003', '9000000004', '9000000011', '9000000012',
		'9000000017', '9000000019', '9000000020',
	]);
	for (const { input } of account.runs) {
		assert.deepEqual([input.isPublic, input.followersOnly], [false, false], input.title ?? '');
	}
	assert.deepEqual(
		['9000000001', '9000000011', '9000000012'].map((id) => saved[id].input.activity_type),
		['run', 'walk', 'hike'],
	);
	assert.deepEqual(
		['9000000001', '9000000002', '9000000003', '9000000004', '9000000017', '9000000020'].map(
			(id) => saved[id].track,
		),
		[true, true, false, false, false, true],
	);
	assert.equal(saved['9000000003'].input.metadata.indoor, true);
	assert.equal(saved['9000000019'].input.metadata.indoor, true);
	assert.equal('indoor' in saved['9000000004'].input.metadata, false);
});

test('a FIT with no session keeps the points it has, as on the phone', async () => {
	const importFit = async (fit: Uint8Array) => {
		const account = new Account();
		const out = await importStravaZip(
			await zipOf({
				'activities.csv': csv([{ id: '1', file: 'activities/1.fit', metres: 4800 }]),
				'activities/1.fit': fit,
			}),
			account,
		);
		return { out, account };
	};

	const died = await importFit(gpsFit({ session: false }));
	assert.deepEqual(
		[died.out.imported, died.out.failed, died.out.unreadableMaps.items.length, died.out.missingMaps.items.length],
		[1, 0, 0, 0],
	);
	const whole = await importFit(gpsFit());
	const [input, withSession] = [died.account.runs[0].input, whole.account.runs[0].input];
	assert.deepEqual(input.track, withSession.track);
	assert.deepEqual(input.track!.map((p) => p.bpm), [140, 141, 142, 143, 144]);
	assert.deepEqual(input.track!.map((p) => p.distM), [0, 11, 22, 33, 44]);
	assert.equal(input.track![4].ts, '2021-09-08T01:46:44.000Z');
	assert.deepEqual(
		[input.started_at, input.distance_m, input.duration_s],
		[withSession.started_at, 4800, withSession.duration_s],
		'the summary is the csv row\'s',
	);
	assert.equal(input.hrSeries, undefined);
	assert.equal('indoor' in input.metadata, false);

	const two = await importFit(gpsFit({ session: false, points: 2 }));
	assert.deepEqual([two.out.imported, two.out.unreadableMaps.items.length], [1, 0], 'two points are a track');
	assert.deepEqual(two.account.runs[0].input.track!.map((p) => p.bpm), [140, 141]);

	for (const points of [0, 1]) {
		const { out, account } = await importFit(gpsFit({ session: false, points }));
		assert.deepEqual([out.imported, out.failed], [1, 0], `${points} points`);
		assert.match(out.unreadableMaps.items[0].detail, /Corrupt FIT file: no session/, `${points} points`);
		assert.equal(account.runs[0].input.track, undefined, `${points} points`);
	}

	const full = gpsFit();
	const cut = await importFit(full.subarray(0, full.length - 40));
	assert.deepEqual([cut.out.imported, cut.out.failed, cut.out.unreadableMaps.items.length], [0, 1, 0]);
	assert.match(cut.out.failures.items[0].detail, /Corrupt FIT file/);
});

test('a run imported before without a map gets its track from a FIT with no session on a second import', async () => {
	const account = new Account();
	account.others = [
		{
			id: 'earlier-1',
			source: 'strava',
			started_at: '2019-03-10T01:15:00+00:00',
			distance_m: 4800,
			duration_s: 1800,
			stravaId: '1',
			hasTrack: false,
			pendingPhotos: [],
		},
	];
	const attached: [string, (number | undefined)[]][] = [];
	account.attachTrack = async (id, { track }) => {
		attached.push([id, track.map((p) => p.bpm)]);
		return true;
	};
	const out = await importStravaZip(
		await zipOf({
			'activities.csv': csv([{ id: '1', file: 'activities/1.fit', metres: 4800 }]),
			'activities/1.fit': gpsFit({ session: false }),
		}),
		account,
	);
	assert.deepEqual(
		[out.imported, out.skipped, out.failed, out.filledMaps, out.unreadableMaps.items.length, out.missingMaps.items.length],
		[0, 1, 0, 1, 0, 0],
	);
	assert.deepEqual(attached, [['earlier-1', [140, 141, 142, 143, 144]]]);
});

test('a FIT with no session and no positions keeps its heart rate and is a map the archive cannot give', async () => {
	const account = new Account();
	const out = await importStravaZip(
		await zipOf({
			'activities.csv': csv([{ id: '1', file: 'activities/1.fit', metres: 4800 }]),
			'activities/1.fit': treadmillFit(1, { session: false }),
		}),
		account,
	);
	assert.deepEqual([out.imported, out.failed, out.unreadableMaps.items.length], [1, 0, 1]);
	const { input } = account.runs[0];
	assert.equal(input.track, undefined);
	assert.deepEqual(input.hrSeries!.map((s) => s.bpm), [140, 150, 160]);
});

test('an archive whose member names use backslashes imports what the same archive with slashes does', async () => {
	const withBackslashes = (path: string) => path.replaceAll('/', '\\');
	const summary = async (archive: Blob) => {
		const account = accountWithHistory();
		const filled: string[] = [];
		account.attachTrack = async (id) => {
			filled.push(id);
			return true;
		};
		const out = await importStravaZip(archive, account);
		return {
			counts: [out.total, out.imported, out.skipped, out.failed, out.filledMaps],
			leftOut: out.leftOut,
			failures: out.failures.items.map((f) => [f.name, f.reason]),
			unreadableMaps: out.unreadableMaps.items.map((f) => [f.name, f.reason]),
			missingMaps: out.missingMaps.items.map((f) => f.name),
			filled,
			runs: account.runs.map((r) => [r.input.metadata.strava_id, r.track, r.input.distance_m, r.photos]),
		};
	};
	const slashes = await summary(await englishArchive());
	assert.deepEqual(await summary(await englishArchive(withBackslashes)), slashes);
	assert.deepEqual(slashes.counts, [20, 9, 2, 3, 1]);

	const nested = await summary(await englishArchive((path) => withBackslashes(`export_1/${path}`)));
	assert.deepEqual(nested, slashes, 'one folder down, as a re-zipped export is');
});

test('a run keeps what its csv row says: times, climb, heart rate, cadence, notes, shoe, photo', async () => {
	const account = accountWithHistory();
	await importStravaZip(await englishArchive(), account);
	const run = account.runs[0];
	const { input } = run;
	assert.deepEqual(
		{
			title: input.title,
			started_at: input.started_at,
			duration_s: input.duration_s,
			distance_m: input.distance_m,
			elevation_m: input.elevation_m,
			external_id: input.external_id,
		},
		{
			title: 'Morning Run',
			started_at: '2024-03-01T06:30:00.000Z',
			duration_s: 1800,
			distance_m: 5012,
			elevation_m: 42,
			external_id: 'strava:9000000001',
		},
	);
	const { imported_at: _at, ...metadata } = input.metadata;
	assert.deepEqual(metadata, {
		strava_id: '9000000001',
		imported_from: 'strava',
		avg_bpm: 151,
		max_bpm: 172,
		cadence_spm: 172,
		strava_activity_type: 'Run',
		notes: 'Felt strong, "negative" split.\nWindy on the way back',
		import_pending_photos: ['media/a1.jpg'],
	});
	assert.equal(input.track?.length, 5);
	assert.deepEqual(account.worn, [['run-1', 'shoe-1']]);
	assert.deepEqual(run.photos, ['media/a1.jpg']);
	assert.equal(JSON.stringify(input).includes('left knee'), false, 'the private note is not kept');
});

test('the whole archive a second time adds nothing and reports the same rows', async () => {
	const account = accountWithHistory();
	const file = await englishArchive();
	const first = await importStravaZip(file, account);
	const second = await importStravaZip(file, account);
	assert.deepEqual(
		{ imported: second.imported, skipped: second.skipped, failed: second.failed },
		{ imported: 0, skipped: first.imported + first.skipped, failed: first.failed },
	);
	assert.deepEqual(second.leftOut, first.leftOut);
	assert.deepEqual(
		second.unreadableMaps.items.map((f) => f.name),
		first.unreadableMaps.items.map((f) => f.name),
	);
	assert.equal(account.runs.length, first.imported);
});

test('an account in a language read by position, in miles, with day-first dates', async () => {
	const account = new Account();
	const row = (id: string, date: string, type: string, extra: Partial<FullRow> = {}): FullRow => ({
		id,
		date,
		name: `Actividad ${id}`,
		type,
		shown: '3,11',
		metres: 5005,
		...extra,
	});
	const out = await importStravaZip(
		await zipOf({
			'activities.csv': fullCsv(
				[
					row('1', '10 mar 2024 6:30:00', 'Carrera', { gainM: 30, avgHr: 150, maxHr: 170, cadence: 85 }),
					row('2', '11/03/2024 06:30:00', 'Carrera de montaña'),
					row('3', '12.03.2024, 06:30:00', 'Caminata'),
					row('4', '13 mar 2024 6:30:00', 'Vuelta ciclística', { shown: '24,85', metres: 40000 }),
					row('5', '14 mar 2024 6:30:00', 'Natación'),
					row('6', '15 mar 2024 6:30:00', 'Yoga'),
				],
				SPANISH_HEADER,
			),
		}),
		account,
	);
	assert.deepEqual([out.imported, out.failed], [3, 0]);
	assert.deepEqual(out.leftOut, { ride: 1, swim: 1, yoga: 1 });
	assert.deepEqual(
		account.runs.map((r) => [r.input.started_at, r.input.activity_type, r.input.distance_m]),
		[
			['2024-03-10T06:30:00.000Z', 'run', 5005],
			['2024-03-11T06:30:00.000Z', 'run', 5005],
			['2024-03-12T06:30:00.000Z', 'walk', 5005],
		],
	);
	const { input } = account.runs[0];
	assert.deepEqual(
		[input.duration_s, input.elevation_m, input.metadata.avg_bpm, input.metadata.max_bpm, input.metadata.cadence_spm],
		[1800, 30, 150, 170, 170],
	);
});

test('a row with no distance takes the session total, else the length of the line, as on the phone (decisions § 3657)', async () => {
	for (const [fit, metres] of [
		[gpsFit({ stream: false, sessionM: 47 }), 47],
		[gpsFit({ stream: false, sessionM: 0 }), 44],
		[gpsFit({ stream: false, session: false }), 44],
	] as const) {
		const account = new Account();
		await importStravaZip(
			await zipOf({
				'activities.csv': csv([{ id: '1', file: 'activities/1.fit', metres: 0 }]),
				'activities/1.fit': fit,
			}),
			account,
		);
		assert.equal(account.runs[0].input.distance_m, metres);
	}
});

test('a row with no distance is compared by its file\'s (decisions § 3657)', async () => {
	const held = (over: Partial<ExistingRun>): ExistingRun => ({
		id: 'held', source: 'garmin', started_at: '2019-03-10T01:15:02+00:00', distance_m: 5000, duration_s: 1800,
		stravaId: null, hasTrack: true, hasAverageHeartRate: true, hasHeartRateSeries: true, pendingPhotos: [], ...over,
	});
	for (const [over, counts] of [
		[{}, [0, 1]],
		[{ source: 'strava' }, [0, 1]],
		[{ distance_m: 9000 }, [1, 0]],
	] as const) {
		const account = new Account();
		account.others = [held(over)];
		const out = await importStravaZip(
			await zipOf({
				'activities.csv': csv([{ id: '1', file: 'activities/1.fit', metres: 0 }]),
				'activities/1.fit': treadmillFit(),
			}),
			account,
		);
		assert.deepEqual([out.imported, out.skipped], counts, JSON.stringify(over));
	}
	const twice = new Account();
	const out = await importStravaZip(
		await zipOf({
			'activities.csv': csv([
				{ id: '1', file: 'activities/1.fit', metres: 0 },
				{ id: '2', date: 'Mar 10, 2019, 1:15:20 AM', metres: 5010 },
			]),
			'activities/1.fit': treadmillFit(),
		}),
		twice,
	);
	assert.deepEqual([out.imported, out.skipped], [1, 1]);
});

test('a run whose map looks lost is offered the archive\'s, with the figures it goes with (decisions § 3657)', async () => {
	const run: ExistingRun = {
		id: 'held', source: 'strava', started_at: '2019-03-10T01:15:00+00:00', distance_m: 5000, duration_s: 1800,
		stravaId: '1', hasTrack: true, hasAverageHeartRate: true, pendingPhotos: [],
	};
	const file = await zipOf({
		'activities.csv': csv([{ id: '1', file: 'activities/1.geojson' }]),
		'activities/1.geojson': TRACK,
	});
	for (const [mapMayBeLost, filled] of [[true, 1], [false, 0]] as const) {
		const account = new Account();
		account.others = [{ ...run, mapMayBeLost }];
		const offered: unknown[] = [];
		account.attachTrack = async (id, { recorded }) => {
			offered.push(id, recorded);
			return true;
		};
		const out = await importStravaZip(file, account);
		assert.equal(out.filledMaps, filled);
		assert.deepEqual(
			offered,
			filled ? ['held', { startedAt: '2019-03-10T01:15:00.000Z', distanceM: 5000, durationS: 1800, elapsedS: 2400, source: 'strava' }] : [],
		);
	}
});

test('a map found corrupt while heart rate is given is put back from the same file', async () => {
	const header = 'Activity ID,Activity Date,Activity Type,Filename,Moving Time,Distance,Average Heart Rate';
	const file = await zipOf({
		'activities.csv': `${header}\n1,"Mar 10, 2019, 1:15:00 AM",Run,activities/1.fit,1800,5.00,142.0\n`,
		'activities/1.fit': gpsFit(),
	});
	for (const online of [true, false]) {
		const account = new Account();
		account.others = [
			{
				id: 'held', source: 'strava', started_at: '2019-03-10T01:15:00+00:00', distance_m: 5000, duration_s: 1800,
				stravaId: '1', hasTrack: true, hasAverageHeartRate: false, pendingPhotos: [],
			},
		];
		const answers: boolean[] = [];
		account.attachTrack = async () => {
			if (!online) throw new Error('Failed to fetch');
			return true;
		};
		account.giveHeartRate = async (_id, _file, putBack) => {
			answers.push(await putBack());
			return true;
		};
		const out = await importStravaZip(file, account);
		assert.deepEqual(answers, [online]);
		assert.deepEqual(
			[out.filledMaps, out.missingMaps.items.length, out.filledHeartRate],
			online ? [1, 0, 1] : [0, 1, 1],
		);
	}
});

test('a run whose map was refused is named once, and not when another row gives it one', async () => {
	const held: ExistingRun = {
		id: 'held', source: 'strava', started_at: '2019-03-10T01:15:00+00:00', distance_m: 5000, duration_s: 1800,
		stravaId: '1', hasTrack: false, hasAverageHeartRate: true, pendingPhotos: [],
	};
	const file = await zipOf({
		'activities.csv': csv([
			{ id: '1', file: 'activities/1.geojson' },
			{ id: '2', file: 'activities/1.geojson', date: 'Mar 10, 2019, 1:15:20 AM' },
		]),
		'activities/1.geojson': TRACK,
	});
	for (const [answers, unfit, filled] of [
		[['unfit', 'unfit'], ['Run 1'], 0],
		[['unfit', true], [], 1],
		[[false, false], [], 0],
	] as const) {
		const account = new Account();
		account.others = [held];
		const left: (boolean | 'unfit')[] = [...answers];
		account.attachTrack = async () => left.shift()!;
		const out = await importStravaZip(file, account);
		assert.deepEqual([out.skipped, out.filledMaps, out.unfitMaps.items.map((f) => f.name)], [2, filled, unfit]);
		assert.deepEqual([out.missingMaps.items.length, out.unreadableMaps.items.length, left.length], [0, 0, 0]);
	}
});
