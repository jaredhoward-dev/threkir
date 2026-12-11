import { test } from 'node:test';
import { strict as assert } from 'node:assert';
import {
	badgeAtOverview,
	courseBoxGates,
	courseKeyKinds,
	courseBoxInstruction,
	distinctStarts,
	overviewDrawOrder,
	tappedCourse,
} from './course_map';
import { readFileSync, readdirSync } from 'node:fs';
import { resolve } from 'node:path';
import { courseEnds } from './park_courses';
import { courseJumps } from './course_jump';
import { loadCourses } from './course_run_fixture';
import { gateBoxParts, startFinishShareSpot } from '../races/course_gates';

const REPO = resolve(import.meta.dirname, '../../../../..');
const CATALOGUE = 'scripts/parks/catalogue';

const M_PER_DEG_LAT = 111_320;
const north = (lat: number, m: number) => lat + m / M_PER_DEG_LAT;

test('distinctStarts: courses from one trailhead share a start', () => {
	const a = [{ lat: 37.3, lng: -77.5 }, { lat: 37.31, lng: -77.5 }];
	const b = [{ lat: north(37.3, 40), lng: -77.5 }, { lat: 37.29, lng: -77.5 }];
	const c = [{ lat: north(37.3, 500), lng: -77.5 }, { lat: 37.29, lng: -77.5 }];
	assert.deepEqual(distinctStarts([a, b, c]), [
		{ lat: 37.3, lng: -77.5 },
		{ lat: north(37.3, 500), lng: -77.5 },
	]);
});

test('distinctStarts: a course with no line, or a broken first point, adds no start', () => {
	assert.deepEqual(distinctStarts([[], [{ lat: Number.NaN, lng: 0 }]]), []);
});

// Every course in the committed catalogue, with the lines the database gives
// it and again as a line alone (the share page's map, which draws pins): the
// boxes or pins the map draws, the key's entries, the jump buttons and the
// Getting there rows are one place together or two places together.
test('one rule: every catalogue course is one place on its map, key, jumps and ends rows, or two on all four', () => {
	const read = (path: string) => readFileSync(resolve(REPO, path), 'utf8');
	const twoBoxLoops: string[] = [];
	let courses = 0;
	for (const region of readdirSync(resolve(REPO, CATALOGUE))) {
		for (const park of readdirSync(resolve(REPO, CATALOGUE, region))) {
			for (const c of loadCourses(read, `${CATALOGUE}/${region}/${park}`)) {
				courses += 1;
				for (const gates of [{ start: c.gates.start, finish: c.gates.end }, null]) {
					const what = `${region}/${park}/${c.slug} ${gates ? 'boxes' : 'pins'}`;
					const key = courseKeyKinds({ gates, line: c.line, checkpointMarkers: 0, turnaround: false, badgesShown: false });
					const onePlace = courseEnds({ line: c.line, gates })?.finish === null;
					const jumps = courseJumps({ gates, line: c.line }).map((j) => j.target);
					assert.equal(key.includes(gates ? 'startFinishBox' : 'startFinish'), onePlace, `${what}: key`);
					assert.equal(key.includes(gates ? 'startBox' : 'start'), !onePlace, `${what}: key`);
					assert.equal(jumps.includes('startFinish'), onePlace, `${what}: jumps`);
					assert.equal(jumps.includes('finish'), !onePlace, `${what}: jumps`);
					if (gates) {
						assert.equal(gateBoxParts(gates.start, gates.finish).parts.length, onePlace ? 1 : 2, `${what}: boxes`);
						assert.equal(courseBoxInstruction(gates, false, 1).key === 'parks.boxesApart', !onePlace, `${what}: sentence`);
						if (!onePlace && startFinishShareSpot({ line: c.line })) twoBoxLoops.push(`${region}/${park}/${c.slug}`);
					}
				}
			}
		}
	}
	assert.ok(courses >= 300, `${courses} courses`);
	// The loops whose two lines meet at one centre more than 20 degrees apart:
	// the matcher times them by two boxes, so every surface says two places.
	assert.deepEqual(twoBoxLoops, [
		'us-mn/chain-of-lakes/lake-harriet-walking-loop',
		'us-tx/memorial-park-houston/seymour-lieberman-trail',
		'us-va/pocahontas/beaver-lake-trail',
		'us-wa/discovery-park-seattle/discovery-park-loop-trail',
	]);
});

const segment = {
	start_gate_lat: 37.3,
	start_gate_lng: -77.5,
	start_gate_bearing_deg: 10,
	start_gate_half_width_m: 15,
	end_gate_lat: 37.3,
	end_gate_lng: -77.5,
	end_gate_bearing_deg: 190,
	end_gate_half_width_m: 15,
};

test('courseBoxGates: the stored start and end lines, end as the finish', () => {
	assert.deepEqual(courseBoxGates(segment), {
		start: { lat: 37.3, lng: -77.5, bearingDeg: 10, halfWidthM: 15 },
		finish: { lat: 37.3, lng: -77.5, bearingDeg: 190, halfWidthM: 15 },
	});
});

test('courseBoxGates: a segment missing either line draws no boxes', () => {
	assert.equal(courseBoxGates({ ...segment, end_gate_bearing_deg: null }), null);
	assert.equal(courseBoxGates({ ...segment, start_gate_lat: null }), null);
});

