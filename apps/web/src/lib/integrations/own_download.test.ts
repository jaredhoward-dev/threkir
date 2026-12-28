// A zip this app wrote is recognised by its manifest, and both importers
// refuse it before reading a run.
// Invocation:
//   npx tsx --test src/lib/integrations/own_download.test.ts
//
// The recognition and the Strava importer run against real zips. The Garmin
// importer loads the supabase client and the auth store with its module, so
// its half is read as source.

import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { BlobWriter, TextReader, ZipWriter } from '@zip.js/zip.js';

import { openZip } from '../core/zip_archive';
import { stripComments } from '../core/strip_comments';
import { GPX_DOWNLOAD_FORMAT } from '../backup/backup_reader';
import { BACKUP_FORMAT } from '../backup/backup_writer';
import { OWN_DOWNLOAD_FORMATS, ownDownloadFormat } from './own_download';
import { ImportRefusedError } from './import_refusal';
import { importStravaZip, type StravaArchiveStore } from './strava-zip';

const GPX =
	'<gpx><trk><trkseg><trkpt lat="38.03" lon="-78.48"><time>2026-06-01T06:00:00Z</time></trkpt></trkseg></trk></gpx>';

async function zipOf(members: Record<string, string>): Promise<Uint8Array> {
	const zip = new ZipWriter(new BlobWriter());
	for (const [name, body] of Object.entries(members)) await zip.add(name, new TextReader(body));
	return new Uint8Array(await (await zip.close()).arrayBuffer());
}

async function formatOf(members: Record<string, string>): Promise<string | null> {
	return ownDownloadFormat(await openZip(await zipOf(members)));
}

/// Each place a manifest is written, and how its `format` is spelled there.
const BUILDERS: Array<{ file: string; patterns: RegExp[] }> = [
	{
		file: '../job_worker/internal/dataexport/server.go',
		patterns: [/"format":\s*"([^"]+)"/g, /\bBackupFormatName = "([^"]+)"/g],
	},
	{
		file: '../backend/supabase/functions/export-data/render.ts',
		patterns: [/\bformat: '([^']+)'/g],
	},
	{
		file: '../backend/supabase/functions/export-data/backup_spec.ts',
		patterns: [/\bBACKUP_FORMAT = '([^']+)'/g],
	},
	{
		file: '../mobile_android/lib/backup.dart',
		patterns: [/\bstatic const _format = '([^']+)'/g],
	},
];

test('the list is every format a builder writes into a manifest', () => {
	const written = new Set<string>([BACKUP_FORMAT]);
	for (const { file, patterns } of BUILDERS) {
		const source = readFileSync(resolve(file), 'utf-8');
		let found = 0;
		for (const pattern of patterns) {
			for (const m of source.matchAll(pattern)) {
				written.add(m[1]);
				found++;
			}
		}
		assert.ok(found > 0, `${file} no longer spells its manifest format this way: re-anchor`);
	}
	assert.deepEqual(
		[...written].sort(),
		[...OWN_DOWNLOAD_FORMATS].sort(),
		'a builder writes a manifest format the importers would not recognise as ours',
	);
});

for (const format of OWN_DOWNLOAD_FORMATS) {
	test(`a ${format} download is recognised`, async () => {
		const manifest = JSON.stringify({ format, version: 1, complete: true });
		assert.equal(
			await formatOf({ 'manifest.json': manifest, 'gpx/2026-06-01-run.gpx': GPX }),
			format,
		);
		assert.equal(
			await formatOf({ 'threkir-everything-2026-06-01/manifest.json': manifest, 'threkir-everything-2026-06-01/gpx/a.gpx': GPX }),
			format,
			'unpacked and zipped again, the manifest sits one folder down',
		);
	});
}

test('a Garmin export with no manifest is not ours', async () => {
	assert.equal(
		await formatOf({
			'DI_CONNECT/DI-Connect-Fitness/activity_1.gpx': GPX,
			'DI_CONNECT/DI-Connect-Fitness-Uploaded-Files/UploadedFiles_0-_Part1.zip': 'x',
		}),
		null,
	);
});

const RUN_ID = '0b6f1c1e-5a53-4a52-9d0b-3f1d7c9a2e11';

function gpxBy(creator: string, extra = ''): string {
	return `<?xml version="1.0" encoding="UTF-8"?>\n<gpx version="1.1" creator="${creator}" xmlns="http://www.topografix.com/GPX/1/1"${extra}>\n  <metadata><time>2026-06-01T06:00:00Z</time></metadata>\n  <trk><name>Morning Run</name><trkseg><trkpt lat="38.03" lon="-78.48"><time>2026-06-01T06:00:00Z</time></trkpt></trkseg></trk>\n</gpx>\n`;
}

/// What the export worker and the export Edge Function wrote until the
/// download gained its manifest: `runs.json` and a `runs/<run id>.gpx` per run,
/// each with `creator="Runonward"`.
test('a GPX-only download from before it had a manifest is recognised by its files', async () => {
	const members = { 'runs.json': '[]', [`runs/${RUN_ID}.gpx`]: gpxBy('Runonward') };
	assert.equal(await formatOf(members), GPX_DOWNLOAD_FORMAT);
	assert.equal(
		await formatOf(Object.fromEntries(Object.entries(members).map(([n, b]) => [`run-export/${n}`, b]))),
		GPX_DOWNLOAD_FORMAT,
		'unpacked and zipped again',
	);
	assert.equal(await formatOf({ [`runs/${RUN_ID}.gpx`]: gpxBy('Threkir') }), GPX_DOWNLOAD_FORMAT);
});

