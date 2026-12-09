import { test } from 'node:test';
import { strict as assert } from 'node:assert';
import { fromPlane } from '../races/course_gates';
import {
	FOLD_M,
	MAX_ACCURACY_M,
	MAX_OFFSET_M,
	STATION_M,
	surveyCourseLine,
	type CourseLinePosition,
	type SurveyFix,
	type SurveyStation,
	type SurveyTrack,
} from './course_line_survey';

const ORIGIN = { lat: 37.5, lng: -77.5 };

/** Plane metres (east x, north y) to a catalogue `[lng, lat]` position. */
function pos(x: number, y: number): CourseLinePosition {
	const p = fromPlane(ORIGIN, x, y);
	return [p.lng, p.lat];
}

function fix(x: number, y: number, accuracy_m?: number | null): SurveyFix {
	const p = fromPlane(ORIGIN, x, y);
	return accuracy_m === undefined ? { lat: p.lat, lng: p.lng } : { lat: p.lat, lng: p.lng, accuracy_m };
}

/** Points every `stepM` along a plane polyline, each pushed `rightM` to the right of the direction of travel. */
function walk(vertices: readonly [number, number][], rightM: number, stepM = 2, accuracy_m?: number | null): SurveyFix[] {
	const out: SurveyFix[] = [];
	for (let i = 0; i + 1 < vertices.length; i++) {
		const [x0, y0] = vertices[i];
		const [x1, y1] = vertices[i + 1];
		const len = Math.hypot(x1 - x0, y1 - y0);
		const dx = (x1 - x0) / len;
		const dy = (y1 - y0) / len;
		for (let s = 0; s < len; s += stepM) {
			out.push(fix(x0 + dx * s + dy * rightM, y0 + dy * s - dx * rightM, accuracy_m));
		}
	}
	return out;
}

const NORTH_200: readonly [number, number][] = [
	[0, 0],
	[0, 200],
];
const northLine = NORTH_200.map(([x, y]) => pos(x, y));

function runners(stations: SurveyStation[]): number[] {
	return stations.map((s) => s.runners);
}

function near(actual: number | null, expected: number, within: number, what: string): void {
	assert.ok(actual !== null && Math.abs(actual - expected) <= within, `${what}: ${actual} is not within ${within} of ${expected}`);
}

test('a straight line walked by three runners on its right reads the offset at every station, positive, with no spread', () => {
	const tracks: SurveyTrack[] = ['a', 'b', 'c'].map((runner_id) => ({ runner_id, fixes: walk(NORTH_200, 3) }));
	const stations = surveyCourseLine(northLine, tracks);
	assert.equal(stations.length, 200 / STATION_M);
	assert.deepEqual(
		stations.map((s) => s.station_m),
		Array.from({ length: 20 }, (_, k) => k * STATION_M),
	);
	for (const s of stations) {
		assert.equal(s.runners, 3, `station ${s.station_m}`);
		near(s.median_offset_m, 3, 0.05, `median at ${s.station_m}`);
		near(s.iqr_m, 0, 0.05, `iqr at ${s.station_m}`);
	}
});

test('runners on the left of the direction of travel read negative', () => {
	const stations = surveyCourseLine(northLine, [{ runner_id: 'a', fixes: walk(NORTH_200, -4) }]);
	for (const s of stations) near(s.median_offset_m, -4, 0.05, `median at ${s.station_m}`);
});

test('a bent line keeps the sign relative to the direction of travel on both legs', () => {
	const bent: readonly [number, number][] = [
		[0, 0],
		[0, 100],
		[100, 100],
	];
	const stations = surveyCourseLine(
		bent.map(([x, y]) => pos(x, y)),
		[
			{ runner_id: 'a', fixes: walk(bent, 3) },
			{ runner_id: 'b', fixes: walk(bent, 3) },
		],
	);
	assert.equal(stations.length, 20);
	for (const s of stations) {
		assert.equal(s.runners, 2, `station ${s.station_m}`);
		if (s.station_m >= 90 && s.station_m <= 100) continue;
		near(s.median_offset_m, 3, 0.1, `median at ${s.station_m}`);
		near(s.iqr_m, 0, 0.05, `iqr at ${s.station_m}`);
	}
});

test('a fix whose accuracy is worse than MAX_ACCURACY_M is dropped; one at the limit or unreported is kept', () => {
	const stations = surveyCourseLine(northLine, [
		{ runner_id: 'a', fixes: walk(NORTH_200, 2, 2, MAX_ACCURACY_M) },
		{ runner_id: 'b', fixes: walk(NORTH_200, 2, 2, null) },
		{ runner_id: 'c', fixes: walk(NORTH_200, 30, 2, MAX_ACCURACY_M + 1) },
	]);
	for (const s of stations) {
		assert.equal(s.runners, 2, `station ${s.station_m}`);
		near(s.median_offset_m, 2, 0.05, `median at ${s.station_m}`);
	}
	const none = surveyCourseLine(northLine, [{ runner_id: 'c', fixes: walk(NORTH_200, 2, 2, 40) }]);
	assert.deepEqual(none.map((s) => [s.runners, s.median_offset_m, s.iqr_m]), Array.from({ length: 20 }, () => [0, null, null]));
});

test('a fix further than MAX_OFFSET_M from the line is not on the course and does not move a station', () => {
	const stations = surveyCourseLine(northLine, [
		{ runner_id: 'a', fixes: [...walk(NORTH_200, 1), fix(MAX_OFFSET_M + 1, 50), fix(-300, 150)] },
	]);
	for (const s of stations) near(s.median_offset_m, 1, 0.05, `median at ${s.station_m}`);
});

