import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import {
	canReverseRoute,
	markersOnLine,
	reverseClimbM,
	reverseDropsTimes,
	reverseLine,
	type ReversibleMarker,
} from './route_reverse';
import { RouteFollower, RouteLine } from './route_follow';

interface FixtureMarker {
	id: string;
	at: [number, number];
	position_m: number | null;
	created_at: string;
	meta: unknown;
}
const cases = JSON.parse(
	readFileSync(new URL('../../../../../fixtures/route_reverse_cases.json', import.meta.url), 'utf8'),
) as {
	origin: { lat: number; lng: number };
	climb: {
		key: string;
		climb_m: number | null;
		whole: boolean;
		line: [number, number, number | null][];
		reversed_m: number | null;
	}[];
	markers: {
		key: string;
		line: [number, number][];
		reversed: boolean;
		markers: FixtureMarker[];
		placed: { id: string; position_m: number | null; meta: unknown }[];
		drops_times: boolean;
	}[];
	reversible: {
		points: number;
		official: boolean;
		park_course: boolean | null;
		reversible: boolean;
	}[];
};

const M_PER_DEG = (6_371_000 * Math.PI) / 180;
const toPoint = ([east, north]: [number, number]) => ({
	lat: cases.origin.lat + north / M_PER_DEG,
	lng: cases.origin.lng + east / (M_PER_DEG * Math.cos((cases.origin.lat * Math.PI) / 180)),
});

function placedMarkers(c: (typeof cases.markers)[number]) {
	const own = c.line.map(toPoint);
	const markers = c.markers.map(({ at, ...mk }): ReversibleMarker & { id: string } => ({ ...mk, ...toPoint(at) }));
	return markersOnLine(markers, c.reversed ? reverseLine(own) : own, c.reversed);
}

test('reverseLine turns the line end for end and leaves the saved one alone', () => {
	const line = [{ lat: 1, lng: 1 }, { lat: 2, lng: 2 }, { lat: 3, lng: 3 }];
	const back = reverseLine(line);
	assert.deepEqual(back.map((p) => p.lat), [3, 2, 1]);
	assert.deepEqual(line.map((p) => p.lat), [1, 2, 3]);
	assert.deepEqual(reverseLine(back), line);
});

test('reverseClimbM answers every fixture case', () => {
	for (const c of cases.climb) {
		const line = c.line.map(([lat, lng, ele]) => ({ lat, lng, ele }));
		assert.equal(reverseClimbM(c.climb_m, line, c.whole), c.reversed_m, c.key);
	}
});

test('markersOnLine answers every fixture case', () => {
	for (const c of cases.markers) {
		const got = placedMarkers(c);
		assert.deepEqual(
			got.map(({ id, meta }) => ({ id, meta })),
			c.placed.map(({ id, meta }) => ({ id, meta })),
			c.key,
		);
		c.placed.forEach(({ position_m: want }, i) => {
			const at = got[i].position_m;
			if (want === null || at === null) assert.equal(at, want, c.key);
			else assert.ok(Math.abs(at - want) < 0.1, `${c.key}: ${at} is not ${want}`);
		});
	}
});

test('canReverseRoute answers every fixture case', () => {
	for (const c of cases.reversible) {
		assert.equal(
			canReverseRoute({ points: c.points, official: c.official, parkCourse: c.park_course }),
			c.reversible,
			JSON.stringify(c),
		);
	}
});

test('reverseDropsTimes answers every fixture case', () => {
	for (const c of cases.markers) {
		assert.equal(reverseDropsTimes(c.markers), c.drops_times, c.key);
	}
});

test('markersOnLine leaves the saved markers untouched', () => {
	const marker = { ...toPoint([0, 10]), position_m: 10, created_at: '', meta: { cutoff_elapsed_s: 60 } };
	const before = structuredClone(marker);
	markersOnLine([marker], [toPoint([0, 100]), toPoint([0, 0])], true);
	assert.deepEqual(marker, before);
});

test('a runner setting off down the reversed line is following it forwards', () => {
	const line = [{ lat: 10, lng: 20 }, { lat: 10.01, lng: 20 }, { lat: 10.01, lng: 20.01 }];
	const reversed = RouteLine.of(reverseLine(line));
	assert.ok(reversed);
	const follower = new RouteFollower(reversed);
	for (let i = 0; i <= 40; i++) follower.update({ lat: 10.01, lng: 20.01 - i * 0.0001 });
	assert.equal(follower.progress?.direction, 'forward');
});
