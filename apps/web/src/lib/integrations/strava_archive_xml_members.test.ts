// GPX and TCX members of a Strava archive, read by the real importer:
//   npx tsx --test src/lib/integrations/strava_archive_xml_members.test.ts
//
// node has no DOMParser, so `installDomParser` supplies jsdom's. The browser's
// own is covered by tests-e2e/settings/strava-archive-import.spec.ts.

import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { gzipSync } from 'node:zlib';

import JSZip from 'jszip';

import { AppError } from '../core/app_error';
import { parseActivityFile, parseRouteFile } from './import';
import { importStravaZip, type ExistingRun, type StravaArchiveStore, type StravaRunInput } from './strava-zip';
import { RUN_ID_NAMESPACE } from './exported_run_id';
import { installDomParser } from './xml_test_dom';

installDomParser();

const HEADER =
	'Activity ID,Activity Date,Activity Name,Activity Type,Activity Description,Activity Gear,Filename,Elapsed Time,Distance,Elapsed Time,Moving Time,Distance,Elevation Gain,Media';

interface Row {
	id: string;
	file: string;
	/// Strava's own distance for the activity; omitted, the file's stands.
	metres?: number;
}

function csv(rows: Row[]): string {
	return [
		HEADER,
		...rows.map((r) =>
			[
				r.id,
				`"Mar ${9 + Number(r.id)}, 2019, 1:15:00 AM"`,
				`Run ${r.id}`,
				'Run',
				'',
				'',
				r.file,
				2400,
				r.metres === undefined ? '' : (r.metres / 1000).toFixed(2),
				2400,
				1800,
				r.metres ?? '',
				42,
				'',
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

class Account implements StravaArchiveStore {
	saved: StravaRunInput[] = [];
	signedIn = () => true;
	here: ExistingRun[] = [];
	attached: string[] = [];
	existingRuns = async () => this.here;
	shoes = async () => [];
	saveRun = async (input: StravaRunInput) => {
		this.saved.push(input);
		return { id: `run-${this.saved.length}`, trackUploaded: input.track !== undefined, heartRateDropped: false };
	};
	attachTrack = async (runId: string) => {
		this.attached.push(runId);
		return true;
	};
	addPhoto = async () => 'added' as const;
	knownRun: StravaArchiveStore['knownRun'] = async () => null;
	setPendingPhotos = async () => {};
	setShoe = async () => {};
	giveShoe = async () => false;
	giveHeartRate = async () => false;
	run = (id: string) => this.saved.find((r) => r.external_id === `strava:${id}`)!;
}

// Four points 0.001 degrees of latitude apart: three hops of 111.2 m.
const POINTS = [0, 1, 2, 3].map((i) => ({
	lat: (51.5 + i * 0.001).toFixed(3),
	lng: '-0.1278',
	ele: 10 + i,
	time: `2019-03-10T01:15:${String(i * 30).padStart(2, '0')}Z`,
	bpm: 140 + i,
}));

// As Strava writes a phone recording: GPX 1.1 with Garmin's heart-rate extension.
const GPX = `<?xml version="1.0" encoding="UTF-8"?>
<gpx creator="StravaGPX" version="1.1" xmlns="http://www.topografix.com/GPX/1/1" xmlns:gpxtpx="http://www.garmin.com/xmlschemas/TrackPointExtension/v1">
 <metadata><time>2019-03-10T01:15:00Z</time></metadata>
 <trk>
  <name>Morning Run</name>
  <type>9</type>
  <trkseg>
${POINTS.map(
	(p) => `   <trkpt lat="${p.lat}" lon="${p.lng}">
    <ele>${p.ele}</ele>
    <time>${p.time}</time>
    <extensions><gpxtpx:TrackPointExtension><gpxtpx:hr>${p.bpm}</gpxtpx:hr><gpxtpx:cad>85</gpxtpx:cad></gpxtpx:TrackPointExtension></extensions>
   </trkpt>`,
).join('\n')}
  </trkseg>
 </trk>
</gpx>
`;

// The watch's own cumulative distance at each point, starting before its first fix.
const DEVICE_M = [12, 112, 215, 320];

const tcxPoint = (i: number, position = true) => `     <Trackpoint>
      <Time>${POINTS[i].time}</Time>
${position ? `      <Position><LatitudeDegrees>${POINTS[i].lat}</LatitudeDegrees><LongitudeDegrees>${POINTS[i].lng}</LongitudeDegrees></Position>\n      <AltitudeMeters>${POINTS[i].ele}</AltitudeMeters>\n` : ''}      <DistanceMeters>${DEVICE_M[i]}</DistanceMeters>
      <HeartRateBpm><Value>${POINTS[i].bpm}</Value></HeartRateBpm>
      <Cadence>85</Cadence>
     </Trackpoint>`;

// As Strava writes one: ten spaces ahead of the declaration, two laps, and the
// device's `<Creator><Name>` after them.
const tcx = (position = true) => `          <?xml version="1.0" encoding="UTF-8"?>
<TrainingCenterDatabase xmlns="http://www.garmin.com/xmlschemas/TrainingCenterDatabase/v2">
 <Activities>
  <Activity Sport="Running">
   <Id>2019-03-10T01:15:00Z</Id>
   <Lap StartTime="2019-03-10T01:15:00Z">
    <TotalTimeSeconds>30</TotalTimeSeconds>
    <DistanceMeters>112</DistanceMeters>
    <Track>
${[0, 1].map((i) => tcxPoint(i, position)).join('\n')}
    </Track>
   </Lap>
   <Lap StartTime="2019-03-10T01:15:30Z">
    <TotalTimeSeconds>60</TotalTimeSeconds>
    <DistanceMeters>208</DistanceMeters>
    <Track>
${[2, 3].map((i) => tcxPoint(i, position)).join('\n')}
    </Track>
   </Lap>
   <Creator><Name>Forerunner 245</Name></Creator>
  </Activity>
 </Activities>
</TrainingCenterDatabase>
`;

const xyz = (track: StravaRunInput['track']) => track?.map((p) => [p.lat, p.lng, p.ele]);
const PLACES = [
	[51.5, -0.1278, 10],
	[51.501, -0.1278, 11],
	[51.502, -0.1278, 12],
	[51.503, -0.1278, 13],
];
const TIMES = POINTS.map((p) => p.time);
const BPM = [140, 141, 142, 143];

test('GPX and TCX members, plain and gzipped, import with their points, times and heart rate', async () => {
	const account = new Account();
	const out = await importStravaZip(
		await zipOf({
			'activities.csv': csv([
				{ id: '1', file: 'activities/1.gpx' },
				{ id: '2', file: 'activities/2.gpx.gz' },
				{ id: '3', file: 'activities/3.tcx' },
				{ id: '4', file: 'activities/4.tcx.gz' },
			]),
			'activities/1.gpx': GPX,
			'activities/2.gpx.gz': gzipSync(GPX),
			'activities/3.tcx': tcx(),
			'activities/4.tcx.gz': gzipSync(tcx()),
		}),
		account,
	);
	assert.deepEqual([out.imported, out.failed, out.unreadableMaps.items.length], [4, 0, 0]);

	for (const id of ['1', '2', '3', '4']) {
		const run = account.run(id);
		assert.deepEqual(xyz(run.track), PLACES, `run ${id} places`);
		assert.deepEqual(run.track!.map((p) => p.ts), TIMES, `run ${id} times`);
		assert.deepEqual(run.track!.map((p) => p.bpm), BPM, `run ${id} heart rate`);
		assert.equal(run.hrSeries, undefined, `run ${id}: heart rate rides on the track`);
	}

	// A GPX has no distance of its own: the hop-sum of its positions.
	for (const id of ['1', '2']) {
		assert.equal(account.run(id).distance_m, 334);
		assert.ok(account.run(id).track!.every((p) => p.distM === undefined));
	}
	// A TCX has the watch's: its last reading is the run, and each point
	// carries it counted from the first positioned one.
	for (const id of ['3', '4']) {
		assert.equal(account.run(id).distance_m, 320);
		assert.deepEqual(account.run(id).track!.map((p) => p.distM), [0, 100, 203, 308]);
	}
});

test("Strava's own distance for the activity stands over the file's", async () => {
	const account = new Account();
	await importStravaZip(
		await zipOf({
			'activities.csv': csv([
				{ id: '1', file: 'activities/1.gpx', metres: 350 },
				{ id: '2', file: 'activities/2.tcx.gz', metres: 350 },
			]),
			'activities/1.gpx': GPX,
			'activities/2.tcx.gz': gzipSync(tcx()),
		}),
		account,
	);
	assert.deepEqual(account.saved.map((r) => r.distance_m), [350, 350]);
	assert.deepEqual(account.saved.map((r) => r.track?.length), [4, 4]);
});

test('a TCX recorded without GPS is kept with its lap distance and its heart rate', async () => {
	const account = new Account();
	const out = await importStravaZip(
		await zipOf({
			'activities.csv': csv([{ id: '1', file: 'activities/1.tcx.gz' }]),
			'activities/1.tcx.gz': gzipSync(tcx(false)),
		}),
		account,
	);
	assert.deepEqual([out.imported, out.failed, out.unreadableMaps.items.length], [1, 0, 0]);
	const run = account.run('1');
	assert.equal(run.track, undefined);
	assert.equal(run.distance_m, 320);
	assert.deepEqual(
		run.hrSeries,
		POINTS.map((p) => ({ bpm: p.bpm, ts: p.time })),
	);
});

test('a treadmill TCX that caught one stray fix is still read from its laps', async () => {
	const account = new Account();
	const oneFix = tcx(false).replace(
		'<DistanceMeters>12</DistanceMeters>',
		'<Position><LatitudeDegrees>51.5</LatitudeDegrees><LongitudeDegrees>-0.1278</LongitudeDegrees></Position><DistanceMeters>12</DistanceMeters>',
	);
	assert.notEqual(oneFix, tcx(false));
	const out = await importStravaZip(
		await zipOf({
			'activities.csv': csv([{ id: '1', file: 'activities/1.tcx' }]),
			'activities/1.tcx': oneFix,
		}),
		account,
	);
	assert.deepEqual([out.imported, out.failed], [1, 0]);
	const run = account.run('1');
	assert.equal(run.track, undefined);
	assert.equal(run.distance_m, 320);
	assert.deepEqual(run.hrSeries?.map((h) => h.bpm), BPM);

	const read = await parseActivityFile(new File([oneFix], '1.tcx'));
	assert.equal(read.route, null);
	assert.deepEqual(read.indoor, {
		sport: 'Running',
		startedAt: '2019-03-10T01:15:00Z',
		durationS: 90,
		distanceM: 320,
	});
});

test('a GPX whose points carry no position is kept without a map, with its heart rate', async () => {
	const account = new Account();
	const out = await importStravaZip(
		await zipOf({
			'activities.csv': csv([{ id: '1', file: 'activities/1.gpx', metres: 5000 }]),
			'activities/1.gpx': GPX.replace(/ lat="[^"]*" lon="[^"]*"/g, ''),
		}),
		account,
	);
	assert.deepEqual([out.imported, out.failed], [1, 0]);
	assert.equal(account.run('1').track, undefined);
	assert.equal(account.run('1').distance_m, 5000);
	assert.deepEqual(
		account.run('1').hrSeries,
		POINTS.map((p) => ({ bpm: p.bpm, ts: p.time })),
	);
});

test('a member that is not readable XML fails its own activity and no other', async () => {
	const account = new Account();
	const cut = GPX.slice(0, GPX.indexOf('<trkpt', GPX.indexOf('<trkpt') + 1) + 20);
	const out = await importStravaZip(
		await zipOf({
			'activities.csv': csv([
				{ id: '1', file: 'activities/1.gpx', metres: 5000 },
				{ id: '2', file: 'activities/2.tcx', metres: 5000 },
				{ id: '3', file: 'activities/3.gpx.gz', metres: 5000 },
				{ id: '4', file: 'activities/4.gpx', metres: 5000 },
			]),
			'activities/1.gpx': cut,
			'activities/2.tcx': 'not xml at all',
			'activities/3.gpx.gz': gzipSync(cut),
			'activities/4.gpx': GPX,
		}),
		account,
	);
	assert.deepEqual([out.imported, out.failed], [1, 3]);
	assert.deepEqual(account.saved.map((r) => r.external_id), ['strava:4']);
	assert.deepEqual(
		out.failures.items.map((f) => [f.name, f.reason, f.detail]),
		[
			['Run 1', 'unparseable', 'Malformed GPX file'],
			['Run 2', 'unparseable', 'Malformed TCX file'],
			['Run 3', 'unparseable', 'Malformed GPX file'],
		],
	);
});

test('a gzipped member that cannot be unpacked keeps its run, without a map', async () => {
	const account = new Account();
	const out = await importStravaZip(
		await zipOf({
			'activities.csv': csv([{ id: '1', file: 'activities/1.gpx.gz', metres: 5000 }]),
			'activities/1.gpx.gz': gzipSync(GPX).subarray(0, 40),
		}),
		account,
	);
	assert.deepEqual([out.imported, out.failed], [1, 0]);
	assert.equal(account.run('1').track, undefined);
	assert.deepEqual(out.unreadableMaps.items.map((f) => f.name), ['Run 1']);
});

test('a GPX or TCX read as an activity file is the same recording a route import reads', async () => {
	for (const [name, body] of [
		['run.gpx', GPX],
		['run.tcx', tcx()],
	] as const) {
		const activity = await parseActivityFile(new File([body], name));
		const [route] = await parseRouteFile(new File([body], name));
		assert.deepEqual(activity.route, route);
		assert.equal(route.waypoints.length, 4);
		assert.equal(route.distance_m, 333.58);
	}
	const [gpx] = await parseRouteFile(new File([GPX], 'run.gpx'));
	assert.equal(gpx.name, 'Morning Run');
	assert.equal(gpx.distance_stream, null);
	const [fromTcx] = await parseRouteFile(new File([tcx()], 'run.tcx'));
	assert.equal(fromTcx.name, 'Imported Route', "the watch's name is not the run's");
	assert.deepEqual(fromTcx.distance_stream, DEVICE_M);
});

/// What Chromium's parser returns for a file cut off part-way: every element
/// it had read, and a `<parsererror>` ahead of them. jsdom, like Firefox,
/// returns the error alone.
async function withChromiumParser(run: () => Promise<void>): Promise<void> {
	const real = globalThis.DOMParser;
	globalThis.DOMParser = class extends real {
		parseFromString(text: string, type: DOMParserSupportedType): Document {
			const doc = super.parseFromString(text, type);
			if (!doc.querySelector('parsererror')) return doc;
			const whole = super.parseFromString(text.includes('<gpx') ? GPX : tcx().trimStart(), type);
			whole.documentElement.prepend(whole.createElement('parsererror'));
			return whole;
		}
	};
	try {
		await run();
	} finally {
		globalThis.DOMParser = real;
	}
}

test('a GPX or TCX cut off part-way is refused in words, whichever browser reads it', async () => {
	const cutOff = async () => {
		for (const [name, body] of [
			['run.gpx', GPX.slice(0, GPX.lastIndexOf('<trkpt') + 20)],
			['run.tcx', tcx().slice(0, tcx().lastIndexOf('<Trackpoint') + 20)],
		] as const) {
			for (const read of [parseRouteFile, parseActivityFile]) {
				await assert.rejects(read(new File([body], name)), (err: unknown) => {
					assert.ok(err instanceof AppError, `${name} ${read.name}: ${err}`);
					assert.equal(err.key, 'importRoute.fileDamaged');
					assert.equal(err.message, `Malformed ${name.slice(4).toUpperCase()} file`);
					return true;
				});
			}
		}
	};
	await cutOff();
	await withChromiumParser(cutOff);
});

interface FaultyXml {
	label: string;
	format: 'gpx' | 'tcx' | 'kml';
	xml: string;
	/// The one route's name, or null for a file that must be refused.
	name: string | null;
}

/// Shared with the phone's parser: packages/gpx_parser/test/faulty_xml_test.dart.
const FAULTY: FaultyXml[] = JSON.parse(
	readFileSync(
		new URL('../../../../../packages/gpx_parser/test/fixtures/faulty_xml.json', import.meta.url),
		'utf8',
	),
);

for (const c of FAULTY) {
	test(`faulty XML reads as it does on the phone (${c.label})`, async () => {
		const files = [new File([c.xml], `run.${c.format}`)];
		if (c.format === 'kml') files.push(new File([await zipOf({ 'doc.kml': c.xml })], 'run.kmz'));
		for (const file of files) {
			if (c.name === null) {
				await assert.rejects(parseRouteFile(file), (err: unknown) => {
					assert.ok(err instanceof AppError, `${file.name}: ${err}`);
					assert.equal(err.key, 'importRoute.fileDamaged');
					return true;
				});
				continue;
			}
			const [route, ...rest] = await parseRouteFile(file);
			assert.equal(rest.length, 0);
			assert.equal(route.name, c.name);
			assert.deepEqual(route.waypoints.map((p) => p.lat), [51.5, 51.501, 51.502]);
			assert.deepEqual(
				route.waypoints.map((p) => p.bpm),
				c.format === 'kml' ? [undefined, undefined, undefined] : [140, 141, 142],
			);
		}
	});
}

test('a KML Chromium read only the start of is refused, not imported as a short route', async () => {
	const whole = FAULTY.find((c) => c.format === 'kml' && c.name === 'Loop')!.xml.replace(/\0/g, '');
	const placemark = whole.slice(whole.indexOf('<Placemark>'), whole.indexOf('</Document>'));
	const two = whole.replace('</Document>', `${placemark}</Document>`);
	const real = globalThis.DOMParser;
	globalThis.DOMParser = class extends real {
		parseFromString(text: string, type: DOMParserSupportedType): Document {
			const doc = super.parseFromString(text, type);
			if (!doc.querySelector('parsererror')) return doc;
			const start = super.parseFromString(whole, type);
			start.documentElement.prepend(start.createElement('parsererror'));
			return start;
		}
	};
	try {
		for (const cut of [
			two.slice(0, two.lastIndexOf('51.502')),
			two.replace('</Document></kml>', ''),
			two.replace(/<name>Loop(?=<\/name>(?![\s\S]*<name>))/, '<name>a < b'),
		]) {
			assert.notEqual(cut, two);
			for (const file of [
				new File([cut], 'route.kml'),
				new File([await zipOf({ 'doc.kml': cut })], 'route.kmz'),
			]) {
				await assert.rejects(
					parseRouteFile(file),
					(err: unknown) => err instanceof AppError && err.key === 'importRoute.fileDamaged',
					file.name,
				);
			}
		}
		assert.equal((await parseRouteFile(new File([two], 'route.kml'))).length, 2);
	} finally {
		globalThis.DOMParser = real;
	}
});

test('a file the parser reads is given to it once, as written', async () => {
	const real = globalThis.DOMParser;
	const given: string[] = [];
	globalThis.DOMParser = class extends real {
		parseFromString(text: string, type: DOMParserSupportedType): Document {
			given.push(text);
			return super.parseFromString(text, type);
		}
	};
	try {
		await parseRouteFile(new File([GPX], 'run.gpx'));
		await parseRouteFile(new File([tcx().trimStart()], 'run.tcx'));
	} finally {
		globalThis.DOMParser = real;
	}
	assert.deepEqual(given, [GPX, tcx().trimStart()]);
});

test('a whole GPX with a fault nothing repairs is still read where the browser reads all of it', async () => {
	// A name with two colons is a namespace error Chromium reads past.
	const whole = GPX.replace('<trkseg>', '<trkseg><a:b:c/>');
	assert.notEqual(whole, GPX);
	// Two DOCTYPEs: a text `repairXml` hands back as it was, trailing words and all.
	const untouched = whole.replace('<gpx', '<!DOCTYPE gpx><!DOCTYPE gpx><gpx');
	const points = GPX.match(/<trkpt/g)?.length;
	await withChromiumParser(async () => {
		const [route] = await parseRouteFile(new File([whole], 'run.gpx'));
		assert.equal(route.waypoints.length, points);
		const commented = `${whole.replace('<trkpt', '<!-- <trkpt lat="1" lon="1"/> --><trkpt')}\n<!-- exported -->`;
		assert.equal((await parseRouteFile(new File([commented], 'run.gpx')))[0].waypoints.length, points);
		const quoted = whole.replace('<trkpt', '<![CDATA[<trkpt </gpx>]]><trkpt');
		assert.equal((await parseRouteFile(new File([quoted], 'run.gpx')))[0].waypoints.length, points);
		for (const end of ['<!-- </gpx> -->', '</gpx> left over', '</gpx><!-- a --> left over <!-- b -->']) {
			await assert.rejects(
				parseRouteFile(new File([untouched.replace(/<\/gpx>\s*$/, end)], 'run.gpx')),
				(err: unknown) => err instanceof AppError && err.key === 'importRoute.fileDamaged',
				end,
			);
		}
		await assert.rejects(
			parseRouteFile(new File([whole.replace('<trkpt', '<trkpt lat="1" lon="1"/><trkpt')], 'run.gpx')),
			(err: unknown) => err instanceof AppError && err.key === 'importRoute.fileDamaged',
			'a point the parser never reached is damage, closing tag or not',
		);
	});
});

test('a file with a DOCTYPE is read past text left over after its root, and expands nothing', async () => {
	const doctype = '<!DOCTYPE gpx SYSTEM "http://example.invalid/gpx.dtd" [<!ENTITY a "aaaa"><!ENTITY b "&a;&a;"><!ENTITY x SYSTEM "file:///etc/passwd">]>';
	const kml = `<?xml version="1.0"?><!DOCTYPE kml><kml><Placemark><name>K</name><LineString><coordinates>1,2 3,4</coordinates></LineString></Placemark></kml>\nleft & over`;
	const gpx = GPX.replace('<gpx', `${doctype}\n<gpx`).replace(/<trk>\s*<name>[^<]*/, '<trk><name>&b; &x;') + '\nleft over\0';
	const run = tcx().trimStart().replace('<TrainingCenterDatabase', '<!DOCTYPE t>\n<TrainingCenterDatabase') + 'left over';
	const [route] = await parseRouteFile(new File([gpx], 'run.gpx'));
	assert.equal(route.name, '&b; &x;');
	assert.equal(route.waypoints.length, GPX.match(/<trkpt/g)?.length);
	assert.equal((await parseRouteFile(new File([run], 'run.tcx')))[0].waypoints.length, tcx().match(/<Position>/g)?.length);
	assert.equal((await parseRouteFile(new File([kml], 'route.kml')))[0].name, 'K');
	await assert.rejects(
		parseRouteFile(new File([gpx.slice(0, gpx.lastIndexOf('<trkpt') + 20)], 'run.gpx')),
		(err: unknown) => err instanceof AppError && err.key === 'importRoute.fileDamaged',
		'cut off part-way is still damage',
	);
});

test('a run already here whose file the archive cannot give is not told to choose it again', async () => {
	const account = new Account();
	const existing = (id: string): ExistingRun => ({
		id: `run-${id}`,
		source: 'strava',
		started_at: '2019-03-10T01:15:00+00:00',
		distance_m: 5000,
		duration_s: 1800,
		stravaId: id,
		hasTrack: false,
		pendingPhotos: [],
	});
	account.here = ['1', '2', '3'].map(existing);
	const out = await importStravaZip(
		await zipOf({
			'activities.csv': csv([
				{ id: '1', file: 'activities/1.gpx' },
				{ id: '2', file: 'activities/gone.gpx' },
				{ id: '3', file: 'activities/3.gpx' },
			]),
			'activities/1.gpx': GPX.slice(0, GPX.lastIndexOf('<trkpt')),
			'activities/3.gpx': GPX,
		}),
		account,
	);
	assert.deepEqual([out.skipped, out.filledMaps, out.failed], [3, 1, 0]);
	assert.deepEqual(account.attached, ['run-3']);
	assert.deepEqual(out.unreadableMaps.items.map((f) => f.name), ['Run 1', 'Run 2']);
	assert.equal(out.missingMaps.items.length, 0);
});

test('a file this app wrote, back from Strava, is the run it names: here, deleted, or new', async () => {
	const id = '0b6f2d3e-6c1a-4f7e-9a51-2f9b0d2c7e11';
	const named = GPX.replace('<trkseg>', `<extensions><threkir:run xmlns:threkir="${RUN_ID_NAMESPACE}">${id}</threkir:run></extensions><trkseg>`);
	for (const [answer, expected] of [
		[{ alreadyHere: id }, [0, 1, 0]],
		['trashed', [0, 0, 1]],
		[null, [1, 0, 0]],
	] as const) {
		const account = new Account();
		account.here = [
			{ id, source: 'app', started_at: '2020-01-01T00:00:00Z', distance_m: 1, duration_s: 1, stravaId: null, hasTrack: false, pendingPhotos: [] },
		];
		const asked: Array<Parameters<StravaArchiveStore['knownRun']>[0]> = [];
		account.knownRun = async (run) => {
			asked.push(run);
			return answer;
		};
		const out = await importStravaZip(await zipOf({ 'activities.csv': csv([{ id: '1', file: 'activities/1.gpx' }]), 'activities/1.gpx': named }), account);
		assert.deepEqual([out.imported, out.skipped, out.trashed], expected);
		assert.deepEqual([asked.length, asked[0].exportedRunId, account.saved.length], [1, id, expected[0]]);
		assert.deepEqual([account.attached, out.filledMaps], expected[1] === 1 ? [[id], 1] : [[], 0], 'the run it names is given the map it lacks');
		assert.ok(Date.parse(asked[0].startedAt) > 0 && asked[0].distancesM[0] > 0);
		assert.ok(asked[0].durationS > 0, 'how long it lasted, to tell it from a deleted lap before it');
	}
	const account = new Account();
	account.knownRun = async () => {
		throw new Error('timeout');
	};
	const out = await importStravaZip(await zipOf({ 'activities.csv': csv([{ id: '1', file: 'activities/1.gpx' }]), 'activities/1.gpx': named }), account);
	assert.deepEqual([out.failed, account.saved.length], [1, 0], 'not known is not added');
});

const half = (from: number, name = 'Morning') =>
	`<trk><name>${name}</name><type>running</type><trkseg>${[0, 1, 2]
		.map((i) => `<trkpt lat="${(47.37 + (from + i) * 0.0005).toFixed(4)}" lon="8.54"><time>2019-03-10T01:${15 + from + i}:00Z</time></trkpt>`)
		.join('')}</trkseg></trk>`;
const gpxOf = (...tracks: string[]) =>
	`<?xml version="1.0"?><gpx xmlns="http://www.topografix.com/GPX/1/1">${tracks.join('')}</gpx>`;

test('a GPX that starts a new track after a pause gives its run the whole line', async () => {
	const account = new Account();
	const out = await importStravaZip(
		await zipOf({
			'activities.csv': csv([{ id: '1', file: 'activities/1.gpx', metres: 278 }]),
			'activities/1.gpx': gpxOf(half(0), half(3)),
		}),
		account,
	);
	assert.deepEqual([out.imported, account.saved.length], [1, 1], 'the row says there is one run');
	assert.equal(account.run('1').track?.length, 6);
});

test('a run already here is offered the whole of a file whose tracks are joined, and its first track (decisions § 3764)', async () => {
	const held: ExistingRun = {
		id: 'held', source: 'strava', started_at: '2019-03-10T01:15:00+00:00', distance_m: 278, duration_s: 1800,
		stravaId: '1', hasTrack: true, hasAverageHeartRate: true, pendingPhotos: [],
	};
	for (const [what, gpx, over, offered] of [
		['joined', gpxOf(half(0), half(3)), {}, [[6, 3]]],
		['one track', gpxOf(half(0)), {}, []],
		['two recordings', gpxOf(half(0), half(3, 'Evening')), {}, []],
		['brought over the Strava link', gpxOf(half(0), half(3)), { linked: true }, []],
		['recorded here', gpxOf(half(0), half(3)), { source: 'app', stravaId: null }, []],
	] as const) {
		const files = {
			'activities/1.gpx': gpx,
			'activities/1.gpx.gz': new Uint8Array(gzipSync(gpx)),
		};
		for (const [file, body] of Object.entries(files)) {
			for (const fails of [false, true]) {
				const account = new Account();
				account.here = [{ ...held, ...over }];
				const given: (number | undefined)[][] = [];
				const attachTrack: StravaArchiveStore['attachTrack'] = async (_id, { track, firstTrack }) => {
					given.push([track.length, firstTrack?.length]);
					if (fails) throw new Error('Failed to fetch');
					return true;
				};
				Object.assign(account, { attachTrack });
				const out = await importStravaZip(
					await zipOf({ 'activities.csv': csv([{ id: '1', file, metres: 278 }]), [file]: body }),
					account,
				);
				assert.deepEqual(given, offered, `${what}, ${file}`);
				assert.deepEqual(
					[out.skipped, out.filledMaps, out.missingMaps.items.length, out.unreadableMaps.items.length],
					[1, fails ? 0 : offered.length, 0, 0],
					what,
				);
			}
		}
	}

	const account = new Account();
	account.here = [held];
	Object.assign(account, { attachTrack: async () => 'shared' });
	const kept = await importStravaZip(
		await zipOf({
			'activities.csv': csv([{ id: '1', file: 'activities/1.gpx', metres: 278 }]),
			'activities/1.gpx': gpxOf(half(0), half(3)),
		}),
		account,
	);
	assert.deepEqual([kept.filledMaps, kept.unfitMaps.items.length, kept.sharedMaps.items.length], [0, 0, 1], 'counted, and kept');
});
