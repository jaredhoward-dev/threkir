// The walk from where a runner arrives to a park course's start line, read
// from `park_courses.walk_in` (issue #1584). Web only so far; the phone's
// course page will need the same reading, and this becomes a parity pair then.

export interface CourseWalkIn {
	/** From where the runner arrives to the start line, as `[lng, lat]`. */
	line: [number, number][];
	distanceM: number;
	/** The public car park the walk begins at, when one is known. */
	carPark: { lat: number; lng: number } | null;
	/** Where directions should end: the car park, else where the trail begins. */
	arriveAt: { lat: number; lng: number };
}

const isNumber = (v: unknown): v is number => typeof v === 'number' && Number.isFinite(v);
const inRange = (lat: unknown, lng: unknown): boolean =>
	isNumber(lat) && isNumber(lng) && Math.abs(lat) <= 90 && Math.abs(lng) <= 180;

/**
 * The stored walk, or null when the course has none or the value is not one:
 * a page that cannot read the walk shows the course as it did before.
 */
export function parseWalkIn(raw: unknown): CourseWalkIn | null {
	if (raw === null || typeof raw !== 'object' || Array.isArray(raw)) return null;
	const { line, distance_m: distanceM, car_park: lot } = raw as Record<string, unknown>;
	if (!Array.isArray(line) || line.length < 2) return null;
	if (!line.every((p) => Array.isArray(p) && p.length === 2 && inRange(p[1], p[0]))) return null;
	if (!isNumber(distanceM) || distanceM <= 0) return null;
	const points = line.map((p) => [p[0], p[1]] as [number, number]);
	let carPark: CourseWalkIn['carPark'] = null;
	if (lot !== null && lot !== undefined) {
		if (typeof lot !== 'object') return null;
		const { lat, lng } = lot as Record<string, unknown>;
		if (!isNumber(lat) || !isNumber(lng) || !inRange(lat, lng)) return null;
		carPark = { lat, lng };
	}
	return {
		line: points,
		distanceM,
		carPark,
		arriveAt: carPark ?? { lat: points[0][1], lng: points[0][0] },
	};
}

export interface WalkBounds {
	south: number;
	west: number;
	north: number;
	east: number;
}

/** `bounds` grown to hold the walk, so a whole-course view shows the way in too. */
export function boundsWithWalk(bounds: WalkBounds, line: readonly [number, number][]): WalkBounds {
	return line.reduce(
		(b, [lng, lat]) => ({
			south: Math.min(b.south, lat),
			west: Math.min(b.west, lng),
			north: Math.max(b.north, lat),
			east: Math.max(b.east, lng),
		}),
		bounds,
	);
}
