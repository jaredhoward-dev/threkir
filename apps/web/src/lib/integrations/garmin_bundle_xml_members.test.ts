// GPX and TCX members of a Garmin bundle, and a zip the export worker built,
// through the real `importGarminBundle`:
//   npx tsx --test src/lib/integrations/garmin_bundle_xml_members.test.ts
//
// node has no DOMParser, so `installDomParser` supplies jsdom's. `garmin-zip.ts`
// loads the browser client, the auth store and `data.ts` with its module, so
// those three are replaced as they are resolved: the account's existing runs
// are served by a stand-in client and `saveRun` records what it was handed.
// Everything between the zip and that call is the shipped code.

import { registerHooks } from 'node:module';
import { beforeEach, test } from 'node:test';
import assert from 'node:assert/strict';

import JSZip from 'jszip';

import type { TrackPoint } from '../types';
import { MAX_MEMBER_BYTES } from '../core/unpack_limit';
import { declaringSize } from './zip_test_sizes';
import { compositeKey } from './garmin_dedupe';
import { ImportRefusedError } from './import_refusal';
import { installDomParser } from './xml_test_dom';

installDomParser();

type SavedRun = Parameters<typeof import('../core/data').saveRun>[0];

interface ExistingRun {
	id: string;
	user_id: string;
	source: string;
	started_at: string;
	distance_m: number;
	duration_s?: number;
	track_url?: string;
	metadata: Record<string, unknown> | null;
}

const UID = 'user-1';

const account = {
	user: { id: UID } as { id: string } | null,
	existing: [] as ExistingRun[],
	saved: [] as SavedRun[],
	trashed: [] as Record<string, unknown>[],
};

beforeEach(() => {
	account.user = { id: UID };
	account.existing = [];
	account.saved = [];
	account.trashed = [];
});

/// The two reads the importer makes of `runs`: equality filters, then one page.
/// A second page is asked for with `.or(cursor)` and has nothing in it.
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
		then<T>(resolve: (page: { data: ExistingRun[]; error: null }) => T) {
			const rows = account.existing.filter((r) =>
				filters.every(([c, v]) => (r as unknown as Record<string, unknown>)[c] === v),
			);
			return Promise.resolve({ data: paged ? [] : rows, error: null }).then(resolve);
		},
	};
	return q;
}

(globalThis as Record<string, unknown>).__garminBundle = {
	supabase: { from: () => runsQuery(), rpc: async () => ({ data: account.trashed, error: null }) },
	auth: {
		get user() {
			return account.user;
		},
	},
	saveRun: async (input: SavedRun) => {
		account.saved.push(input);
		return { id: `run-${account.saved.length}`, trackUploaded: (input.track?.length ?? 0) >= 2, heartRateDropped: false };
	},
};

const STUB = 'stub:garmin-bundle';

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
				const seam = globalThis.__garminBundle;
				export const supabase = seam.supabase;
				export const auth = seam.auth;
				export const saveRun = (input) => seam.saveRun(input);
				export const attachRunTrack = async () => {
					throw new Error('no run here was imported without its map');
				};
				export const fillRunHeartRate = async () => false;
				export const fetchStoredMapIds = async () => null;
				export const browser = false;
			`,
		};
	},
});

const { importGarminBundle } = await import('./garmin-zip.ts');

async function zipBytes(files: Record<string, string | Uint8Array>): Promise<Uint8Array> {
	const zip = new JSZip();
	for (const [path, body] of Object.entries(files)) zip.file(path, body);
	return zip.generateAsync({ type: 'uint8array' });
}

async function bundle(files: Record<string, string | Uint8Array>, name = 'garmin-export.zip'): Promise<File> {
	return new File([(await zipBytes(files)) as BlobPart], name);
}

const UPLOADS = 'DI_CONNECT/DI-Connect-Uploaded-Files';

// Four invented points 0.001 degrees of latitude apart: three hops of 111.2 m,
// thirty seconds each.
const fixes = (day: string) =>
	[0, 1, 2, 3].map((i) => ({
		lat: (12.34 + i * 0.001).toFixed(3),
		lng: '45.67',
		ele: 20 + i,
		time: `${day}T06:3${Math.floor(i / 2)}:${i % 2 === 0 ? '00' : '30'}.000Z`,
		bpm: 140 + i,
	}));

const PLACES = [
	[12.34, 45.67, 20],
	[12.341, 45.67, 21],
	[12.342, 45.67, 22],
	[12.343, 45.67, 23],
];
const BPM = [140, 141, 142, 143];
const times = (day: string) => fixes(day).map((p) => p.time);

// As Garmin Connect's "Export to GPX" writes one: its creator, the schema
// location, the heart rate under the `ns3` prefix beside temperature and cadence.
const garminGpx = (day: string, type = 'running') => `<?xml version="1.0" encoding="UTF-8"?>
<gpx creator="Garmin Connect" version="1.1"
  xsi:schemaLocation="http://www.topografix.com/GPX/1/1 http://www.topografix.com/GPX/11.xsd"
  xmlns:ns3="http://www.garmin.com/xmlschemas/TrackPointExtension/v1"
  xmlns="http://www.topografix.com/GPX/1/1"
  xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" xmlns:ns2="http://www.garmin.com/xmlschemas/GpxExtensions/v3">
  <metadata>
    <link href="connect.garmin.com">
      <text>Garmin Connect</text>
    </link>
    <time>${day}T06:30:00.000Z</time>
  </metadata>
  <trk>
    <name>Harbour Running</name>
    <type>${type}</type>
    <trkseg>
