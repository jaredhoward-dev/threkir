/**
 * Pure geometry helpers for displaying a planned polyline. TS twin
 * of `apps/mobile_android/lib/route_geometry.dart` — kept in lockstep
 * so the route-detail scrubber renders identical positions on both
 * platforms. Add to the parity-pair list in CLAUDE.md if you grow
 * this module.
 */
import { lonDeltaDeg, wrapLonDeg } from './geo';
import { haversineMetres } from '../runs/run_stats';

export interface RouteWaypoint {
	lat: number;
	lng: number;
	elevation_m?: number | null;
}

/**
 * Interpolate the position along `waypoints` at the given normalized
 * `fraction` (0.0 = start, 1.0 = end). Returns null when the polyline
 * is too short to interpolate (`< 2` waypoints) or `fraction` is not
 * finite (NaN / ±Infinity) — clamping a non-finite fraction would
 * propagate NaN into the returned lat/lng.
 *
 * Distance-weighted — a long segment between two waypoints takes
 * proportionally more of the scrubber's range than a short segment,
 * so dragging at constant speed feels like dragging the runner at a
 * constant pace along the route.
 *
 * Used by the route-detail page's scrubber slider: the slider emits
 * a 0..1 value as the user drags from start to finish, this helper
 * produces the lat/lng to render the "runner" pulse on the map.
 */
export function interpolateAlongRoute(
	waypoints: RouteWaypoint[],
	fraction: number,
): RouteWaypoint | null {
	if (waypoints.length < 2) return null;
	if (!Number.isFinite(fraction)) return null;
	const f = Math.min(1, Math.max(0, fraction));
	const totalLen = cumulativeLengthM(waypoints);
	if (totalLen <= 0) {
		// Degenerate — all coincident. Snap to start.
		return waypoints[0];
	}
	const target = totalLen * f;
	let seen = 0;
	for (let i = 1; i < waypoints.length; i++) {
		const a = waypoints[i - 1];
		const b = waypoints[i];
		const segLen = haversineMetres(a.lat, a.lng, b.lat, b.lng);
		if (segLen <= 0) continue;
		const segEnd = seen + segLen;
		if (target <= segEnd || i === waypoints.length - 1) {
			const localT = Math.min(1, Math.max(0, (target - seen) / segLen));
			return {
				lat: a.lat + (b.lat - a.lat) * localT,
				lng: wrapLonDeg(a.lng + lonDeltaDeg(a.lng, b.lng) * localT),
				elevation_m: lerpNullable(
					a.elevation_m ?? null,
					b.elevation_m ?? null,
					localT,
				),
			};
		}
		seen = segEnd;
	}
	return waypoints[waypoints.length - 1];
}

/**
 * Total polyline length in metres via cumulative haversine. Cheap
 * O(n) — matches the recorder + run-stats helpers elsewhere in the
 * app.
 */
export function polylineLengthMetres(waypoints: RouteWaypoint[]): number {
	return cumulativeLengthM(waypoints);
}

/**
 * The point `distanceM` metres along the polyline — the "place this
 * course marker at mile 5" input path, an alternative to a map tap or a
 * typed lat/lng. `distanceM` is CLAMPED to [0, routeLength] so a value
 * past the finish snaps to the last waypoint rather than returning null.
 * Returns null only when there is no line to place on: `< 2` waypoints,
 * a zero-length (all-coincident) polyline, or a non-finite `distanceM`.
 *
 * Thin wrapper over polylineLengthMetres + the fraction-based
 * interpolateAlongRoute — fraction = clampedMetres / totalLength — so
 * the along-route position math stays in one place.
 */
export function markerPointAtDistance(
	waypoints: RouteWaypoint[],
	distanceM: number,
): RouteWaypoint | null {
	if (waypoints.length < 2) return null;
	if (!Number.isFinite(distanceM)) return null;
	const totalLen = polylineLengthMetres(waypoints);
	if (totalLen <= 0) return null;
	const clamped = Math.min(totalLen, Math.max(0, distanceM));
	return interpolateAlongRoute(waypoints, clamped / totalLen);
}

function cumulativeLengthM(waypoints: RouteWaypoint[]): number {
	let total = 0;
	for (let i = 1; i < waypoints.length; i++) {
		const a = waypoints[i - 1];
		const b = waypoints[i];
		total += haversineMetres(a.lat, a.lng, b.lat, b.lng);
	}
	return total;
}

function lerpNullable(
	a: number | null,
	b: number | null,
	t: number,
): number | null {
	if (a === null && b === null) return null;
	if (a === null) return b;
	if (b === null) return a;
	return a + (b - a) * t;
}
