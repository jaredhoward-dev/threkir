/**
 * Pure slippy-map tile choice for offline tile packs. TS twin of
 * `apps/mobile_android/lib/tile_pack.dart` — keep the two in lockstep
 * (algorithm, edge cases, test counts).
 *
 * The actual tile fetch + disk write lives mobile-side in
 * `offline_tile_pack.dart`; this pure layer just turns a route's line into the
 * `{z,x,y}` tiles along it, and caps the count so a huge route can't blow up
 * disk (decisions §170). The web side exists for testability and a future
 * "download size" preview if web ever offers pack management.
 */
export interface TilePoint {
	lat: number;
	lng: number;
}

export interface TileCoord {
	z: number;
	x: number;
	y: number;
}

/// Street detail. Deeper maps enlarge these tiles rather than store their own:
/// each further zoom would double the tiles taken from the provider.
export const PACK_MAX_ZOOM = 16;
/// The zoom every pack goes down to. A route too long to fit the screen here
/// goes lower, to the zoom that shows all of it.
export const PACK_MIN_ZOOM = 12;
/// Per-pack hard ceiling. Guards against a pathological line silently
/// downloading gigabytes.
export const MAX_TILES_PER_PACK = 5000;

/// Web Mercator latitude limit — tiles are undefined beyond this.
const MAX_MERCATOR_LAT = 85.05112878;

/// How far each side of the line is covered, in tiles of that zoom. At zoom 16
/// half a tile is 150 to 300 m, room to leave the route and still see where you
/// are; the shallower zooms only have to fill in behind it.
const marginAt = (z: number): number => (z === PACK_MAX_ZOOM ? 0.5 : 0.25);

/**
 * Every tile within the margin of `line`, shallowest zoom first so a download
 * that stops early still covers the whole route. Throws once the count passes
 * `maxTiles`, and for a point that is not finite.
 */
export function tilesForRoute(line: TilePoint[], maxTiles = MAX_TILES_PER_PACK): TileCoord[] {
	const points = worldPoints(line);
	const tiles: TileCoord[] = [];
	for (let z = lowestZoom(points); z <= PACK_MAX_ZOOM; z++) {
		tiles.push(...tilesAlong(points, z, maxTiles - tiles.length));
	}
	return tiles;
}

interface WorldPoint {
	x: number;
	y: number;
}

/// The line on a world one unit across, unrolled so a step over the
/// antimeridian is a short step and not a trip round the planet.
function worldPoints(line: TilePoint[]): WorldPoint[] {
	const out: WorldPoint[] = [];
	for (const { lat, lng } of line) {
		if (!Number.isFinite(lat) || !Number.isFinite(lng)) {
			throw new Error(`route point is not finite: ${lat}, ${lng}`);
		}
		let x = (lng + 180) / 360;
		const prev = out[out.length - 1];
		if (prev) x -= Math.floor(x - prev.x + 0.5);
		const rad = (Math.min(MAX_MERCATOR_LAT, Math.max(-MAX_MERCATOR_LAT, lat)) * Math.PI) / 180;
		const y = (1 - Math.log(Math.tan(rad) + 1 / Math.cos(rad)) / Math.PI) / 2;
		out.push({ x, y });
	}
	return out;
}

function lowestZoom(points: WorldPoint[]): number {
	let minX = Infinity;
	let maxX = -Infinity;
	let minY = Infinity;
	let maxY = -Infinity;
	for (const p of points) {
		minX = Math.min(minX, p.x);
		maxX = Math.max(maxX, p.x);
		minY = Math.min(minY, p.y);
		maxY = Math.max(maxY, p.y);
	}
	const span = Math.max(maxX - minX, maxY - minY);
	let z = PACK_MIN_ZOOM;
	while (z > 0 && span * 2 ** z > 1) z--;
	return z;
}

function tilesAlong(points: WorldPoint[], z: number, budget: number): TileCoord[] {
	const n = 2 ** z;
	const margin = marginAt(z);
	const seen = new Set<number>();
	const tiles: TileCoord[] = [];
	let lastX0 = NaN;
	let lastX1 = NaN;
	let lastY0 = NaN;
	let lastY1 = NaN;
	for (let i = 0; i < points.length; i++) {
		const to = points[i];
		const from = points[Math.max(0, i - 1)];
		const steps = Math.max(
			1,
			Math.ceil(Math.max(Math.abs(to.x - from.x), Math.abs(to.y - from.y)) * n * 4),
		);
		for (let s = 1; s <= steps; s++) {
			const x = (from.x + ((to.x - from.x) * s) / steps) * n;
			const y = (from.y + ((to.y - from.y) * s) / steps) * n;
			const x0 = Math.floor(x - margin);
			const x1 = Math.floor(x + margin);
			const y0 = Math.max(0, Math.floor(y - margin));
			const y1 = Math.min(n - 1, Math.floor(y + margin));
			if (x0 === lastX0 && x1 === lastX1 && y0 === lastY0 && y1 === lastY1) continue;
			lastX0 = x0;
			lastX1 = x1;
			lastY0 = y0;
			lastY1 = y1;
			for (let tx = x0; tx <= x1; tx++) {
				const wrapped = ((tx % n) + n) % n;
				for (let ty = y0; ty <= y1; ty++) {
					const key = wrapped * n + ty;
					if (seen.has(key)) continue;
					if (seen.size >= budget) {
						throw new Error(`tile pack would need more than its cap, reached at zoom ${z}`);
					}
					seen.add(key);
					tiles.push({ z, x: wrapped, y: ty });
				}
			}
		}
	}
	return tiles;
}
