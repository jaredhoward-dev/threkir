// What an activity file with no line is, and what the Garmin bundle import
// does with each kind:
//   npx tsx --test src/lib/integrations/activity_file_trackless.test.ts
//
// node has no DOMParser, so `installDomParser` supplies jsdom's. The Garmin
// importer loads the supabase client and the auth store with its module, so
// its three-line use of the decision is read as source.

import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';

import { stripComments } from '../core/strip_comments';
import { parseActivityFile, tracklessActivityKind } from './import';
import { installDomParser } from './xml_test_dom';

installDomParser();

const trkpt = (i: number, position = true) =>
	`<trkpt${position ? ` lat="${(38.03 + i * 0.001).toFixed(3)}" lon="-78.48"` : ''}><time>2026-06-01T06:00:${String(i * 10).padStart(2, '0')}Z</time><extensions><hr>${140 + i}</hr></extensions></trkpt>`;

const gpx = (points: string[]) =>
	`<?xml version="1.0"?><gpx xmlns="http://www.topografix.com/GPX/1/1"><trk><name>Morning</name><trkseg>${points.join('')}</trkseg></trk></gpx>`;

const POSITION =
	'<Position><LatitudeDegrees>38.03</LatitudeDegrees><LongitudeDegrees>-78.48</LongitudeDegrees></Position>';

const trackpoint = (i: number, position: boolean) =>
	`<Trackpoint><Time>2026-06-01T06:00:${String(i * 10).padStart(2, '0')}Z</Time>${position ? POSITION : ''}<HeartRateBpm><Value>${140 + i}</Value></HeartRateBpm></Trackpoint>`;

const LAP_TOTALS = '<TotalTimeSeconds>1800</TotalTimeSeconds><DistanceMeters>5000</DistanceMeters>';

/// A TCX activity of three trackpoints, the first `fixes` of them positioned.
const tcxActivity = (fixes: number, lapTotals = LAP_TOTALS) =>
	`<?xml version="1.0"?><TrainingCenterDatabase xmlns="http://www.garmin.com/xmlschemas/TrainingCenterDatabase/v2"><Activities><Activity Sport="Running"><Id>2026-06-01T06:00:00Z</Id><Lap StartTime="2026-06-01T06:00:00Z">${lapTotals}<Track>${[0, 1, 2].map((i) => trackpoint(i, i < fixes)).join('')}</Track></Lap></Activity></Activities></TrainingCenterDatabase>`;

const tcxCourse = (fixes: number) =>
	`<?xml version="1.0"?><TrainingCenterDatabase xmlns="http://www.garmin.com/xmlschemas/TrainingCenterDatabase/v2"><Courses><Course><Name>Loop</Name><Track>${[0, 1, 2].map((i) => trackpoint(i, i < fixes)).join('')}</Track></Course></Courses></TrainingCenterDatabase>`;

async function read(name: string, body: string) {
	const file = await parseActivityFile(new File([body], name));
	return { file, kind: file.route === null ? tracklessActivityKind(file) : 'line' };
}

test('a GPX with one trackpoint is a lone fix, not a file with no points', async () => {
	const { file, kind } = await read('one.gpx', gpx([trkpt(0)]));
	assert.equal(file.route, null);
	assert.equal(file.indoor, null);
	assert.equal(file.loneFix, true);
	assert.equal(kind, 'lone_fix');
});

test('a TCX course with one positioned point is a lone fix', async () => {
	const { file, kind } = await read('one.tcx', tcxCourse(1));
	assert.equal(file.route, null);
	assert.equal(file.indoor, null);
	assert.equal(kind, 'lone_fix');
});

test('a TCX activity with one fix and lap totals is read from its laps', async () => {
	const { file, kind } = await read('treadmill.tcx', tcxActivity(1));
	assert.equal(file.route, null);
	assert.equal(file.loneFix, true);
	assert.deepEqual(file.indoor, {
		sport: 'Running',
		startedAt: '2026-06-01T06:00:00Z',
		durationS: 1800,
		distanceM: 5000,
	});
	assert.deepEqual(file.hrSeries.map((h) => h.bpm), [140, 141, 142]);
	assert.equal(kind, 'laps');
});

test('a TCX activity with one fix and laps that total nothing is a lone fix', async () => {
	const { file, kind } = await read('one.tcx', tcxActivity(1, ''));
	assert.deepEqual([file.indoor?.durationS, file.indoor?.distanceM], [0, 0]);
	assert.equal(kind, 'lone_fix');
});

test('a file with no position at all is unchanged: laps when a TCX activity, else empty', async () => {
	const treadmill = await read('treadmill.tcx', tcxActivity(0));
	assert.equal(treadmill.file.loneFix, false);
	assert.equal(treadmill.kind, 'laps');

	// Laps that total nothing still go to the lap reader, which fails the
	// member with what is wrong with it.
	assert.equal((await read('blank.tcx', tcxActivity(0, ''))).kind, 'laps');

	for (const [name, body] of [
		['none.gpx', gpx([trkpt(0, false), trkpt(1, false)])],
		['none.tcx', tcxCourse(0)],
	]) {
		const { file, kind } = await read(name, body);
		assert.equal(file.route, null);
		assert.equal(file.loneFix, false);
		assert.equal(kind, 'empty', name);
	}
});

test('two fixes are a line', async () => {
	for (const [name, body] of [
		['two.gpx', gpx([trkpt(0), trkpt(1)])],
		['two.tcx', tcxActivity(2)],
		['course.tcx', tcxCourse(2)],
	]) {
		const { file, kind } = await read(name, body);
		assert.equal(kind, 'line', name);
		assert.equal(file.route?.waypoints.length, 2, name);
		assert.equal(file.loneFix, false);
		assert.equal(file.indoor, null);
	}
});

test('the Garmin bundle import skips a lone fix, fails an empty file and reads laps', () => {
	const source = stripComments(readFileSync(resolve('src/lib/integrations/garmin-zip.ts'), 'utf-8'));
	const start = source.indexOf('async function importRouteActivity(');
	assert.ok(start !== -1, 'importRouteActivity moved: re-anchor');
	assert.match(
		source.slice(start, source.indexOf('async function importIndoorTcx(')),
		/if \(r === null\) \{\s*if \(tracklessActivityKind\(activity\) === 'lone_fix'\) return 'noActivity';\s*if \(indoor === null\) throw new Error\('File contains no track points'\);\s*return importIndoorTcx\(/,
	);
});

test('the sport and the name are those of the activity that was read', async () => {
	const two = tcxActivity(3).replace(
		'<Activities>',
		'<Activities><Activity Sport="Other"><Id>2026-06-01T05:00:00Z</Id><Notes>Warm up</Notes></Activity>',
	);
	const line = (await read('two.tcx', two)).file;
	assert.deepEqual([line.sport, line.name, line.route?.name], ['Running', null, 'Imported Route']);

	const none = (await read('none.tcx', two.replace(/<Position>.*?<\/Position>/g, ''))).file;
	assert.deepEqual([none.route, none.sport, none.indoor?.sport, none.name], [null, 'Other', 'Other', 'Warm up']);

	const course = (await read('course.tcx', tcxCourse(2))).file;
	assert.deepEqual([course.sport, course.name], [null, 'Loop']);

	const typed = gpx([trkpt(0), trkpt(1)]).replace('<trkseg>', '<type> cycling </type><trkseg>');
	assert.equal((await read('typed.gpx', typed)).file.sport, 'cycling');
	assert.equal((await read('plain.gpx', gpx([trkpt(0), trkpt(1)]))).file.sport, null);
});