${fixes(day)
	.map(
		(p) => `      <trkpt lat="${p.lat}" lon="${p.lng}">
        <ele>${p.ele}</ele>
        <time>${p.time}</time>
        <extensions>
          <ns3:TrackPointExtension>
            <ns3:atemp>18.0</ns3:atemp>
            <ns3:hr>${p.bpm}</ns3:hr>
            <ns3:cad>84</ns3:cad>
          </ns3:TrackPointExtension>
        </extensions>
      </trkpt>`,
	)
	.join('\n')}
    </trkseg>
  </trk>
</gpx>
`;

// The watch's own cumulative distance at each point, starting before its first fix.
const DEVICE_M = [12, 112, 215, 320];

const trackpoint = (day: string, i: number, position: boolean) => {
	const p = fixes(day)[i];
	return `          <Trackpoint>
            <Time>${p.time}</Time>
${
	position
		? `            <Position>
              <LatitudeDegrees>${p.lat}</LatitudeDegrees>
              <LongitudeDegrees>${p.lng}</LongitudeDegrees>
            </Position>
            <AltitudeMeters>${p.ele}</AltitudeMeters>
`
		: ''
}            <DistanceMeters>${DEVICE_M[i]}.0</DistanceMeters>
            <HeartRateBpm>
              <Value>${p.bpm}</Value>
            </HeartRateBpm>
            <Extensions>
              <ns3:TPX>
                <ns3:Speed>3.5</ns3:Speed>
                <ns3:RunCadence>85</ns3:RunCadence>
              </ns3:TPX>
            </Extensions>
          </Trackpoint>`;
};

const lap = (day: string, points: number[], seconds: number, metres: number, position: boolean) => `      <Lap StartTime="${fixes(day)[points[0]].time}">
        <TotalTimeSeconds>${seconds}.0</TotalTimeSeconds>
        <DistanceMeters>${metres}.0</DistanceMeters>
        <MaximumSpeed>3.9</MaximumSpeed>
        <Calories>9</Calories>
        <AverageHeartRateBpm>
          <Value>141</Value>
        </AverageHeartRateBpm>
        <MaximumHeartRateBpm>
          <Value>143</Value>
        </MaximumHeartRateBpm>
        <Intensity>Active</Intensity>
        <TriggerMethod>Manual</TriggerMethod>
        <Track>
${points.map((i) => trackpoint(day, i, position)).join('\n')}
        </Track>
        <Extensions>
          <ns3:LX>
            <ns3:AvgSpeed>3.5</ns3:AvgSpeed>
            <ns3:AvgRunCadence>85</ns3:AvgRunCadence>
            <ns3:MaxRunCadence>88</ns3:MaxRunCadence>
          </ns3:LX>
        </Extensions>
      </Lap>`;

// As Garmin Connect's "Export to TCX" writes one: two laps with their totals
// and heart rate, the `ns3` activity extension, the device and the author.
const garminTcx = (day: string, { position = true, sport = 'Running' } = {}) => `<?xml version="1.0" encoding="UTF-8"?>
<TrainingCenterDatabase
  xsi:schemaLocation="http://www.garmin.com/xmlschemas/TrainingCenterDatabase/v2 http://www.garmin.com/xmlschemas/TrainingCenterDatabasev2.xsd"
  xmlns:ns5="http://www.garmin.com/xmlschemas/ActivityGoals/v1"
  xmlns:ns3="http://www.garmin.com/xmlschemas/ActivityExtension/v2"
  xmlns:ns2="http://www.garmin.com/xmlschemas/UserProfile/v2"
  xmlns="http://www.garmin.com/xmlschemas/TrainingCenterDatabase/v2"
  xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" xmlns:ns4="http://www.garmin.com/xmlschemas/ProfileExtension/v1">
  <Activities>
    <Activity Sport="${sport}">
      <Id>${day}T06:30:00.000Z</Id>
${lap(day, [0, 1], 30, 112, position)}
${lap(day, [2, 3], 60, 208, position)}
      <Creator xsi:type="Device_t">
        <Name>Forerunner 255</Name>
        <UnitId>3900000001</UnitId>
        <ProductID>3992</ProductID>
        <Version>
          <VersionMajor>21</VersionMajor>
          <VersionMinor>19</VersionMinor>
          <BuildMajor>0</BuildMajor>
          <BuildMinor>0</BuildMinor>
        </Version>
      </Creator>
    </Activity>
  </Activities>
  <Author xsi:type="Application_t">
    <Name>Connect Api</Name>
    <Build>
      <Version>
        <VersionMajor>24</VersionMajor>
        <VersionMinor>9</VersionMinor>
        <BuildMajor>0</BuildMajor>
        <BuildMinor>0</BuildMinor>
      </Version>
    </Build>
    <LangID>en</LangID>
    <PartNumber>006-D2449-00</PartNumber>
  </Author>
