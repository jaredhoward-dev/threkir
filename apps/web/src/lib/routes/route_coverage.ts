/**
 * How much of a saved route a finished run covered, in order: the one measure
 * behind attempts and bests on a route, the times on its segments, and which
 * route an unlinked run is offered (decisions § 3011). TS twin of
 * `packages/core_models/lib/src/route_coverage.dart`; both replay
 * `fixtures/route_coverage_cases.json` (`pnpm gen:route-coverage`).
 *
 * The run's line is replayed through `RouteFollower`, the model that places a
 * runner on a route while they record (decisions § 3006), so a finished run
 * is judged by the rule it was guided by. A stretch of the route counts when
 * two fixes in a row are on the line (within `ON_ROUTE_M`, not held) and the
 * ground between them accounts for the move along it. Stretches run with the
 * line and against it are kept apart, and the larger share is the coverage:
 * a route run backwards is covered, an out-and-back over the same ground is
 * not counted twice. A run is an attempt at the route when it covered enough
 * of it and reached both of its ends, or on a loop came round to where it
 * joined, because an attempt is ranked on the run's whole time against runs
 * that ran it all.
 */

import { lineLat, lineLng, trackLine, type LinePointSource } from '../runs/track_line';
import { haversineM } from '../geo/haversine';
import { ON_ROUTE_M, RouteFollower, RouteLine, type LinePoint } from './route_follow';

/**
 * Bump when a change would score a run differently; the release that ships it
 * re-scores the stored runs (`run_route_coverage.measure_version`).
 */
export const ROUTE_COVERAGE_VERSION = 1;

/**
 * The share of the route a run must cover, between reaching its two ends, to
 * be an attempt at it. The catalogue matcher's rule for a segment without
 * lines: both ends reached, and the ground between them within
 * `GLOBAL_SEGMENT_LENGTH_TOLERANCE` (0.25) of the segment's length.
 */
export const ROUTE_ATTEMPT_MIN_COVERAGE = 0.75;

/**
 * How far the run's length may differ from the route's, as a share of the
 * run, for an unlinked run to be offered that route. The rule the suggestion
 * has always used: a long run that contains the route is not that route.
 */
export const ROUTE_LINK_MAX_LENGTH_RATIO = 0.2;

/**
 * How far beyond the ground between two fixes their positions on the line may
 * be apart and still be one stretch: each fix can sit `ON_ROUTE_M` off it.
 */
const STEP_SLACK_M = 2 * ON_ROUTE_M;

/**
 * Segment projections one replay may spend; a longer run is read every nth
 * fix. A fifth of the follower's own replay budget, because the phone scores
 * up to five candidate routes on its main thread when a recording is saved.
 */
const COVERAGE_BUDGET = 10_000_000;

export interface RouteCoverage {
	/** The route line's length, metres. */
	routeM: number;
	/** Metres of it covered in the direction the run mostly took. */
	coveredM: number;
	/** `coveredM / routeM`, 0..1. */
	fraction: number;
	/** The run covered the line from its end towards its start. */
	reversed: boolean;
	/**
	 * The covered stretches come within `ON_ROUTE_M` of both ends of the line;
	 * on a closed line, the run came round to where it joined.
	 */
	endsReached: boolean;
}

/**
 * Two fixes in a row on the line, and where each sits on it. `fromM` is on
 * the line; on a closed line a step across the place it starts and ends
 * carries on past it, so `toM` may be above the line's length or below zero.
 */
export interface RouteStep {
	fromIdx: number;
	toIdx: number;
	fromM: number;
	toM: number;
}

/**
 * The stretches of `line` a run moved along, in order. `fixes` are the run's
 * line positions; the indices in each step are into it.
 */
export function routeSteps(line: RouteLine, fixes: readonly LinePoint[]): RouteStep[] {
	const steps: RouteStep[] = [];
	const follower = new RouteFollower(line);
	const stride = Math.max(1, Math.ceil((fixes.length * line.segments) / COVERAGE_BUDGET));
	let prevIdx = -1;
	let prevM = 0;
	// Ground run since the last fix read, over every fix between: the fixes a
	// long run skips still say how far the runner went.
	let groundM = 0;
	let read = 0;
	const visit = (i: number) => {
		for (; read < i; read++) groundM += haversineM(fixes[read], fixes[read + 1]);
		const progress = follower.update(fixes[i]);
		if (progress === null) return;
		if (!progress.joined || progress.held || progress.alongM === null) {
			prevIdx = -1;
			groundM = 0;
			return;
		}
		const alongM = progress.alongM;
		if (prevIdx >= 0) {
			let moved = alongM - prevM;
			if (line.closed) {
				if (moved < -line.totalM / 2) moved += line.totalM;
				else if (moved > line.totalM / 2) moved -= line.totalM;
			}
			if (Math.abs(moved) <= groundM + STEP_SLACK_M) {
				steps.push({ fromIdx: prevIdx, toIdx: i, fromM: prevM, toM: prevM + moved });
			}
		}
		prevIdx = i;
		prevM = alongM;
		groundM = 0;
	};
	for (let i = 0; i < fixes.length; i += stride) visit(i);
	if (fixes.length > 0 && (fixes.length - 1) % stride !== 0) visit(fixes.length - 1);
	return steps;
}

