import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import {
	reverseClimbM,
	reverseDropsTimes,
	reverseLine,
	reverseMarkers,
	type ReversibleMarker,
} from './route_reverse';
import { RouteFollower, RouteLine } from './route_follow';

interface FixtureMarker extends ReversibleMarker {
	id: string;
}
const cases = JSON.parse(
	readFileSync(new URL('../../../../../fixtures/route_reverse_cases.json', import.meta.url), 'utf8'),
) as {
	climb: {
		key: string;
		climb_m: number | null;
		line: [number, number, number | null][];
		reversed_m: number | null;
	}[];
	markers: {
		key: string;
		line_length_m: number;
		markers: FixtureMarker[];
		reversed: { id: string; position_m: number | null; meta: unknown }[];
		drops_times: boolean;
	}[];
};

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
		assert.equal(reverseClimbM(c.climb_m, line), c.reversed_m, c.key);
	}
});

test('reverseMarkers answers every fixture case', () => {
	for (const c of cases.markers) {
		const got = reverseMarkers(c.markers, c.line_length_m);
		assert.deepEqual(
			got.map(({ id, position_m, meta }) => ({ id, position_m, meta })),
			c.reversed,
			c.key,
		);
	}
});

test('reverseDropsTimes answers every fixture case', () => {
	for (const c of cases.markers) {
		assert.equal(reverseDropsTimes(c.markers), c.drops_times, c.key);
	}
});

test('reverseMarkers leaves the saved markers untouched', () => {
	const marker = { position_m: 10, created_at: '', meta: { cutoff_elapsed_s: 60 } };
	reverseMarkers([marker], 100);
	assert.deepEqual(marker, { position_m: 10, created_at: '', meta: { cutoff_elapsed_s: 60 } });
});

test('a runner setting off down the reversed line is following it forwards', () => {
	const line = [{ lat: 10, lng: 20 }, { lat: 10.01, lng: 20 }, { lat: 10.01, lng: 20.01 }];
	const reversed = RouteLine.of(reverseLine(line));
	assert.ok(reversed);
	const follower = new RouteFollower(reversed);
	for (let i = 0; i <= 40; i++) follower.update({ lat: 10.01, lng: 20.01 - i * 0.0001 });
	assert.equal(follower.progress?.direction, 'forward');
});
