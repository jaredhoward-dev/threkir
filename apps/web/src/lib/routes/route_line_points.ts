/// A point of a saved route's line. An alias rather than an interface so an
/// array of them is assignable to the `Json` of `routes.waypoints`.
export type RouteLinePoint = { lat: number; lng: number; ele?: number };

/**
 * The points of a route's line as `routes.waypoints` stores them: position and
 * elevation, in order, and nothing else the source carried. An entry without a
 * position, or one flagged off the line (`offTrack`), is not on it. Every web
 * write to `routes.waypoints` goes through this; the database applies the same
 * shape to every writer (`private.route_line_points`, migration
 * 20280215110000).
 */
export function routeLinePoints(points: readonly unknown[]): RouteLinePoint[] {
	const line: RouteLinePoint[] = [];
	for (const p of points) {
		if (p === null || typeof p !== 'object') continue;
		const { lat, lng, ele, offTrack } = p as Record<string, unknown>;
		if (!isFiniteNumber(lat) || !isFiniteNumber(lng) || offTrack === true) continue;
		line.push(isFiniteNumber(ele) ? { lat, lng, ele } : { lat, lng });
	}
	return line;
}

function isFiniteNumber(v: unknown): v is number {
	return typeof v === 'number' && Number.isFinite(v);
}