</TrainingCenterDatabase>
`;

/// `saveRun` takes the points as it stores them; the device distance rides along.
const distM = (run: SavedRun) => (run.track as TrackPoint[]).map((p) => p.distM);
const xyz = (run: SavedRun) => run.track?.map((p) => [p.lat, p.lng, p.ele]);
const counts = (p: { total: number; imported: number; skipped: number; failed: number }) => [
	p.total,
	p.imported,
	p.skipped,
	p.failed,
];

test('a GPX and a TCX member become two private Garmin runs with their points, times and heart rate', async () => {
	const out = await importGarminBundle(
		await bundle({
			[`${UPLOADS}/harbour.gpx`]: garminGpx('2024-05-04'),
			[`${UPLOADS}/track-session.tcx`]: garminTcx('2024-05-06'),
			'DI_CONNECT/DI-Connect-Fitness/summarizedActivities.json': '[]',
		}),
	);
	assert.deepEqual(counts(out), [2, 2, 0, 0]);
	assert.equal(out.currentName, null);
	assert.equal(account.saved.length, 2);

	const [gpx, tcx] = account.saved;
	for (const [run, day, file] of [
		[gpx, '2024-05-04', 'harbour.gpx'],
		[tcx, '2024-05-06', 'track-session.tcx'],
	] as const) {
		assert.equal(run.started_at, `${day}T06:30:00.000Z`, file);
		assert.equal(run.duration_s, 90, file);
		assert.equal(run.source, 'garmin', file);
		assert.equal(run.activity_type, 'run', file);
		assert.deepEqual([run.isPublic, run.followersOnly], [false, false], file);
		assert.deepEqual(xyz(run), PLACES, file);
		assert.deepEqual(run.track!.map((p) => p.ts), times(day), file);
		assert.deepEqual(run.track!.map((p) => p.bpm), BPM, file);
		assert.equal(run.hrSeries, undefined, `${file}: heart rate rides on the track`);
		assert.equal(run.external_id, undefined, `${file}: no FIT file id to key on`);
		assert.equal(run.metadata?.imported_from, 'garmin', file);
		assert.equal(run.metadata?.source_file, file);
		assert.equal(run.metadata?.indoor, undefined, file);
		assert.deepEqual(run.embedded_bests, {}, `${file}: 334 m holds no 5 km`);
	}

	// A GPX has no distance of its own: the hop-sum of its positions.
	assert.equal(gpx.distance_m, 334);
	assert.ok(Math.abs(gpx.distance_m - 3 * 111.19) < 1);
	assert.deepEqual(distM(gpx), [undefined, undefined, undefined, undefined]);
	assert.equal(gpx.title, 'Harbour Running');
	assert.equal(gpx.elevation_m, tcx.elevation_m);

	// A TCX has the watch's: its last reading is the run, and each point
	// carries it counted from the first.
	assert.equal(tcx.distance_m, 320);
	assert.deepEqual(distM(tcx), [0, 100, 203, 308]);
	assert.equal(tcx.title, null, 'a TCX activity has no name');
});

test('the import reports each member as it goes', async () => {
	const seen: Array<[string | null, number]> = [];
	await importGarminBundle(
		await bundle({
			[`${UPLOADS}/harbour.gpx`]: garminGpx('2024-05-04'),
			[`${UPLOADS}/track-session.tcx`]: garminTcx('2024-05-06'),
		}),
		(p) => seen.push([p.currentName, p.imported]),
	);
	assert.deepEqual(seen, [
		[null, 0],
		['harbour.gpx', 0],
		['harbour.gpx', 1],
		['track-session.tcx', 1],
		['track-session.tcx', 2],
		[null, 2],
	]);
});

test('a GPX or TCX wrapped in a zip of its own is read out of it', async () => {
	const out = await importGarminBundle(
		await bundle({
			[`${UPLOADS}/1001.zip`]: await zipBytes({ '1001.tcx': garminTcx('2024-05-06') }),
			[`${UPLOADS}/1002.zip`]: await zipBytes({ 'notes.txt': 'shoes', 'nested/1002.gpx': garminGpx('2024-05-04') }),
		}),
	);
	assert.deepEqual(counts(out), [2, 2, 0, 0]);
	assert.deepEqual(
		account.saved.map((r) => [r.started_at, r.distance_m, r.track?.length, r.metadata?.source_file]),
		[
			['2024-05-06T06:30:00.000Z', 320, 4, '1001.tcx'],
			['2024-05-04T06:30:00.000Z', 334, 4, '1002.gpx'],
		],
	);
});

test('every activity in a wrapper zip is imported, and each is counted', async () => {
	const seen: Array<[string | null, number, number]> = [];
	const out = await importGarminBundle(
		await bundle({
			[`${UPLOADS}/UploadedFiles_0-_Part1.zip`]: await zipBytes({
				'notes.txt': 'shoes',
				'a.gpx': garminGpx('2024-05-04'),
				'cut-off.tcx': garminTcx('2024-05-05').slice(0, 900),
				'b.tcx': garminTcx('2024-05-06'),
				'a (1).gpx': garminGpx('2024-05-04'),
				'c.gpx': garminGpx('2024-05-08'),
			}),
			[`${UPLOADS}/loose.gpx`]: garminGpx('2024-05-10'),
		}),
		(p) => seen.push([p.currentName, p.imported + p.skipped + p.failed, p.total]),
	);
	assert.deepEqual(counts(out), [6, 4, 1, 1]);
	assert.deepEqual(
		account.saved.map((r) => r.metadata?.source_file),
		['a.gpx', 'b.tcx', 'c.gpx', 'loose.gpx'],
	);
	assert.deepEqual(
		out.failures.items.map((f) => [f.name, f.detail]),
		[['UploadedFiles_0-_Part1.zip/cut-off.tcx', 'Malformed TCX file']],
	);
	assert.ok(seen.every(([, done, total]) => done <= total));
	assert.deepEqual(seen.at(-1), [null, 6, 6]);
});

test('a wrapper with nothing to import fails once, by its own name, and the next is still read', async () => {
	const out = await importGarminBundle(
		await bundle({
			[`${UPLOADS}/empty.zip`]: await zipBytes({ 'notes.txt': 'shoes', '__MACOSX/._a.gpx': 'x' }),
			[`${UPLOADS}/broken.zip`]: 'not a zip',
			[`${UPLOADS}/good.zip`]: await zipBytes({ 'a.gpx': garminGpx('2024-05-04'), '__MACOSX/._a.gpx': 'x' }),
		}),
	);
	assert.deepEqual(counts(out), [3, 1, 0, 2]);
	assert.deepEqual(out.failures.items.map((f) => f.name), ['empty.zip', 'broken.zip']);
	assert.equal(out.failures.items[0].detail, 'Archive member contains no FIT file');
});

test('a zip two levels down is not opened, and is counted as failed', async () => {
	const out = await importGarminBundle(
		await bundle({
			[`${UPLOADS}/outer.zip`]: await zipBytes({
				'deep.zip': await zipBytes({ 'hidden.gpx': garminGpx('2024-05-04') }),
				'a.gpx': garminGpx('2024-05-06'),
			}),
		}),
	);
	assert.deepEqual(counts(out), [2, 1, 0, 1]);
	assert.deepEqual(account.saved.map((r) => r.metadata?.source_file), ['a.gpx']);
	assert.deepEqual(out.failures.items.map((f) => [f.name, f.reason]), [['outer.zip/deep.zip', 'unparseable']]);
});

test('a ride is saved as a ride, with a line or without one', async () => {
	const out = await importGarminBundle(
		await bundle({
			[`${UPLOADS}/ride.gpx`]: garminGpx('2024-05-04', 'cycling'),
			[`${UPLOADS}/ride.tcx`]: garminTcx('2024-05-06', { sport: 'Biking' }),
			[`${UPLOADS}/trainer.tcx`]: garminTcx('2024-05-08', { sport: 'Biking', position: false }),
		}),
	);
	assert.deepEqual(counts(out), [3, 3, 0, 0]);
	assert.deepEqual(
		account.saved.map((r) => [r.metadata?.source_file, r.activity_type, r.metadata?.indoor]),
		[
			['ride.gpx', 'cycle', undefined],
			['ride.tcx', 'cycle', undefined],
			['trainer.tcx', 'cycle', true],
		],
	);
});

test('a sport the app does not record is counted as one, and one that says nothing stays a run', async () => {
	const out = await importGarminBundle(
		await bundle({
			[`${UPLOADS}/walk.gpx`]: garminGpx('2024-05-01', 'walking'),
			[`${UPLOADS}/hike.gpx`]: garminGpx('2024-05-02', 'hiking'),
			[`${UPLOADS}/swim.gpx`]: garminGpx('2024-05-03', 'open_water_swimming'),
			[`${UPLOADS}/no-fix-row.gpx`]: garminGpx('2024-05-04', 'rowing_v2').replace(/ lat="[^"]*" lon="[^"]*"/g, ''),
			[`${UPLOADS}/other.tcx`]: garminTcx('2024-05-05', { sport: 'Other' }),
			[`${UPLOADS}/typeless.gpx`]: garminGpx('2024-05-06').replace('<type>running</type>', ''),
			[`${UPLOADS}/words.gpx`]: garminGpx('2024-05-07', 'Tuesday session'),
		}),
	);
	assert.deepEqual(counts(out), [7, 5, 0, 0]);
	assert.deepEqual([out.otherSports, out.noActivity], [2, 0], 'neither is already here');
	assert.deepEqual(
		account.saved.map((r) => [r.metadata?.source_file, r.activity_type]),
		[
			['walk.gpx', 'walk'],
			['hike.gpx', 'hike'],
			['other.tcx', 'run'],
			['typeless.gpx', 'run'],
			['words.gpx', 'run'],
		],
	);
});

test('a file with no name gives the activity no title, and a name it does carry is kept', async () => {
	const unnamed = garminGpx('2024-05-04').replace('<name>Harbour Running</name>', '');
	await importGarminBundle(
		await bundle({
			[`${UPLOADS}/unnamed.gpx`]: unnamed,
			[`${UPLOADS}/file-name.gpx`]: unnamed
				.replaceAll('2024-05-04', '2024-05-05')
				.replace('<metadata>', '<metadata><name>Harbour files</name>'),
			[`${UPLOADS}/notes.tcx`]: garminTcx('2024-05-06').replace('</Lap>\n      <Creator', '</Lap>\n      <Notes>Tempo</Notes>\n      <Creator'),
		}),
	);
	assert.deepEqual(
		account.saved.map((r) => [r.metadata?.source_file, r.title]),
		[
			['unnamed.gpx', null],
			['file-name.gpx', 'Harbour files'],
			['notes.tcx', 'Tempo'],
		],
	);
});

test('a treadmill TCX with no positions is a run from its laps, with its heart rate beside it', async () => {
	const out = await importGarminBundle(
		await bundle({ [`${UPLOADS}/treadmill.tcx`]: garminTcx('2024-05-06', { position: false }) }),
	);
	assert.deepEqual(counts(out), [1, 1, 0, 0]);
	const [run] = account.saved;
	assert.equal(run.track, undefined);
	assert.equal(run.started_at, '2024-05-06T06:30:00.000Z');
	assert.equal(run.distance_m, 320, 'the two laps: 112 + 208');
	assert.equal(run.duration_s, 90, 'the two laps: 30 + 60');
	assert.equal(run.activity_type, 'run');
	assert.equal(run.source, 'garmin');
	assert.equal(run.metadata?.indoor, true);
	assert.deepEqual([run.isPublic, run.followersOnly], [false, false]);
	assert.deepEqual(
		run.hrSeries,
		fixes('2024-05-06').map((p) => ({ bpm: p.bpm, ts: p.time })),
	);
});

test('a lone fix is no activity, and a file with no position and no laps fails by name', async () => {
	const day = '2024-05-04';
	const whole = garminGpx(day);
	const oneFix = whole.slice(0, whole.indexOf('</trkpt>') + 8) + whole.slice(whole.indexOf('\n    </trkseg>'));
	assert.equal(oneFix.match(/<trkpt/g)?.length, 1);
	const out = await importGarminBundle(
		await bundle({
			[`${UPLOADS}/one-fix.gpx`]: oneFix,
			[`${UPLOADS}/no-fix.gpx`]: garminGpx(day).replace(/ lat="[^"]*" lon="[^"]*"/g, ''),
			[`${UPLOADS}/cut-off.tcx`]: garminTcx(day).slice(0, 900),
			[`${UPLOADS}/good.gpx`]: garminGpx('2024-05-09'),
		}),
	);
	assert.deepEqual(counts(out), [4, 1, 0, 2]);
	assert.deepEqual([out.otherSports, out.noActivity], [0, 1]);
	assert.deepEqual(account.saved.map((r) => r.metadata?.source_file), ['good.gpx']);
	assert.deepEqual(
		out.failures.items.map((f) => [f.name, f.detail]),
		[
			['no-fix.gpx', 'File contains no track points'],
			['cut-off.tcx', 'Malformed TCX file'],
		],
	);
});

// Several recordings in one file, each cut out of a file of its own.
const trksOf = (...files: string[]) => {
	const trk = (f: string) => f.slice(f.indexOf('<trk>'), f.indexOf('</trk>') + 6);
	return files[0].replace(/<trk>[\s\S]*<\/trk>/, files.map(trk).join('\n'));
};
const activitiesOf = (...files: string[]) => {
	const activity = (f: string) => f.slice(f.indexOf('<Activity '), f.indexOf('</Activity>') + 11);
	return files[0].replace(/<Activity [\s\S]*<\/Activity>/, files.map(activity).join('\n'));
};
const saves = () => account.saved.map((r) => [r.started_at, r.distance_m, r.track?.length]);
const stored = (runs: SavedRun[]): ExistingRun[] =>
	runs.map((r, i) => ({
		id: `run-${i}`,
		user_id: UID,
		source: 'garmin',
		started_at: r.started_at,
		distance_m: r.distance_m,
		duration_s: r.duration_s,
		track_url: 'x',
		metadata: r.metadata ?? null,
	}));

test('every track of a GPX and every activity of a TCX is a run of its own, and again is none', async () => {
	const files = {
		[`${UPLOADS}/three.gpx`]: trksOf(
			garminGpx('2024-05-04'),
			garminGpx('2024-05-05', 'swimming'),
			garminGpx('2024-05-06', 'cycling'),
		),
		[`${UPLOADS}/two.tcx`]: activitiesOf(garminTcx('2024-05-08'), garminTcx('2024-05-09', { position: false })),
	};
	const out = await importGarminBundle(await bundle(files));
	assert.deepEqual([...counts(out), out.otherSports], [5, 4, 0, 0, 1]);
	assert.deepEqual(saves(), [
		['2024-05-04T06:30:00.000Z', 334, 4],
		['2024-05-06T06:30:00.000Z', 334, 4],
		['2024-05-08T06:30:00.000Z', 320, 4],
		['2024-05-09T06:30:00.000Z', 320, undefined],
	]);
	assert.deepEqual(account.saved.map((r) => r.activity_type), ['run', 'cycle', 'run', 'run']);

	account.existing = stored(account.saved);
	account.saved = [];
	const again = await importGarminBundle(await bundle(files));
	assert.deepEqual([...counts(again), again.otherSports], [5, 0, 4, 0, 1]);

	// An account that imported the file when only its first activity was read.
	account.existing = [account.existing[0], account.existing[2]];
	assert.deepEqual(counts(await importGarminBundle(await bundle(files))), [5, 2, 2, 0]);
	assert.deepEqual(saves().map(([at]) => at), ['2024-05-06T06:30:00.000Z', '2024-05-09T06:30:00.000Z']);
});

test('an activity of a file that cannot be read is named by its place, and the others are imported', async () => {
	const untimed = garminGpx('2024-05-05').replace(/<time>[^<]*<\/time>/g, '');
	const out = await importGarminBundle(
		await bundle({ [`${UPLOADS}/three.gpx`]: trksOf(garminGpx('2024-05-04'), untimed, garminGpx('2024-05-06')) }),
	);
	assert.deepEqual(counts(out), [3, 2, 0, 1]);
	assert.deepEqual(out.failures.items.map((f) => [f.name, f.detail]), [['three.gpx #2', 'not a valid activity: no start time']]);
});

// The four points as two tracks: the second starts 111 m and 30 s after the first ends.
const paused = (between = '</trkseg></trk><trk><name>Harbour Running</name><type>running</type><trkseg>') => {
	const whole = garminGpx('2024-05-04').replace('lat="12.342"', 'lat="12.3415"');
	const second = whole.indexOf('<trkpt lat="12.3415"');
	return whole.slice(0, second) + between + whole.slice(second);
};

test('two tracks that are one recording cut by a pause are one run', async () => {
	const files = { [`${UPLOADS}/paused.gpx`]: paused() };
	assert.deepEqual(counts(await importGarminBundle(await bundle(files))), [1, 1, 0, 0]);
	assert.deepEqual(saves(), [['2024-05-04T06:30:00.000Z', 334, 4]]);
	assert.equal(account.saved[0].duration_s, 90);

	account.existing = stored(account.saved);
	account.saved = [];
	assert.deepEqual(counts(await importGarminBundle(await bundle(files))), [1, 0, 1, 0]);
});

test('a file too large to open fails by name, loose or in a wrapped zip, and the rest import', async () => {
	const big = (files: Record<string, string | Uint8Array>, path: string) =>
		zipBytes(files).then((b) => declaringSize(b, path, MAX_MEMBER_BYTES + 1));
	const inner = await big({ 'a.gpx': garminGpx('2024-05-04'), 'b.gpx': garminGpx('2024-05-05') }, 'a.gpx');
	const whole = await big({ 'c.tcx': garminTcx('2024-05-06'), 'd.gpx': garminGpx('2024-05-07'), 'part1.zip': inner }, 'c.tcx');
	const out = await importGarminBundle(new File([whole], 'garmin-export.zip'));
	assert.deepEqual(counts(out), [4, 2, 0, 2]);
	assert.deepEqual(
		out.failures.items.map((f) => [f.name, f.reason]),
		[
			['c.tcx', 'too_large'],
			['part1.zip/a.gpx', 'too_large'],
		],
	);
});

test('two tracks whose names differ are two runs, however close', async () => {
	const files = { [`${UPLOADS}/laps.gpx`]: paused('</trkseg></trk><trk><name>Cool down</name><type>running</type><trkseg>') };
	assert.deepEqual(counts(await importGarminBundle(await bundle(files))), [2, 2, 0, 0]);
});

test('a recording whose first track is already here gets the rest beside it, once', async () => {
	const files = { [`${UPLOADS}/paused.gpx`]: paused() };
	account.existing = [
		{
			id: 'run-old',
			user_id: UID,
			source: 'garmin',
			started_at: '2024-05-04T06:30:00+00:00',
			distance_m: 111,
			duration_s: 30,
			track_url: 'x',
			metadata: null,
		},
	];
	assert.deepEqual(counts(await importGarminBundle(await bundle(files))), [2, 1, 1, 0]);
	assert.deepEqual(saves(), [['2024-05-04T06:31:00.000Z', 167, 2]]);

	account.existing.push({ ...stored(account.saved)[0], id: 'run-rest' });
	account.saved = [];
	assert.deepEqual(counts(await importGarminBundle(await bundle(files))), [2, 0, 2, 0]);
	assert.deepEqual(account.saved, []);
});

// 450 points and, 80 s and 22 m on, 20 more: 9,985 m, then 423 m, 10,408 m in all.
const longThenShort = () => {
	const t0 = Date.parse('2024-06-01T06:00:00Z');
	const trk = (from: number, n: number, s: number) =>
		`<trk><name>Morning</name><type>running</type><trkseg>${Array.from(
			{ length: n },
			(_, i) =>
				`<trkpt lat="${(38 + (from + i) * 0.0002).toFixed(4)}" lon="-78"><time>${new Date(t0 + (s + i * 10) * 1000).toISOString()}</time></trkpt>`,
		).join('')}</trkseg></trk>`;
	return `<?xml version="1.0"?><gpx xmlns="http://www.topografix.com/GPX/1/1">${trk(0, 450, 0)}${trk(449, 20, 4560)}</gpx>`;
};
const heldRun = (startS: number, distance_m: number, duration_s: number, source = 'garmin'): ExistingRun => ({
	id: `held-${startS}-${distance_m}`,
	user_id: UID,
	source,
	started_at: new Date(Date.parse('2024-06-01T06:00:00Z') + startS * 1000).toISOString(),
	distance_m,
	duration_s,
	track_url: 'x',
	metadata: null,
});

test('a short last track is added to a first one imported before, and never to a copy of the whole', async () => {
	const files = { [`${UPLOADS}/morning.gpx`]: longThenShort() };
	const importOver = async (...held: ExistingRun[]) => {
		account.existing = held;
		account.saved = [];
		const out = await importGarminBundle(await bundle(files));
		return [...counts(out), ...account.saved.map((r) => r.distance_m)];
	};
	const [, , , , whole] = await importOver();
	const first = whole - 423;
	assert.deepEqual(await importOver(heldRun(0, first, 4490)), [2, 1, 1, 0, 423]);
	assert.deepEqual(await importOver(heldRun(0, first, 4490), heldRun(4560, 423, 190)), [2, 0, 2, 0]);
	assert.deepEqual(await importOver(heldRun(1, whole - 60, 4700, 'strava')), [1, 0, 1, 0]);
	assert.deepEqual(await importOver(heldRun(4560, 425, 190, 'strava')), [2, 1, 1, 0, first], 'the short one alone');
});

test('a first track in Recently deleted stays there, and the later one, never seen, is imported', async () => {
	const files = { [`${UPLOADS}/morning.gpx`]: longThenShort() };
	await importGarminBundle(await bundle(files));
	const whole = account.saved[0].distance_m;
	const importWithDeleted = async (distance_m: number, duration_s: number) => {
		account.saved = [];
		account.trashed = [
			{ item_kind: 'run', item_id: 'gone', name: '', deleted_at: '2024-07-01T00:00:00Z', item_date: '2024-06-01T06:00:00+00:00', distance_m, duration_s },
		];
		const out = await importGarminBundle(await bundle(files));
		return [...counts(out), out.trashed, ...account.saved.map((r) => r.distance_m)];
	};
	assert.deepEqual(await importWithDeleted(whole - 423, 4490), [2, 1, 0, 0, 1, 423]);
	assert.deepEqual(await importWithDeleted(whole, 4750), [1, 0, 0, 0, 1], 'the whole, deleted, does not come back in part');
});

test('a run already here from Garmin is skipped, whatever spelling the database gives its key', async () => {
	const files = {
		[`${UPLOADS}/harbour.gpx`]: garminGpx('2024-05-04'),
		[`${UPLOADS}/track-session.tcx`]: garminTcx('2024-05-06'),
		[`${UPLOADS}/treadmill.tcx`]: garminTcx('2024-05-08', { position: false }),
	};
	assert.deepEqual(counts(await importGarminBundle(await bundle(files))), [3, 3, 0, 0]);
	const first = account.saved;

	// What `runs` hands back for those three: timestamptz spelling, no `Z`.
	account.existing = first.map((r, i) => ({
		id: `run-${i}`,
		user_id: UID,
		source: 'garmin',
		started_at: r.started_at.replace('.000Z', '+00:00'),
		distance_m: r.distance_m,
		metadata: r.metadata,
	}));
	for (const [i, r] of first.entries()) {
		assert.notEqual(account.existing[i].started_at, r.started_at);
		assert.equal(
			compositeKey(account.existing[i].started_at, account.existing[i].distance_m),
			`${r.started_at}|${r.distance_m}`,
		);
	}
	account.saved = [];
	assert.deepEqual(counts(await importGarminBundle(await bundle(files))), [3, 0, 3, 0]);
	assert.deepEqual(account.saved, []);

	// Another runner's rows are not this runner's history.
	account.existing = account.existing.map((r) => ({ ...r, user_id: 'user-2' }));
	assert.deepEqual(counts(await importGarminBundle(await bundle(files))), [3, 3, 0, 0]);
});

test('a TCX stored at the hop-sum of its positions before its device distance was read is the same run', async () => {
	account.existing = [
		{
			id: 'run-old',
			user_id: UID,
			source: 'garmin',
			started_at: '2024-05-06T06:30:00+00:00',
			distance_m: 334,
			metadata: null,
		},
	];
	const out = await importGarminBundle(await bundle({ [`${UPLOADS}/track-session.tcx`]: garminTcx('2024-05-06') }));
	assert.deepEqual(counts(out), [1, 0, 1, 0]);
});

test('the same recording twice in one bundle is imported once', async () => {
	const out = await importGarminBundle(
		await bundle({
			[`${UPLOADS}/harbour.gpx`]: garminGpx('2024-05-04'),
			[`${UPLOADS}/harbour (1).gpx`]: garminGpx('2024-05-04'),
			[`${UPLOADS}/1001.zip`]: await zipBytes({ 'harbour.gpx': garminGpx('2024-05-04') }),
		}),
	);
	assert.deepEqual(counts(out), [3, 1, 2, 0]);
	assert.equal(account.saved.length, 1);
});

test('a run already here from another source is skipped, and a different run that morning is not', async () => {
	const strava = (started_at: string, distance_m: number): ExistingRun => ({
		id: `s-${started_at}`,
		user_id: UID,
		source: 'strava',
		started_at,
		distance_m,
		metadata: null,
	});
	const files = { [`${UPLOADS}/harbour.gpx`]: garminGpx('2024-05-04') };

	account.existing = [strava('2024-05-04T06:31:10+00:00', 340)];
	assert.deepEqual(counts(await importGarminBundle(await bundle(files))), [1, 0, 1, 0]);

	account.existing = [strava('2024-05-04T06:31:10+00:00', 5000), strava('2024-05-04T07:30:00+00:00', 334)];
	assert.deepEqual(counts(await importGarminBundle(await bundle(files))), [1, 1, 0, 0]);
});

// The members and manifest of `WriteGpxZip` in
// apps/job_worker/internal/dataexport/server.go, in the order it writes them.
const workerGpx = (day: string, title: string) => `<?xml version="1.0" encoding="UTF-8"?>
<gpx version="1.1" creator="Threkir" xmlns="http://www.topografix.com/GPX/1/1" xmlns:gpxtpx="http://www.garmin.com/xmlschemas/TrackPointExtension/v1">
  <metadata><name>${title}</name><time>${day}T06:30:00+00:00</time></metadata>
  <trk>
    <name>${title}</name>
    <type>running</type>
    <trkseg>