test('courseBoxInstruction: an out-and-back is one start box, by the turn when it has one', () => {
	const gates = courseBoxGates(segment)!;
	assert.deepEqual(courseBoxInstruction(gates, false, null), { key: 'parks.boxesShared', params: { n: 1 } });
	assert.deepEqual(courseBoxInstruction(gates, true, null), { key: 'parks.boxesOutAndBack' });
	assert.deepEqual(courseBoxInstruction(gates, false, 2), { key: 'parks.boxesShared', params: { n: 2 } });
});

test('courseBoxInstruction: lines apart are a green box and a red box; a loop at one spot is one box; laps counted', () => {
	const apart = courseBoxGates({ ...segment, end_gate_lat: north(37.3, 2000), end_gate_bearing_deg: 100 })!;
	assert.deepEqual(courseBoxInstruction(apart, false, 1), { key: 'parks.boxesApart', params: { n: 1 } });
	const loop = courseBoxGates({ ...segment, end_gate_bearing_deg: 10 })!;
	assert.deepEqual(courseBoxInstruction(loop, false, null), { key: 'parks.boxesShared', params: { n: 1 } });
	assert.deepEqual(courseBoxInstruction(loop, false, 2), { key: 'parks.boxesShared', params: { n: 2 } });
});

test('badgeAtOverview: a short lap shows every badge, a long one every 5th', () => {
	assert.deepEqual([1, 2, 3, 4, 5].map((k) => badgeAtOverview(k, 5)), [true, true, true, true, true]);
	assert.deepEqual([1, 2, 3, 4, 5, 6, 7, 8, 9, 10].map((k) => badgeAtOverview(k, 10)).every(Boolean), true);
	assert.deepEqual(
		[1, 4, 5, 6, 10, 15, 24, 25].map((k) => badgeAtOverview(k, 24.9)),
		[false, false, true, false, true, true, false, true],
	);
});

test('courseKeyKinds: the key names only what the map draws', () => {
	const gate = (lat: number, bearingDeg: number) => ({ lat, lng: -77.5, bearingDeg, halfWidthM: 15 });
	const apart = { start: gate(37.3, 0), finish: gate(37.31, 0) };
	const shared = { start: gate(37.3, 0), finish: gate(37.3, 180) };
	const open = [{ lat: 37.3, lng: -77.5 }, { lat: 37.31, lng: -77.5 }];
	const closed = [...open, { lat: north(37.3, 10), lng: -77.5 }];
	const base = { gates: apart, line: open, checkpointMarkers: 0, turnaround: false, badgesShown: false };
	assert.deepEqual(courseKeyKinds(base), ['startBox', 'finishBox', 'direction']);
	assert.deepEqual(courseKeyKinds({ ...base, gates: shared, checkpointMarkers: 3, turnaround: true, badgesShown: true }), [
		'startFinishBox',
		'checkpoint',
		'turnaround',
		'distance',
		'direction',
	]);
	// Two boxes are two entries even where the drawn line closes on itself.
	assert.deepEqual(courseKeyKinds({ ...base, line: closed }), ['startBox', 'finishBox', 'direction']);
	assert.deepEqual(courseKeyKinds({ ...base, gates: null, line: closed }), ['startFinish', 'direction']);
	assert.deepEqual(courseKeyKinds({ ...base, gates: null }), ['start', 'finish', 'direction']);
	// The walk to the start sits with the start, before the marks along the course.
	assert.deepEqual(courseKeyKinds({ ...base, walkIn: true, checkpointMarkers: 2 }), [
		'startBox',
		'finishBox',
		'walkIn',
		'checkpoint',
		'direction',
	]);
	assert.deepEqual(courseKeyKinds({ ...base, walkIn: false }), ['startBox', 'finishBox', 'direction']);
});

test('tappedCourse: a tap on no line picks nothing', () => {
	assert.equal(tappedCourse([], null), null);
	assert.equal(tappedCourse([], 1), null);
});

test('tappedCourse: with none of them picked, the course drawn on top, whatever order the hits arrive in', () => {
	assert.equal(tappedCourse([1, 0], null), 0);
	assert.equal(tappedCourse([0, 1], null), 0);
	assert.equal(tappedCourse([2], null), 2);
	assert.equal(tappedCourse([3, 1], 0), 1);
	assert.equal(tappedCourse([1, 1, 0, 1], null), 0);
});

test('tappedCourse: a tap where the picked course runs steps to the next one sharing the trail, wrapping round', () => {
	assert.equal(tappedCourse([1, 0, 2], 0), 1);
	assert.equal(tappedCourse([1, 0, 2], 1), 2);
	assert.equal(tappedCourse([1, 0, 2], 2), 0);
	assert.equal(tappedCourse([0], 0), 0);
	assert.equal(tappedCourse([10, 9, 2], 2), 9);
});

test('overviewDrawOrder: the first course is drawn last, on top, and the list is left as it was', () => {
	const courses = ['5k', '10k', 'half'];
	assert.deepEqual(overviewDrawOrder(courses), ['half', '10k', '5k']);
	assert.deepEqual(courses, ['5k', '10k', 'half']);
	assert.deepEqual(overviewDrawOrder([]), []);
});