test('a Garmin export and a Strava export holding GPX files are still not ours', async () => {
	const garmin = gpxBy(
		'Garmin Connect',
		' xmlns:ns3="http://www.garmin.com/xmlschemas/TrackPointExtension/v1" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance"',
	);
	assert.equal(
		await formatOf({
			'DI_CONNECT/DI-Connect-Fitness/activity_9876543210.gpx': garmin,
			'DI_CONNECT/DI-Connect-Fitness-Uploaded-Files/UploadedFiles_0-_Part1.zip': 'x',
		}),
		null,
	);
	assert.equal(await formatOf({ 'activity_9876543210.gpx': garmin }), null);
	assert.equal(
		await formatOf({
			'activities.csv': 'Activity ID,Activity Date\n',
			'activities/12345678901.gpx': gpxBy('StravaGPX'),
			'activities/12345678902.gpx': gpxBy('Threkir'),
		}),
		null,
		'a file this app wrote and the runner uploaded to Strava does not make the export ours',
	);
	assert.equal(await formatOf({ [`runs/${RUN_ID}.gpx`]: garmin }), null);
});

test("another program's manifest.json is not ours", async () => {
	for (const manifest of [
		JSON.stringify({ manifest_version: 3, name: 'Something else' }),
		JSON.stringify({ format: 'garmin-connect-export', version: 1 }),
		JSON.stringify({ format: 7 }),
		JSON.stringify(['run-app-backup']),
		JSON.stringify('run-app-backup'),
		'null',
		'not json {',
		'',
	]) {
		assert.equal(
			await formatOf({ 'manifest.json': manifest, 'activity_1.gpx': GPX }),
			null,
			`taken for a Threkir download: ${manifest}`,
		);
	}
});

test('a manifest deeper than one folder is a member, not the archive saying what it is', async () => {
	assert.equal(
		await formatOf({
			'DI_CONNECT/notes/manifest.json': JSON.stringify({ format: BACKUP_FORMAT }),
			'DI_CONNECT/DI-Connect-Fitness/activity_1.gpx': GPX,
		}),
		null,
	);
});

function importer(file: string): string {
	return stripComments(readFileSync(resolve(`src/lib/integrations/${file}`), 'utf-8'));
}

test('the Garmin import refuses a Threkir download before it lists a member', () => {
	const s = importer('garmin-zip.ts');
	const opened = s.indexOf('const zip = await openZip(file);');
	const refused = s.indexOf("if ((await ownDownloadFormat(zip)) !== null) throw new ImportRefusedError('threkir_download');");
	const listed = s.indexOf('for (const path of zip.paths)');
	assert.ok(opened !== -1 && listed !== -1, 'the bundle path moved: re-anchor');
	assert.ok(refused > opened && refused < listed, 'members are listed before the refusal');
	assert.ok(refused < s.indexOf('async function importFitFile('), 'the refusal left the entry point');
});

/// An account that records every call the importer makes on it.
function account(): { store: StravaArchiveStore; calls: string[] } {
	const calls: string[] = [];
	const called = <T>(name: string, result: T) => async (): Promise<T> => {
		calls.push(name);
		return result;
	};
	return {
		calls,
		store: {
			signedIn: () => true,
			existingRuns: called('existingRuns', []),
			shoes: called('shoes', []),
			saveRun: called('saveRun', null),
			attachTrack: called('attachTrack', true),
			addPhoto: called('addPhoto', 'added' as const),
			setPendingPhotos: called('setPendingPhotos', undefined),
			knownRun: called('knownRun', null),
			setShoe: called('setShoe', undefined),
			giveShoe: called('giveShoe', false),
			giveHeartRate: called('giveHeartRate', false),
		},
	};
}

async function stravaRefusal(members: Record<string, string>): Promise<{ reason: string; calls: string[] }> {
	const { store, calls } = account();
	let thrown: unknown = null;
	await importStravaZip(new Blob([(await zipOf(members)) as BlobPart]), store).catch((err: unknown) => {
		thrown = err;
	});
	assert.ok(thrown instanceof ImportRefusedError, `not refused: ${String(thrown)}`);
	return { reason: (thrown as ImportRefusedError).reason, calls };
}

for (const format of OWN_DOWNLOAD_FORMATS) {
	test(`the Strava import refuses a ${format} download by name and saves nothing`, async () => {
		const manifest = JSON.stringify({ format, version: 1, complete: true });
		const layouts: Record<string, string>[] = [
			{ 'manifest.json': manifest, 'gpx/2026-06-01-run.gpx': GPX },
			{
				'threkir-everything-2026-06-01/manifest.json': manifest,
				'threkir-everything-2026-06-01/gpx/a.gpx': GPX,
			},
		];
		for (const members of layouts) {
			assert.deepEqual(await stravaRefusal(members), { reason: 'threkir_download', calls: [] });
		}
	});
}

test('the Strava import still calls any other zip with no activities.csv not an export', async () => {
	assert.deepEqual(
		await stravaRefusal({
			'manifest.json': JSON.stringify({ format: 'garmin-connect-export' }),
			'activity_1.gpx': GPX,
		}),
		{ reason: 'strava_zip_not_an_export', calls: [] },
	);
});