${fixes(day)
	.map(
		(p) =>
			`      <trkpt lat="${p.lat}" lon="${p.lng}"><ele>${p.ele}</ele><time>${p.time.replace('.000Z', 'Z')}</time><extensions><gpxtpx:TrackPointExtension><gpxtpx:hr>${p.bpm}</gpxtpx:hr></gpxtpx:TrackPointExtension></extensions></trkpt>`,
	)
	.join('\n')}
    </trkseg>
  </trk>
</gpx>
`;

const WORKER_RUNS = [
	{ id: '00000000-0000-4000-8000-000000000001', day: '2024-05-04', title: 'Harbour loop', file: 'gpx/2024-05-04-0630-harbour-loop.gpx' },
	{ id: '00000000-0000-4000-8000-000000000002', day: '2024-05-06', title: '', file: 'gpx/2024-05-06-0630-run.gpx' },
];

const runsJson = JSON.stringify(
	WORKER_RUNS.map((r) => ({
		id: r.id,
		started_at: `${r.day}T06:30:00+00:00`,
		distance_m: 334,
		duration_s: 90,
		source: 'app',
		activity_type: 'run',
		metadata: r.title ? { title: r.title } : {},
		gpx_file: r.file,
	})),
);

const gpxMembers = Object.fromEntries(WORKER_RUNS.map((r) => [r.file, workerGpx(r.day, r.title || 'Run')]));

const workerGpxZip = {
	'runs.json': runsJson,
	...gpxMembers,
	'manifest.json': JSON.stringify({
		format: 'threkir-gpx',
		version: 1,
		exported_at: '2024-06-01T12:00:00Z',
		counts: { runs: 2, gpx: 2 },
		complete: true,
		incomplete: [],
		missing: null,
	}),
};

// `WriteBackupZip`, the Everything download, cut down to the members an
// importer could mistake for activities plus the ones that say what it is.
const workerEverythingZip = {
	'runs.json': runsJson,
	'runs.csv': 'id,started_at,distance_m\n',
	'routes.json': '[]',
	'profile.json': '{}',
	...Object.fromEntries(WORKER_RUNS.map((r) => [`tracks/${r.id}.json.gz`, new Uint8Array([31, 139, 8, 0])])),
	...gpxMembers,
	'manifest.json': JSON.stringify({
		format: 'run-app-backup',
		version: 1,
		exported_at: '2024-06-01T12:00:00Z',
		exported_by_user_id: UID,
		exported_from: 'worker',
		counts: { runs: 2, routes: 0, tracks: 2, gpx: 2 },
		complete: true,
		incomplete: [],
		missing: null,
	}),
};

async function refusal(file: File, onProgress?: () => void): Promise<string> {
	try {
		await importGarminBundle(file, onProgress);
	} catch (err) {
		assert.ok(err instanceof ImportRefusedError, `threw ${String(err)}`);
		return err.reason;
	}
	return 'not refused';
}

for (const [what, members] of [
	['GPX download', workerGpxZip],
	['Everything download', workerEverythingZip],
] as const) {
	test(`the export worker's ${what} is refused as this app's own, and no run is read from it`, async () => {
		let reported = 0;
		assert.equal(await refusal(await bundle(members, 'threkir-export.zip'), () => reported++), 'threkir_download');
		assert.equal(reported, 0, 'refused before a member was listed');
		assert.deepEqual(account.saved, []);
	});

	test(`the ${what} unpacked and zipped again, one folder down, is still refused`, async () => {
		const nested = Object.fromEntries(Object.entries(members).map(([path, body]) => [`threkir-export/${path}`, body]));
		assert.equal(await refusal(await bundle(nested)), 'threkir_download');
		assert.deepEqual(account.saved, []);
	});
}

test("a download of this app's own wrapped in a bundle fails by name, and no run is read from it", async () => {
	const out = await importGarminBundle(
		await bundle({
			[`${UPLOADS}/threkir-export.zip`]: await zipBytes(workerGpxZip),
			[`${UPLOADS}/harbour.gpx`]: garminGpx('2024-05-10'),
		}),
	);
	assert.deepEqual(counts(out), [2, 1, 0, 1]);
	assert.deepEqual(account.saved.map((r) => r.metadata?.source_file), ['harbour.gpx']);
	assert.deepEqual(out.failures.items.map((f) => [f.name, f.reason]), [['threkir-export.zip', 'unparseable']]);
});

test('the refusal is the manifest, not the file names: the same GPX files with no manifest are read as Garmin runs', async () => {
	const { 'manifest.json': _manifest, ...unmarked } = workerGpxZip;
	const out = await importGarminBundle(await bundle(unmarked));
	assert.deepEqual(counts(out), [2, 2, 0, 0]);
	assert.deepEqual(
		account.saved.map((r) => [r.source, r.started_at, r.distance_m, r.title]),
		[
			['garmin', '2024-05-04T06:30:00.000Z', 334, 'Harbour loop'],
			['garmin', '2024-05-06T06:30:00.000Z', 334, 'Run'],
		],
	);
});

test('a download from before manifests is kept out by the runs already here', async () => {
	const { 'manifest.json': _manifest, ...unmarked } = workerGpxZip;
	account.existing = WORKER_RUNS.map((r) => ({
		id: r.id,
		user_id: UID,
		source: 'app',
		started_at: `${r.day}T06:30:00+00:00`,
		distance_m: 333.58,
		metadata: null,
	}));
	const out = await importGarminBundle(await bundle(unmarked));
	assert.deepEqual(counts(out), [2, 0, 2, 0]);
	assert.deepEqual(account.saved, []);
});

test('a file that is neither a zip nor a FIT, and a runner who is signed out, are refused', async () => {
	assert.equal(await refusal(new File([garminGpx('2024-05-04')], 'harbour.gpx')), 'garmin_unsupported_file');
	account.user = null;
	assert.equal(await refusal(await bundle({ [`${UPLOADS}/harbour.gpx`]: garminGpx('2024-05-04') })), 'not_signed_in');
	assert.deepEqual(account.saved, []);
});
