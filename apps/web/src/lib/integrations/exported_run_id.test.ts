import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';

import { toRunGpx } from '../routes/gpx';
import { RUN_ID_NAMESPACE } from './exported_run_id';
import { parseActivityFile, parseRouteFile } from './import';
import { installDomParser } from './xml_test_dom';

installDomParser();

const ID = '0b6f2d3e-6c1a-4f7e-9a51-2f9b0d2c7e11';
const mark = (id: string, ns = RUN_ID_NAMESPACE) => `<threkir:run xmlns:threkir="${ns}">${id}</threkir:run>`;
const gpx = (inside: string) =>
	`<gpx xmlns="http://www.topografix.com/GPX/1/1"><trk><name>A</name>${inside}<trkseg><trkpt lat="1" lon="2"/><trkpt lat="1" lon="2.1"/></trkseg></trk></gpx>`;
const idIn = async (xml: string, name = 'run.gpx') => (await parseActivityFile(new File([xml], name))).exportedRunId;

test("a run's GPX names the run, and reads back as it and as a route", async () => {
	const file = new File([toRunGpx('A & B', '2026-04-01T07:00:00Z', [{ lat: 1, lng: 2 }, { lat: 1, lng: 2.1 }], ID)], 'run.gpx');
	assert.equal((await parseActivityFile(file)).exportedRunId, ID);
	const [route] = await parseRouteFile(file);
	assert.deepEqual([route.name, route.waypoints.length], ['A & B', 2]);
});

test('a treadmill TCX that holds no line still names its run', async () => {
	const tcx = `<TrainingCenterDatabase xmlns="http://www.garmin.com/xmlschemas/TrainingCenterDatabase/v2"><Activities><Activity Sport="Running"><Id>2026-06-03T06:00:00Z</Id><Lap StartTime="2026-06-03T06:00:00Z"><TotalTimeSeconds>60</TotalTimeSeconds></Lap><Extensions>${mark(ID)}</Extensions></Activity></Activities></TrainingCenterDatabase>`;
	assert.equal(await idIn(tcx, 'run.tcx'), ID);
});

test('any other file names no run', async () => {
	for (const inside of [
		'',
		mark(ID, 'http://example.com/run'),
		mark('not an id'),
		mark(`../${ID}`),
		mark(ID) + mark(ID),
	]) {
		assert.equal(await idIn(gpx(`<extensions>${inside}</extensions>`)), null, inside);
	}
	assert.equal(await idIn(gpx(`<extensions>${mark(` ${ID.toUpperCase()}\n`)}</extensions>`)), ID);
});

test('every writer of a run file uses the one element', () => {
	for (const path of [
		'src/lib/routes/gpx.ts',
		'../job_worker/internal/dataexport/server.go',
		'../backend/supabase/functions/export-data/render.ts',
		'../mobile_android/lib/widgets/run_share_card.dart',
	]) {
		const source = readFileSync(resolve(path), 'utf8').replaceAll('${RUN_ID_NAMESPACE}', RUN_ID_NAMESPACE);
		assert.ok(source.includes(`<threkir:run xmlns:threkir="${RUN_ID_NAMESPACE}">`), path);
	}
});
