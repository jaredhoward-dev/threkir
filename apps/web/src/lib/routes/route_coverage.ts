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
 * not counted twice.
 */

import { lineLat, lineLng, trackLine, type LinePointSource } from '../runs/track_line';
import { ON_ROUTE_M, RouteFollower, RouteLine, metresBetween, type LinePoint } from './route_follow';

/**
 * Bump when a change would score a run differently; the release that ships it
 * re-scores the stored runs (`run_route_coverage.measure_version`).
 */
export const ROUTE_COVERAGE_VERSION = 1;

/**
 * The share of the route a run must cover to be an attempt at it. One minus
 * the catalogue matcher's `GLOBAL_SEGMENT_LENGTH_TOLERANCE` (0.25): a
 * catalogue effort must cover at least three quarters of its segment's
 * length, and a route asks the same.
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

/** Segment projections one replay may spend; a longer run is read every nth fix. */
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
}

/** Two fixes in a row on the line, and where each sits on it. */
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
	let prevFix: LinePoint | null = null;
	const visit = (i: number) => {
		const fix = fixes[i];
		const progress = follower.update(fix);
		if (progress === null) return;
		const on = progress.joined && !progress.held && progress.alongM !== null;
		if (!on) {
			prevIdx = -1;
			prevFix = fix;
			return;
		}
		const alongM = progress.alongM as number;
		if (prevIdx >= 0 && prevFix !== null) {
			const groundM = metresBetween(prevFix, fix);
			if (Math.abs(alongM - prevM) <= groundM + STEP_SLACK_M) {
				steps.push({ fromIdx: prevIdx, toIdx: i, fromM: prevM, toM: alongM });
			}
		}
		prevIdx = i;
		prevM = alongM;
		prevFix = fix;
	};
	for (let i = 0; i < fixes.length; i += stride) visit(i);
	if (fixes.length > 0 && (fixes.length - 1) % stride !== 0) visit(fixes.length - 1);
	return steps;
}

function unionM(spans: [number, number][]): number {
	spans.sort((a, b) => a[0] - b[0]);
	let total = 0;
	let end = -Infinity;
	for (const [lo, hi] of spans) {
		if (hi <= end) continue;
		total += hi - Math.max(lo, end);
		end = hi;
	}
	return total;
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
	for (const s of routeSteps(line, fixes)) {
		if (s.toM > s.fromM) forward.push([s.fromM, s.toM]);
		else if (s.toM < s.fromM) backward.push([s.toM, s.fromM]);
	}
	const forwardM = unionM(forward);
	const backwardM = unionM(backward);
	const reversed = backwardM > forwardM;
	const coveredM = Math.min(line.totalM, reversed ? backwardM : forwardM);
	return { routeM: line.totalM, coveredM, fraction: coveredM / line.totalM, reversed };
}

/** Whether a run with this coverage is an attempt at the route. */
export function coversRoute(coverage: RouteCoverage | null): boolean {
	return coverage !== null && coverage.fraction >= ROUTE_ATTEMPT_MIN_COVERAGE;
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