/** The spans merged, in order along the line. */
function merged(spans: [number, number][]): [number, number][] {
	spans.sort((a, b) => a[0] - b[0]);
	const out: [number, number][] = [];
	for (const [lo, hi] of spans) {
		const last = out[out.length - 1];
		if (last && lo <= last[1]) last[1] = Math.max(last[1], hi);
		else out.push([lo, hi]);
	}
	return out;
}

/**
 * Whether a run on a closed line came round: it went on past every stretch it
 * missed. A closed line has one end, so a run along its last 300 m to the
 * start, then most of a lap, has been at both sides of that end and still
 * stopped short; what tells it from a detour is that nothing after the stretch
 * it missed was run after it. `steps` are the covered direction's, in order.
 */
function cameRound(
	steps: readonly RouteStep[],
	covered: readonly [number, number][],
	totalM: number,
	reversed: boolean,
): boolean {
	const near = (a: number, b: number) => {
		const d = Math.abs(a - b) % totalM;
		return Math.min(d, totalM - d) <= ON_ROUTE_M;
	};
	return covered.every(([, from], i) => {
		const to = i + 1 < covered.length ? covered[i + 1][0] : covered[0][0] + totalM;
		if (to - from <= ON_ROUTE_M) return true;
		const [before, beyond] = reversed ? [to, from] : [from, to];
		const reachedAt = steps.findIndex((s) => near(s.toM, before));
		return reachedAt >= 0 && steps.slice(reachedAt + 1).some((s) => near(s.fromM, beyond));
	});
}

/** The run's line positions that are positions at all. */
export function coverageFixes<T extends LinePointSource>(track: readonly T[]): T[] {
	return trackLine(track).filter(
		(p) =>
			p !== null &&
			typeof p === 'object' &&
			Number.isFinite(lineLat(p)) &&
			Number.isFinite(lineLng(p)),
	);
}

/**
 * How much of the route the run covered. Null when there is nothing to judge:
 * a route with no line to follow, or a run with under two positions.
 */
export function routeCoverage(
	routePoints: readonly LinePoint[],
	track: readonly LinePointSource[],
): RouteCoverage | null {
	const line = RouteLine.of(routePoints);
	if (line === null) return null;
	const fixes = coverageFixes(track).map((p) => ({ lat: lineLat(p), lng: lineLng(p) }));
	if (fixes.length < 2) return null;
	const forward: [number, number][] = [];
	const backward: [number, number][] = [];
	const totalM = line.totalM;
	const steps = routeSteps(line, fixes);
	for (const s of steps) {
		if (s.toM === s.fromM) continue;
		const spans = s.toM > s.fromM ? forward : backward;
		const lo = Math.min(s.fromM, s.toM);
		const hi = Math.max(s.fromM, s.toM);
		// A step past the place a closed line starts and ends lies on both sides of it.
		if (hi > totalM) spans.push([lo, totalM], [0, hi - totalM]);
		else if (lo < 0) spans.push([lo + totalM, totalM], [0, hi]);
		else spans.push([lo, hi]);
	}
	const length = (spans: [number, number][]) => spans.reduce((sum, [lo, hi]) => sum + (hi - lo), 0);
	const ahead = merged(forward);
	const back = merged(backward);
	const reversed = length(back) > length(ahead);
	const covered = reversed ? back : ahead;
	const coveredM = Math.min(totalM, length(covered));
	const endsReached =
		covered.length > 0 &&
		(line.closed
			? cameRound(
					steps.filter((s) => (reversed ? s.toM < s.fromM : s.toM > s.fromM)),
					covered,
					totalM,
					reversed,
				)
			: covered[0][0] <= ON_ROUTE_M && covered[covered.length - 1][1] >= totalM - ON_ROUTE_M);
	return { routeM: totalM, coveredM, fraction: coveredM / totalM, reversed, endsReached };
}

/**
 * Whether a run with this coverage is an attempt at the route: it reached
 * both ends, or came round a loop, and covered enough of the line between. A recording begun
 * part of the way along, or stopped short, is not, however much it covered.
 */
export function coversRoute(coverage: RouteCoverage | null): boolean {
	return (
		coverage !== null && coverage.endsReached && coverage.fraction >= ROUTE_ATTEMPT_MIN_COVERAGE
	);
}

export interface RouteLinkCandidate {
	waypoints: readonly LinePoint[];
}

/**
 * The candidates an unlinked run can be filed under: each one the run covers
 * as an attempt and is about as long as, most covered first, then nearest in
 * length. None is no suggestion, one is the suggestion, and with two or more
 * the runner is asked which.
 */
export function routesTheRunFits<T extends RouteLinkCandidate>(
	candidates: readonly T[],
	track: readonly LinePointSource[],
	runDistanceM: number,
): T[] {
	if (!(runDistanceM > 0)) return [];
	const fits: { candidate: T; fraction: number; lengthRatio: number; order: number }[] = [];
	for (const [order, candidate] of candidates.entries()) {
		const coverage = routeCoverage(candidate.waypoints, track);
		if (coverage === null || !coversRoute(coverage)) continue;
		const lengthRatio = Math.abs(coverage.routeM - runDistanceM) / runDistanceM;
		if (lengthRatio >= ROUTE_LINK_MAX_LENGTH_RATIO) continue;
		fits.push({ candidate, fraction: coverage.fraction, lengthRatio, order });
	}
	fits.sort((a, b) => b.fraction - a.fraction || a.lengthRatio - b.lengthRatio || a.order - b.order);
	return fits.map((f) => f.candidate);
}
