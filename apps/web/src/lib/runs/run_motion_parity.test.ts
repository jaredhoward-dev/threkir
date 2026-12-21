// The fixture the job worker's port of moving time and the split table is
// checked against (apps/job_worker/internal/run_motion_parity_test.go,
// decisions § 3123): the stored figures must be the ones the run page shows.
// This side proves the fixture's expectations are still the web helper's own
// output, so a change to run_stats.ts fails here until the fixture is
// regenerated (UPDATE_RUN_MOTION_FIXTURE=1) and the Go port then fails until
// it follows.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync, writeFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { computeRealSplits, movingTimeSeconds, splitAxisTotalMetres } from './run_stats';
import type { TrackPoint } from '../types';

const FIXTURE = resolve(
	import.meta.dirname,
	'../../../../job_worker/internal/testdata/run_motion_parity.json'
);
const MILE_M = 1609.344;
const T0 = Date.UTC(2026, 0, 10, 8, 0, 0);
const LAT_M = 111_194.9266;

interface Case {
	name: string;
	source: string;
	distance_m: number | null;
	track: TrackPoint[];
}

function iso(s: number): string {
	return new Date(T0 + Math.round(s * 1000)).toISOString();
}

// Northward along a meridian; `steps` is [seconds, metres moved] per fix.
function walk(steps: [number, number][], extra?: (i: number, metres: number) => Partial<TrackPoint>): TrackPoint[] {
	let t = 0;
	let m = 0;
	const out: TrackPoint[] = [{ lat: 40, lng: -105, ts: iso(0), ...(extra?.(0, 0) ?? {}) } as TrackPoint];
	steps.forEach(([dt, dm], k) => {
		t += dt;
		m += dm;
		out.push({ lat: 40 + m / LAT_M, lng: -105, ts: iso(t), ...(extra?.(k + 1, m) ?? {}) } as TrackPoint);
	});
	return out;
}

function repeat(n: number, step: [number, number]): [number, number][] {
	return Array.from({ length: n }, () => step);
}

function buildCases(): Case[] {
	const jitter = (n: number): [number, number][] =>
		Array.from({ length: n }, (_, i) => [5, i % 2 === 0 ? 2 : -2] as [number, number]);
	const steadyWithStops = walk([
		...repeat(220, [5, 15.2]),
		...jitter(24),
		...repeat(200, [5, 14.1]),
		...jitter(30),
	], (i, m) => ({ ele: 1600 + 25 * Math.sin(m / 700) + (i % 3) }));

	let dist = 0;
	const distMTrack = walk(
		[...repeat(300, [3, 9.3]), ...repeat(40, [3, 0]), ...repeat(260, [3, 8.7]), ...repeat(20, [3, 0])],
		(i, m) => {
			if (i > 0) dist = m * 0.997;
			return {
				distM: dist,
				baroEle: 300 + m / 90,
				ele: 280 + ((i * 7) % 11),
				offTrack: i % 97 === 5,
			};
		}
	);

	const gappy = walk(
		[...repeat(60, [4, 12]), [900, 3100], ...repeat(80, [4, 11.5])],
		(i, m) => ({ distM: m, ele: i < 20 ? undefined : 50 + m / 200 })
	);

	const untimed = walk(repeat(50, [5, 14])).map((p) => ({ lat: p.lat, lng: p.lng }) as TrackPoint);

	const smoothed = walk(repeat(500, [2, 6.1]), (i) => ({
		smoothedLat: undefined,
		smoothedLng: undefined,
		...(i % 2 === 0 ? {} : { lng: -105 + 0.00002 }),
	})).map((p, i) => {
		const q = { ...p, smoothedLat: p.lat, smoothedLng: -105 } as TrackPoint;
		if (i === 0) delete (q as { ts?: string }).ts;
		return q;
	});

	const short = walk(repeat(8, [5, 4]));

	return [
		{ name: 'positions with a mid-run stop and a still finish', source: 'app', distance_m: 6000, track: steadyWithStops },
		{ name: 'recorder distM, barometer, off-track fixes, stops', source: 'watch', distance_m: 5070, track: distMTrack },
		{ name: 'import with a long signal gap', source: 'strava', distance_m: 8000, track: gappy },
		{ name: 'no timestamps', source: 'app', distance_m: 700, track: untimed },
		{ name: 'smoothed positions, first fix untimed', source: 'app', distance_m: 3050, track: smoothed },
		{ name: 'shorter than the split tail floor', source: 'app', distance_m: 32, track: short },
	];
}

function expected(c: Case) {
	const total = splitAxisTotalMetres(c.source, c.distance_m);
	const timed = c.track.some((p, i) => {
		if (i === 0) return false;
		const a = c.track[i - 1].ts;
		const b = p.ts;
		return !!a && !!b && Date.parse(b) - Date.parse(a) > 0;
	});
	const shape = (s: ReturnType<typeof computeRealSplits>[number]) => ({
		n: s.km,
		distance_m: s.distance_m,
		pace_s_per_km: s.pace_s,
		elevation_m: s.elevation_m === null ? null : s.elevation_m + 0,
	});
	return {
		moving_time_s: timed ? movingTimeSeconds(c.track) : null,
		splits_km: computeRealSplits(c.track, 1000, total).map(shape),
		splits_mi: computeRealSplits(c.track, MILE_M, total).map(shape),
	};
}

test('the run_motion parity fixture is the web helper output', () => {
	const cases = buildCases().map((c) => ({ ...c, expected: expected(c) }));
	const text = JSON.stringify({ cases }, null, 1) + '\n';
	if (process.env.UPDATE_RUN_MOTION_FIXTURE === '1') writeFileSync(FIXTURE, text);
	assert.equal(readFileSync(FIXTURE, 'utf8'), text);
});

test('the fixture exercises splits, stops and the null cases', () => {
	const cases = buildCases().map((c) => ({ c, e: expected(c) }));
	const by = (name: string) => cases.find((x) => x.c.name === name)!.e;
	const stops = by('positions with a mid-run stop and a still finish');
	assert.ok(stops.splits_km.length >= 6);
	assert.ok(stops.moving_time_s! < Date.parse(cases[0].c.track.at(-1)!.ts!) / 1000 - T0 / 1000 - 200);
	assert.equal(by('no timestamps').moving_time_s, null);
	assert.deepEqual(by('no timestamps').splits_km, []);
	assert.deepEqual(by('shorter than the split tail floor').splits_km, []);
	assert.ok(by('import with a long signal gap').splits_mi.length >= 3);
	assert.ok(cases.some((x) => x.e.splits_km.some((s) => s.elevation_m === null)));
	assert.ok(cases.some((x) => x.e.splits_km.some((s) => s.elevation_m !== null)));
});