test('a runner waiting behind the start or past the finish is not read as a sideways offset', () => {
	const pens: SurveyFix[] = [fix(1, -20), fix(-1, -20), fix(1, 220), fix(-1, 220)];
	const stations = surveyCourseLine(northLine, [
		{ runner_id: 'a', fixes: [...walk(NORTH_200, 1), ...pens] },
		{ runner_id: 'b', fixes: pens },
	]);
	assert.deepEqual(runners(stations), Array.from({ length: 20 }, () => 1));
	near(stations[0].median_offset_m, 1, 0.05, 'median at the start');
	near(stations[19].median_offset_m, 1, 0.05, 'median at the finish');
});

test('a fix beside the first point, level with it, is on the course and keeps its offset', () => {
	const stations = surveyCourseLine(northLine, [{ runner_id: 'a', fixes: [fix(3, 0)] }]);
	assert.equal(stations[0].runners, 1);
	near(stations[0].median_offset_m, 3, 0.05, 'median at the start');
});

test('stations no runner reached are returned with zero runners and null offsets', () => {
	const stations = surveyCourseLine(northLine, [{ runner_id: 'a', fixes: walk([[0, 0], [0, 50]], 1) }]);
	assert.deepEqual(runners(stations), [1, 1, 1, 1, 1, ...Array.from({ length: 15 }, () => 0)]);
	assert.equal(stations[5].median_offset_m, null);
	assert.equal(stations[5].iqr_m, null);
});

test('a lapped course folds its second lap onto the first, so each lap adds its runners to one row', () => {
	const square: readonly [number, number][] = [
		[0, 0],
		[0, 50],
		[50, 50],
		[50, 0],
		[0, 0],
	];
	const twoLaps = [...square, ...square.slice(1)];
	const stations = surveyCourseLine(
		twoLaps.map(([x, y]) => pos(x, y)),
		[
			{ runner_id: 'lap-one-only', fixes: walk(square, 2) },
			{ runner_id: 'also-lap-one', fixes: walk(square, 2) },
		],
	);
	assert.equal(stations.length, 20, 'the 400 m line folds to the 200 m loop');
	assert.deepEqual(
		stations.map((s) => s.station_m),
		Array.from({ length: 20 }, (_, k) => k * STATION_M),
	);
	for (const s of stations) {
		assert.equal(s.runners, 2, `station ${s.station_m}`);
		if (s.station_m % 50 >= 40) continue;
		near(s.median_offset_m, 2, 0.1, `median at ${s.station_m}`);
	}
});

test('a lead-in run out and back folds the return onto the way out, reading the ground from the outbound side', () => {
	const outAndBack: readonly [number, number][] = [
		[0, 0],
		[0, 100],
		[0, 0],
	];
	const east = walk([[0, 100], [0, 0]], -3);
	const stations = surveyCourseLine(
		outAndBack.map(([x, y]) => pos(x, y)),
		[{ runner_id: 'home', fixes: east }],
	);
	assert.equal(stations.length, 10, 'the return leg has no rows of its own');
	for (const s of stations) {
		assert.equal(s.runners, 1, `station ${s.station_m}`);
		near(s.median_offset_m, 3, 0.1, `east of the line is right of the outbound leg at ${s.station_m}`);
	}
});

test('a station folds only onto ground within FOLD_M; two parallel legs further apart keep their own rows', () => {
	const hairpin: readonly [number, number][] = [
		[0, 0],
		[0, 100],
		[FOLD_M * 4, 100],
		[FOLD_M * 4, 0],
	];
	const stations = surveyCourseLine(
		hairpin.map(([x, y]) => pos(x, y)),
		[{ runner_id: 'a', fixes: walk(hairpin, 0) }],
	);
	assert.equal(stations.length, 22);
});

test('one track per runner: a second track under the same runner id is ignored', () => {
	const stations = surveyCourseLine(northLine, [
		{ runner_id: 'a', fixes: walk(NORTH_200, 1) },
		{ runner_id: 'a', fixes: walk(NORTH_200, 9) },
	]);
	for (const s of stations) {
		assert.equal(s.runners, 1);
		near(s.median_offset_m, 1, 0.05, `median at ${s.station_m}`);
	}
});

test('the median and interquartile range are taken over runners, each runner weighed once however often they fixed', () => {
	const stations = surveyCourseLine(northLine, [
		{ runner_id: 'dense', fixes: walk(NORTH_200, 10, 0.5) },
		{ runner_id: 'b', fixes: walk(NORTH_200, 3, 5) },
		{ runner_id: 'c', fixes: walk(NORTH_200, 1, 5) },
	]);
	for (const s of stations) {
		assert.equal(s.runners, 3);
		near(s.median_offset_m, 3, 0.05, `median at ${s.station_m}`);
		near(s.iqr_m, 4.5, 0.1, `iqr at ${s.station_m}`);
	}
});

test('a line with fewer than two points, a non-finite point or no length surveys nothing', () => {
	assert.deepEqual(surveyCourseLine([], []), []);
	assert.deepEqual(surveyCourseLine([pos(0, 0)], []), []);
	assert.deepEqual(surveyCourseLine([pos(0, 0), pos(0, 0)], []), []);
	assert.deepEqual(surveyCourseLine([pos(0, 0), [Number.NaN, 37.5]], []), []);
});

test('a fix with a non-finite position is skipped rather than thrown on', () => {
	const stations = surveyCourseLine(northLine, [
		{ runner_id: 'a', fixes: [...walk(NORTH_200, 1), { lat: Number.NaN, lng: -77.5 }] },
	]);
	assert.equal(stations[0].runners, 1);
});
