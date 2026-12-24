// The Strava archive import end to end against an account held in memory:
//   npx tsx --test src/lib/integrations/strava_archive_import.test.ts
//
// Tracks are GeoJSON members: node has no DOMParser, so GPX and TCX are
// covered in a browser by tests-e2e/settings/strava-archive-import.spec.ts.

import { test } from 'node:test';
import assert from 'node:assert/strict';

import JSZip from 'jszip';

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
				2400,
				((r.metres ?? 5000) / 1000).toFixed(2),
				2400,
				1800,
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
	online = true;
	here = true;
	failPhoto = (_path: string) => false;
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
				external_id: r.input.external_id,
				track_url: r.track ? 'x' : null,
				metadata: { ...r.input.metadata, import_pending_photos: r.pending },
			}),
		),
	];
	shoes = async () => this.gear;
	saveRun = async (input: StravaRunInput) => {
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
			trackError: input.track && !trackUploaded ? 'Failed to fetch' : undefined,
			heartRateDropped: false,
		};
	};
	attachTrack = async (runId: string) => {
		if (!this.online) throw new Error('Failed to fetch');
		this.run(runId).track = true;
	};
	addPhoto = async (runId: string, path: string) => {
		if (!this.online || this.failPhoto(path)) throw new Error('Failed to fetch');
		this.run(runId).photos.push(path);
	};
	setPendingPhotos = async (runId: string, paths: readonly string[]) => {
		this.run(runId).pending = [...paths];
	};
	setShoe = async (runId: string, shoeId: string) => {
		this.worn.push([runId, shoeId]);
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

test('two Strava activities close together are two activities', async () => {
	const account = new Account();
	const rows = [{ id: '1' }, { id: '2', date: 'Mar 10, 2019, 1:16:00 AM' }];
	const file = await zipOf({ 'activities.csv': csv(rows) });
	assert.equal((await importStravaZip(file, account)).imported, 2);
	const again = await importStravaZip(file, account);
	assert.deepEqual([again.imported, again.skipped], [0, 2]);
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
function treadmillFit(subSport = 1): Uint8Array {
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
	define(1, 18, [[2, 4, 0x86], [5, 1, 0x00], [6, 1, 0x00], [7, 4, 0x86], [9, 4, 0x86]]);
	const session = Buffer.alloc(15);
	session[0] = 1;
	session.writeUInt32LE(t0, 1);
	session[5] = 1;
	session[6] = subSport;
	session.writeUInt32LE(1800 * 1000, 7);
	session.writeUInt32LE(5000 * 100, 11);
	chunks.push(session);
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

test('a track that cannot be unpacked still brings the run, and says its map is missing', async () => {
	const account = new Account();
	const out = await importStravaZip(
		await zipOf({
			'activities.csv': csv([{ id: '1', file: 'activities/1.fit.gz' }]),
			'activities/1.fit.gz': 'not gzip',
		}),
		account,
	);
	assert.deepEqual([out.imported, out.failed, out.missingMaps.items.length], [1, 0, 1]);
	assert.equal(out.missingMaps.items[0].reason, 'unparseable');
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
