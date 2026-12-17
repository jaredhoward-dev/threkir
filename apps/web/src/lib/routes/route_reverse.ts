/**
 * A saved route run the other way: its line, its climb, its markers and their
 * times, flipped together so no surface can flip one and not another.
 *
 * A view, never a save. The route row keeps its own direction and its id, and
 * a run on the reversed line links to that id: route coverage already counts
 * a run in either direction (decisions § 3011).
 *
 * What does not mirror is dropped rather than guessed (decisions § 3015). A
 * cut-off or a target counted from the start belongs to the route's own
 * direction: the far aid station's "5 h" says nothing about reaching it first.
 * A cut-off given as a time of day is when that place shuts, whichever way it
 * is reached, so it stays with its place.
 *
 * Twin of `apps/mobile_android/lib/route_reverse.dart`, held to
 * `fixtures/route_reverse_cases.json`.
 */

import { haversineM } from '../geo/haversine';
import { RouteLine } from './route_follow';
import { parseCutoff, parseTarget, sortMarkers, type MarkerLike } from './route_markers';

export interface ReverseLinePoint {
	lat: number;
	lng: number;
	ele?: number | null;
}

export interface ReversibleMarker extends MarkerLike {
	lat: number;
	lng: number;
	meta?: unknown;
}

/** Ends this close are one place, as in the route follower's `CLOSED_GAP_M`. */
const CLOSED_GAP_M = 50;

/** Two passes this close in distance from a marker are equally its place. */
const SAME_PLACE_M = 5;

/** The line from its far end. The points are the same objects, the array is new. */
export function reverseLine<T>(line: readonly T[]): T[] {
	return [...line].reverse();
}

/**
 * The climb of the route run backwards: the descent of the route as saved.
 *
 * Stated from the stored climb and the line's two ends, as `routeElevation`
 * states the descent, because the points are thinner than the data the climb
 * was measured on. A line that ends where it began climbs the same both ways.
 * Null when neither says.
 *
 * `whole` is whether the line is the route's own from end to end. A viewer who
 * is not the owner may be shown one with a private stretch left out, whose
 * ends are not the route's: their heights then say nothing about its climb.
 */
export function reverseClimbM(
	climbM: number | null | undefined,
	line: readonly ReverseLinePoint[],
	whole: boolean,
): number | null {
	if (climbM == null || !Number.isFinite(climbM) || line.length < 2) return null;
	const first = line[0];
	const last = line[line.length - 1];
	const from = first.ele;
	const to = last.ele;
	if (whole && from != null && to != null && Number.isFinite(from) && Number.isFinite(to)) {
		const climb = climbM - (to - from);
		return climb >= 0 ? climb : null;
	}
	return haversineM(first, last) <= CLOSED_GAP_M ? climbM : null;
}

/** A marker's extras without the times that only hold in the route's own direction. */
export function reverseMarkerMeta(meta: unknown): Record<string, unknown> {
	if (meta == null || typeof meta !== 'object' || Array.isArray(meta)) return {};
	const out = { ...(meta as Record<string, unknown>) };
	delete out.cutoff_elapsed_s;
	delete out.target_elapsed_s;
	delete out.target_clock;
	return out;
}

/**
 * How far along `line` a marker is. The server's `position_m` while it fits
 * the line being shown; otherwise the nearest point of that line, and where the
 * line passes the marker twice, the pass nearer the server's figure. `position_m` is measured on the whole
 * route, so on a line with a private stretch left out it is off by however
 * much is hidden, and showing it would say how much that is.
 */
function alongM(marker: ReversibleMarker, line: RouteLine): number | null {
	const stored = marker.position_m;
	if (stored == null) return null;
	let found = line.nearest(marker);
	// The server measures on the spheroid, which is up to 0.5% longer.
	const slackM = SAME_PLACE_M + stored * 0.005;
	if (haversineM(line.pointAt(stored), marker) <= found.offM + slackM) {
		return Math.min(stored, line.totalM);
	}
	const asNearM = found.offM + SAME_PLACE_M;
	for (const pass of line.passes(marker)) {
		if (
			pass.offM <= asNearM &&
			Math.abs(pass.alongM - stored) < Math.abs(found.alongM - stored)
		) {
			found = pass;
		}
	}
	return found.alongM;
}

/**
 * The markers in the order they are met on `shownLine`, each measured from its
 * start. `reversed` says the line is the route run the other way, which also
 * leaves out the times that only hold in the route's own direction. A marker
 * with no position keeps none, and on a line too short to measure none has one.
 */
export function markersOnLine<T extends ReversibleMarker>(
	markers: readonly T[],
	shownLine: readonly { lat: number; lng: number }[],
	reversed: boolean,
): T[] {
	const line = RouteLine.of(reversed ? reverseLine(shownLine) : shownLine);
	return sortMarkers(
		markers.map((mk) => {
			const at = line ? alongM(mk, line) : null;
			return {
				...mk,
				position_m: at == null || !line ? null : reversed ? line.totalM - at : at,
				...(reversed ? { meta: reverseMarkerMeta(mk.meta) } : {}),
			};
		}),
	);
}

/** Whether reversing leaves any marker's time out, so the page can say so. */
export function reverseDropsTimes(markers: readonly { meta?: unknown }[]): boolean {
	return markers.some(
		(mk) => parseCutoff(mk.meta)?.elapsedS !== undefined || parseTarget(mk.meta) !== null,
	);
}

/**
 * Whether a route can be shown and run the other way. A park course is timed
 * from its start line to its finish line, so it has one direction; until that
 * is known of an official route (`parkCourse` null), it may be one.
 */
export function canReverseRoute(route: {
	points: number;
	official: boolean;
	parkCourse: boolean | null;
}): boolean {
	return route.points >= 2 && (!route.official || route.parkCourse === false);
}
