/**
 * The time a run took over each slice of the route it is linked to, read off
 * the run's position on the route line (decisions § 3011). A slice is timed
 * only when the run moved along all of it without leaving the line, so a late
 * start or a detour earns no time for a stretch it did not run; the fastest
 * such pass is the effort, as a loop's fastest lap is in the catalogue
 * matcher. Slices are timed in the route's own direction only.
 *
 * Run by the `segment-match` Edge Function, the one writer of
 * `segment_efforts`. No client times a slice, so there is no Dart twin.
 */

import { haversineM } from '../geo/haversine';
import { lineLat, lineLng } from '../runs/track_line';
import { coverageFixes, routeSteps } from './route_coverage';
import { RouteLine, type LinePoint } from './route_follow';

/**
 * How far past a slice's start the recording's first fix, or short of its end
 * the last, may sit and still time it: the catalogue matcher's reach at
 * either end of a recording (`COURSE_GATE_BOX_DEPTH_M` plus
 * `GLOBAL_SEGMENT_BOX_SLACK_M`).
 */
export const ROUTE_SLICE_END_REACH_M = 15;

export interface RouteSlice {
	startM: number;
	endM: number;
}

export interface RouteSliceEffort {
	timeSeconds: number;
	/** ISO instant the run passed the slice's start. */
	startedAt: string;
}

export interface TimedFix {
	lat: number;
	lng: number;
	smoothedLat?: number | null;
	smoothedLng?: number | null;
	ts?: string | null;
}

function medianStepM(fixes: readonly LinePoint[]): number | null {
	const steps: number[] = [];
	for (let i = 1; i < fixes.length; i++) {
		const d = haversineM(fixes[i - 1], fixes[i]);
		if (d > 0) steps.push(d);
	}
	if (steps.length === 0) return null;
	steps.sort((a, b) => a - b);
	return steps[Math.floor(steps.length / 2)];
}

/**
 * One result per slice, null where the slice starts before the line does,
 * where the run did not run the whole slice on the
 * line, carries no timestamps there, or is sampled too coarsely to place the
 * crossings (median step over a fifth of the slice, decisions § 37).
 */
export function routeSliceEfforts(
	routePoints: readonly LinePoint[],
	track: readonly TimedFix[],
	slices: readonly RouteSlice[],
): (RouteSliceEffort | null)[] {
	const out: (RouteSliceEffort | null)[] = new Array(slices.length).fill(null);
	const line = RouteLine.of(routePoints);
	if (line === null || slices.length === 0) return out;
	const timed = coverageFixes(track);
	if (timed.length < 2) return out;
	const fixes = timed.map((p) => ({ lat: lineLat(p), lng: lineLng(p) }));
	const ms = timed.map((p) => (p.ts ? Date.parse(p.ts) : NaN));
	const steps = routeSteps(line, fixes);
	const median = medianStepM(fixes);
	if (steps.length === 0 || median === null) return out;

	const lastIdx = fixes.length - 1;
	const pending: number[] = new Array(slices.length).fill(NaN);
	const best: number[] = new Array(slices.length).fill(Infinity);
	const bestStart: number[] = new Array(slices.length).fill(NaN);
	const usable = slices.map((s) => s.startM >= 0 && s.endM > s.startM && median <= (s.endM - s.startM) / 5);
	const finish = (k: number, atMs: number) => {
		const elapsed = (atMs - pending[k]) / 1000;
		if (elapsed > 0 && elapsed < best[k]) {
			best[k] = elapsed;
			bestStart[k] = pending[k];
		}
		pending[k] = NaN;
	};

	// Where a stretch of steps ends short of a slice's end, or begins just past
	// its start, at an end of the recording or of the line itself.
	const closeChain = (toIdx: number, toM: number) => {
		const at = ms[toIdx];
		for (let k = 0; k < slices.length; k++) {
			if (Number.isNaN(pending[k])) continue;
			const short = slices[k].endM - toM;
			const atAnEnd = toIdx === lastIdx || line.totalM - slices[k].endM <= ROUTE_SLICE_END_REACH_M;
			if (!Number.isNaN(at) && atAnEnd && short > 0 && short <= ROUTE_SLICE_END_REACH_M) finish(k, at);
			else pending[k] = NaN;
		}
	};
	const openChain = (fromIdx: number, fromM: number) => {
		const at = ms[fromIdx];
		if (Number.isNaN(at)) return;
		for (let k = 0; k < slices.length; k++) {
			const past = fromM - slices[k].startM;
			const atAnEnd = fromIdx === 0 || slices[k].startM <= ROUTE_SLICE_END_REACH_M;
			if (usable[k] && atAnEnd && past > 0 && past <= ROUTE_SLICE_END_REACH_M) pending[k] = at;
		}
	};

	const onLine = (m: number) => (m > line.totalM ? m - line.totalM : m < 0 ? m + line.totalM : m);
	let prev: (typeof steps)[number] | null = null;
	for (const step of steps) {
		const t0 = ms[step.fromIdx];
		const t1 = ms[step.toIdx];
		const timedStep = !Number.isNaN(t0) && !Number.isNaN(t1);
		if (prev === null || step.fromIdx !== prev.toIdx) {
			if (prev !== null) closeChain(prev.toIdx, onLine(prev.toM));
			openChain(step.fromIdx, step.fromM);
		}
		prev = step;
		const span = step.toM - step.fromM;
		const at = (m: number) => (timedStep ? t0 + ((t1 - t0) * (m - step.fromM)) / span : NaN);
		// A step across the place a closed line starts and ends passes the
		// slice ends of the next lap too, a line's length further on.
		const laps = span > 0 && step.toM > line.totalM ? [0, line.totalM] : [0];
		for (let k = 0; k < slices.length; k++) {
			if (!usable[k]) continue;
			if (span <= 0) {
				if (step.toM < slices[k].startM) pending[k] = NaN;
				continue;
			}
			for (const lap of laps) {
				const startM = slices[k].startM + lap;
				const endM = slices[k].endM + lap;
				if (!Number.isNaN(pending[k]) && step.fromM < endM && endM <= step.toM) {
					if (timedStep) finish(k, at(endM));
					else pending[k] = NaN;
				}
				if (step.fromM <= startM && startM < step.toM) pending[k] = at(startM);
			}
		}
	}
	if (prev !== null) closeChain(prev.toIdx, onLine(prev.toM));

	for (let k = 0; k < slices.length; k++) {
		if (best[k] === Infinity) continue;
		out[k] = { timeSeconds: best[k], startedAt: new Date(bestStart[k]).toISOString() };
	}
	return out;
}
