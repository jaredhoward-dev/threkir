// How many runs one GPX or TCX holds, and which tracks are one run:
//   npx tsx --test src/lib/integrations/activity_file_several.test.ts

import { test } from 'node:test';
import assert from 'node:assert/strict';

import { RUN_ID_NAMESPACE } from './exported_run_id';
import { parseActivities, parseActivityFile } from './import';
import { installDomParser } from './xml_test_dom';

installDomParser();

const START = Date.parse('2026-06-01T06:00:00Z');
const at = (s: number) => new Date(START + s * 1000).toISOString();

/// Three points ten seconds and 0.0001 degrees of latitude (11 m) apart.
const trk = (
	s: number,
	{ lat = 38, name = 'Morning', type = 'running', extra = '', bpm = 140 } = {},
) =>
	`<trk><name>${name}</name><type>${type}</type>${extra}<trkseg>${[0, 1, 2]
		.map(
			(i) =>
				`<trkpt lat="${(lat + i * 0.0001).toFixed(4)}" lon="-78.48"><time>${at(s + i * 10)}</time><extensions><hr>${bpm + i}</hr></extensions></trkpt>`,
		)
		.join('')}</trkseg></trk>`;

const gpx = (...inner: string[]) =>
	new File(
		[`<?xml version="1.0"?><gpx xmlns="http://www.topografix.com/GPX/1/1">${inner.join('')}</gpx>`],
		'a.gpx',
	);

const runId = (id: string) =>
	`<extensions><threkir:run xmlns:threkir="${RUN_ID_NAMESPACE}">${id}</threkir:run></extensions>`;

const points = async (file: File) =>
	(await parseActivities(file)).map((a) => a.route?.waypoints.length ?? null);

test('a second track is joined only when it carries on where the first stopped', async () => {
	const first = trk(0);
	const NEXT = 38.0003;
	const cases: [string, string, number[]][] = [
		['30 s later, 11 m on', trk(50, { lat: NEXT }), [6]],
		['at the ten-minute limit', trk(620, { lat: NEXT }), [6]],
		['past it', trk(621, { lat: NEXT }), [3, 3]],
		['200 m away', trk(50, { lat: 38.002 }), [3, 3]],
		['starting before the first ended', trk(10, { lat: NEXT }), [3, 3]],
		['another name', trk(50, { lat: NEXT, name: 'Cool down' }), [3, 3]],
		['another sport', trk(50, { lat: NEXT, type: 'cycling' }), [3, 3]],
		[
			'a run of its own that this app exported',
			trk(50, { lat: NEXT, extra: runId('0b6f2d3e-6c1a-4f7e-9a51-2f9b0d2c7e11') }),
			[3, 3],
		],
	];
	for (const [why, second, want] of cases) assert.deepEqual(await points(gpx(first, second)), want, why);
	const untimed = (t: string) => t.replace(/<time>[^<]*<\/time>/g, '');
	assert.deepEqual(await points(gpx(untimed(first), untimed(trk(50, { lat: NEXT })))), [3, 3], 'no times');
});

test('a joined recording keeps the tracks it came from, and three can be one', async () => {
	const [run, ...rest] = await parseActivities(
		gpx(trk(0), trk(50, { lat: 38.0003 }), trk(100, { lat: 38.0006 })),
	);
	assert.equal(rest.length, 0);
	assert.equal(run.route!.waypoints.length, 9);
	assert.deepEqual(run.parts!.map((p) => p.route!.waypoints.length), [3, 3, 3]);
});

test('each activity keeps its own name, sport and exported run', async () => {
	const ids = ['0b6f2d3e-6c1a-4f7e-9a51-2f9b0d2c7e11', '1c7f3e4f-7d2b-4a8f-8b62-3fac1e3d8f22'];
	const all = await parseActivities(
		gpx(
			trk(0, { name: 'One', extra: runId(ids[0]) }),
			trk(5000, { name: 'Two', type: 'cycling', extra: runId(ids[1]) }),
		),
	);
	assert.deepEqual(all.map((a) => [a.name, a.sport, a.exportedRunId]), [
		['One', 'running', ids[0]],
		['Two', 'cycling', ids[1]],
	]);
});

test('an empty track and a route beside a track are not activities', async () => {
	const rte = '<rte><name>Plan</name><rtept lat="1" lon="1"/><rtept lat="1" lon="2"/></rte>';
	assert.deepEqual(await points(gpx('<trk><name>Empty</name></trk>', trk(0), rte)), [3]);
	assert.deepEqual(await points(gpx(rte)), [2], 'alone, the route is read as before');
});

test('a TCX is one activity per Activity, a course beside them is none, and each keeps its heart rate', async () => {
	const activity = (s: number, bpm: number) =>
		`<Activity Sport="Running"><Id>${at(s)}</Id><Lap StartTime="${at(s)}"><TotalTimeSeconds>1800</TotalTimeSeconds><DistanceMeters>5000</DistanceMeters><Track>${[0, 1]
			.map((i) => `<Trackpoint><Time>${at(s + i * 10)}</Time><HeartRateBpm><Value>${bpm + i}</Value></HeartRateBpm></Trackpoint>`)
			.join('')}</Track></Lap></Activity>`;
	const point = (lat: number) =>
		`<Trackpoint><Position><LatitudeDegrees>${lat}</LatitudeDegrees><LongitudeDegrees>1</LongitudeDegrees></Position></Trackpoint>`;
	const file = new File(
		[
			`<?xml version="1.0"?><TrainingCenterDatabase xmlns="http://www.garmin.com/xmlschemas/TrainingCenterDatabase/v2"><Activities>${activity(0, 140)}${activity(30, 150)}</Activities><Courses><Course><Name>Loop</Name><Track>${point(1)}${point(2)}</Track></Course></Courses></TrainingCenterDatabase>`,
		],
		'a.tcx',
	);
	const all = await parseActivities(file);
	assert.deepEqual(all.map((a) => a.hrSeries.map((h) => h.bpm)), [
		[140, 141],
		[150, 151],
	]);
	assert.deepEqual(all.map((a) => a.indoor?.distanceM), [5000, 5000], 'never joined, however close');
});

test('parseActivityFile, which knows one run is wanted, gives the whole of the first recording', async () => {
	const count = async (...tracks: string[]) => (await parseActivityFile(gpx(...tracks))).route!.waypoints.length;
	assert.equal(await count(trk(0), trk(50, { lat: 38.0003 }), trk(100, { lat: 38.0006 })), 9);
	assert.equal(await count(trk(0), trk(50, { lat: 38.0003 }), trk(5000)), 6, 'a recording of its own is not part of it');
	assert.equal(await count(trk(0), trk(5000)), 3);
	const fix = '<trk><name>Morning</name><trkseg><trkpt lat="38" lon="-78.48"/></trkseg></trk>';
	assert.equal(await count('<trk><name>Empty</name></trk>', trk(0)), 3);
	assert.equal(await count(fix, trk(0)), 3, 'a stray position before the line does not hide it');
	assert.equal((await parseActivityFile(gpx(fix))).loneFix, true);
});
