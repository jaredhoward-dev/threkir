// Parks on a map: where each park's marker sits, which markers a map view
// holds, how the markers group by place and what a tap on a group fits, and
// the light course preview the park lists read in place of a course's whole
// line. Pure.
//
// Parity pair with apps/mobile_android/lib/park_map.dart for
// parkMarkerPoint, parseCoursePreview and coursePreviewExtent (markerCases
// and previewCases of fixtures/park_map_cases.json); the rest is web-only
// since the phone's parks map moved onto Explore.

export interface LatLng {
	lat: number;
	lng: number;
}

export interface MapBounds {
	south: number;
	west: number;
	north: number;
	east: number;
}

function usable(lat: number | null | undefined, lng: number | null | undefined): lat is number {
	return (
		typeof lat === 'number' &&
		typeof lng === 'number' &&
		Number.isFinite(lat) &&
		Number.isFinite(lng) &&
		Math.abs(lat) <= 90 &&
		Math.abs(lng) <= 180
	);
}

/**
 * Where a park's marker goes: its stored centroid, else the middle of the box
 * round every course line (most catalogue parks carry no centroid), else
 * nowhere.
 */
export function parkMarkerPoint(
	centroid: { lat: number | null | undefined; lng: number | null | undefined } | null | undefined,
	lines: readonly (readonly { lat: number | null | undefined; lng: number | null | undefined }[])[],
): LatLng | null {
	if (centroid && usable(centroid.lat, centroid.lng)) {
		return { lat: centroid.lat, lng: centroid.lng as number };
	}
	let south = Infinity;
	let north = -Infinity;
	let west = Infinity;
	let east = -Infinity;
	for (const line of lines) {
		for (const p of line) {
			if (!usable(p.lat, p.lng)) continue;
			const lng = p.lng as number;
			south = Math.min(south, p.lat);
			north = Math.max(north, p.lat);
			west = Math.min(west, lng);
			east = Math.max(east, lng);
		}
	}
	if (south === Infinity) return null;
	return { lat: (south + north) / 2, lng: (west + east) / 2 };
}

/** A catalogue course's stored preview (`global_segments.preview`, decisions § 2706). */
export interface CoursePreview {
	/** Its line cut to at most 60 points, both ends kept, so the first is the course start. */
	line: LatLng[];
	/** The box round the whole line; null when the stored one is unreadable. */
	box: MapBounds | null;
}

function coordinate(v: unknown): number | null {
	return typeof v === 'number' && Number.isFinite(v) ? v : null;
}

/**
 * A stored course preview as the park lists read it: `{line: [[lat, lng], ...],
 * box: [south, west, north, east]}`. A line point that is not a usable pair is
 * dropped; the box is kept only when all four sides are usable and in order.
 * Null when the value is no object or its line keeps no point.
 */
export function parseCoursePreview(raw: unknown): CoursePreview | null {
	if (typeof raw !== 'object' || raw === null || Array.isArray(raw)) return null;
	const { line: rawLine, box: rawBox } = raw as { line?: unknown; box?: unknown };
	const line: LatLng[] = [];
	if (Array.isArray(rawLine)) {
		for (const p of rawLine) {
			if (!Array.isArray(p) || p.length !== 2) continue;
			const lat = coordinate(p[0]);
			const lng = coordinate(p[1]);
			if (usable(lat, lng)) line.push({ lat, lng: lng as number });
		}
	}
	if (line.length === 0) return null;
	let box: MapBounds | null = null;
	if (Array.isArray(rawBox) && rawBox.length === 4) {
		const [south, west, north, east] = rawBox.map(coordinate);
		if (usable(south, west) && usable(north, east) && south <= north && (west as number) <= (east as number)) {
			box = { south, west: west as number, north, east: east as number };
		}
	}
	return { line, box };
}

/**
 * The points that span a course for its park's marker (`parkMarkerPoint`):
 * the two corners of its box, which is the box round its whole line, else its
 * preview line; none without a preview.
 */
export function coursePreviewExtent(preview: CoursePreview | null): LatLng[] {
	if (!preview) return [];
	const b = preview.box;
	return b
		? [
				{ lat: b.south, lng: b.west },
				{ lat: b.north, lng: b.east },
			]
		: preview.line;
}

/** Whether a marker is inside a map view, edges included; a view whose west is
 *  east of its east crosses the antimeridian. */
export function pointInView(point: LatLng | null | undefined, view: MapBounds): boolean {
	if (!point) return false;
	if (point.lat < view.south || point.lat > view.north) return false;
	return view.west <= view.east
		? point.lng >= view.west && point.lng <= view.east
		: point.lng >= view.west || point.lng <= view.east;
}

/** How many of the markers a map view holds. */
export function countInView(points: readonly (LatLng | null | undefined)[], view: MapBounds): number {
	let n = 0;
	for (const p of points) if (pointInView(p, view)) n++;
	return n;
}

export interface ScreenPoint {
	x: number;
	y: number;
}

/**
 * Which markers' labels would overlap on screen, as groups of indices into
 * `points`. Every label is a box of the given size, anchored at its marker the same way, so two
 * overlap when they are less than a box apart on both axes. Each marker, in the
 * order given, joins the first group whose first marker it overlaps, else
 * starts one, so a caller lists first the markers it most wants drawn whole,
 * and a chain of near neighbours does not merge a whole region into one group.
 */
export function groupOverlapping(
	points: readonly ScreenPoint[],
	box: { width: number; height: number },
): number[][] {
	const groups: number[][] = [];
	for (let i = 0; i < points.length; i++) {
		const p = points[i];
		const home = groups.find((g) => {
			const lead = points[g[0]];
			return Math.abs(p.x - lead.x) < box.width && Math.abs(p.y - lead.y) < box.height;
		});
		if (home) home.push(i);
		else groups.push([i]);
	}
	return groups;
}

/** The US Census Bureau's four regions, the parks map's level between the
 *  United States and its states. DC is in the South; Alaska and Hawaii in
 *  the West. */
export type CensusRegion = 'northeast' | 'midwest' | 'south' | 'west';

const CENSUS_REGIONS: readonly [CensusRegion, readonly string[]][] = [
	['northeast', ['CT', 'ME', 'MA', 'NH', 'RI', 'VT', 'NJ', 'NY', 'PA']],
	['midwest', ['IL', 'IN', 'MI', 'OH', 'WI', 'IA', 'KS', 'MN', 'MO', 'NE', 'ND', 'SD']],
	['south', ['DE', 'DC', 'FL', 'GA', 'MD', 'NC', 'SC', 'VA', 'WV', 'AL', 'KY', 'MS', 'TN', 'AR', 'LA', 'OK', 'TX']],
	['west', ['AZ', 'CO', 'ID', 'MT', 'NV', 'NM', 'UT', 'WY', 'AK', 'CA', 'HI', 'OR', 'WA']],
];

/** The country of a park's `region_code`: the part before its dash (`US` of `US-VA`). */
export function countryOf(regionCode: string): string {
	const dash = regionCode.indexOf('-');
	return dash < 0 ? regionCode : regionCode.slice(0, dash);
}

/** The census region of a US state's `region_code`; null outside the US and
 *  for a US code in none (a territory). */
export function usCensusRegion(regionCode: string): CensusRegion | null {
	if (countryOf(regionCode) !== 'US') return null;
	const state = regionCode.slice(3);
	for (const [region, states] of CENSUS_REGIONS) if (states.includes(state)) return region;
	return null;
}

/** A level of the parks map's place hierarchy. */
export type PlaceLevel = 'country' | 'censusRegion' | 'region' | 'area' | 'park';

/** One park as `groupByPlace` reads it: `at` is its point on screen, where
 *  its marker's stem meets the map. */
export interface PlacePark {
	id: string;
	name: string;
	regionCode: string;
	courses: number | null;
	at: ScreenPoint;
}

/**
 * One marker on the parks map. `members` are indices into the parks given,
 * most courses first. `anchor` is the member the marker sits on: the one
 * nearest the middle of its members, so a group's marker lands among its
 * parks rather than on whichever park has the most courses (issue #1556).
 * `key` names the one place every member shares: a country code, a census
 * region, a `region_code`; null for an area (nearby parks in one state, or
 * neighbours that share no place below the world) and for a single park.
 */
export interface PlaceGroup {
	level: PlaceLevel;
	key: string | null;
	members: number[];
	anchor: number;
}

/** The marker sizes `groupByPlace` packs, in screen pixels: a single park's
 *  chip is `width` wide, a group's count bubble `groupWidth`, and both are
 *  `height` tall. Two markers overlap when their centres are nearer than half
 *  their widths together across and than `height` down. */
export interface PlaceBox {
	width: number;
	height: number;
	groupWidth: number;
}

interface PlaceNode {
	level: PlaceLevel;
	key: string | null;
	depth: number;
	members: number[];
	final: boolean;
}

function codeUnitOrder(a: string, b: string): number {
	return a < b ? -1 : a > b ? 1 : 0;
}

/**
 * The parks map's markers, grouped by place rather than by pixels: country,
 * then (in the US only) census region, then state, then within one state the
 * parks whose chips would overlap (`groupOverlapping`, most courses first).
 * Starting from the countries, a marker splits into its children only when
 * the children's markers overlap neither one another nor any other marker;
 * children that overlap only some of their siblings merge, and the merged
 * marker is named by the one place all its parks share, never by one of the
 * merged places (issue #1556: "Colorado +4" held California's parks). A
 * state whose parks all overlap stays the state, and a group of one is that
 * park. Every marker sits on its anchor, the real park nearest the middle of
 * its members, so no marker lands where there are no parks (issue #1548) and
 * none sits on a far corner of its place (issue #1556). `slide` says how far
 * a marker `width` wide whose point is at `x` is slid sideways to stay on the
 * map (the chip edge clamp), so markers are compared where they are drawn.
 */
export function groupByPlace(
	parks: readonly PlacePark[],
	box: PlaceBox,
	slide: (x: number, width: number) => number = () => 0,
): PlaceGroup[] {
	const byPriority = (a: number, b: number) =>
		(parks[b].courses ?? 0) - (parks[a].courses ?? 0) ||
		codeUnitOrder(parks[a].name, parks[b].name) ||
		codeUnitOrder(parks[a].id, parks[b].id);
	const paths = parks.map((p) => {
		const census = usCensusRegion(p.regionCode);
		const path: { level: PlaceLevel; key: string }[] = [{ level: 'country', key: countryOf(p.regionCode) }];
		if (census) path.push({ level: 'censusRegion', key: census });
		path.push({ level: 'region', key: p.regionCode });
		return path;
	});
	const anchorOf = (members: readonly number[]): number => {
		let x = 0;
		let y = 0;
		for (const i of members) {
			x += parks[i].at.x;
			y += parks[i].at.y;
		}
		x /= members.length;
		y /= members.length;
		let best = members[0];
		let bestD = Infinity;
		for (const i of members) {
			const d = (parks[i].at.x - x) ** 2 + (parks[i].at.y - y) ** 2;
			if (d < bestD) {
				best = i;
				bestD = d;
			}
		}
		return best;
	};
	const widthOf = (n: PlaceNode) => (n.members.length === 1 ? box.width : box.groupWidth);
	const centreOf = (n: PlaceNode): ScreenPoint => {
		const at = parks[anchorOf(n.members)].at;
		return { x: at.x + slide(at.x, widthOf(n)), y: at.y };
	};
	const nodesOverlap = (a: PlaceNode, b: PlaceNode) => {
		const p = centreOf(a);
		const q = centreOf(b);
		return Math.abs(p.x - q.x) < (widthOf(a) + widthOf(b)) / 2 && Math.abs(p.y - q.y) < box.height;
	};
	const sharedPlace = (members: readonly number[]): { level: PlaceLevel; key: string | null } => {
		let shared = paths[members[0]].length;
		for (const i of members) {
			let d = 0;
			while (d < shared && d < paths[i].length && paths[i][d].key === paths[members[0]][d].key) d++;
			shared = d;
		}
		return shared === 0 ? { level: 'area', key: null } : paths[members[0]][shared - 1];
	};

	const childrenOf = (members: readonly number[], depth: number, level: PlaceLevel | null): PlaceNode[] => {
		if (level === 'region') {
			return groupOverlapping(
				members.map((i) => ({ x: parks[i].at.x + slide(parks[i].at.x, box.width), y: parks[i].at.y })),
				box,
			).map((g) => ({
				level: g.length === 1 ? 'park' : 'area',
				key: null,
				depth: depth + 1,
				members: g.map((k) => members[k]),
				final: true,
			}));
		}
		const byKey = new Map<string, PlaceNode>();
		for (const i of members) {
			const step = paths[i][depth + 1];
			const node = byKey.get(step.key);
			if (node) node.members.push(i);
			else byKey.set(step.key, { level: step.level, key: step.key, depth: depth + 1, members: [i], final: false });
		}
		return [...byKey.values()];
	};

	const merge = (nodes: PlaceNode[]): PlaceNode[] => {
		const groups: number[][] = [];
		nodes.forEach((n, i) => {
			const home = groups.find((g) => nodesOverlap(nodes[g[0]], n));
			if (home) home.push(i);
			else groups.push([i]);
		});
		return groups.map((g) => {
			if (g.length === 1) return nodes[g[0]];
			const members = g.flatMap((k) => nodes[k].members).sort(byPriority);
			return { ...sharedPlace(members), depth: nodes[g[0]].depth, members, final: true };
		});
	};

	const ordered = parks.map((_, i) => i).sort(byPriority);
	const markers = merge(childrenOf(ordered, -1, null));
	const split = (at: number): PlaceNode[] | null => {
		const node = markers[at];
		if (node.final || node.members.length === 1) return null;
		const children = childrenOf(node.members, node.depth, node.level);
		if (children.length === 1) return node.level === 'region' ? null : children;
		const merged = merge(children);
		if (merged.length === 1) return null;
		for (const child of merged) {
			for (let j = 0; j < markers.length; j++) {
				if (j !== at && nodesOverlap(child, markers[j])) return null;
			}
		}
		return merged;
	};
	let i = 0;
	while (i < markers.length) {
		const children = split(i);
		if (children) markers.splice(i, 1, ...children);
		else i++;
	}
	return markers.map((n) =>
		n.members.length === 1
			? { level: 'park', key: null, members: n.members, anchor: n.members[0] }
			: { level: n.level, key: n.key, members: n.members, anchor: anchorOf(n.members) },
	);
}

/** What the parks list sheet says about the parks in a map view: the one
 *  place they all share (a state, else a US census region, else a country),
 *  and how many parks each state holds, most first. */
export interface PlaceSummary {
	place: { level: 'country' | 'censusRegion' | 'region'; key: string } | null;
	regions: { regionCode: string; count: number }[];
}

export function summarisePlaces(regionCodes: readonly string[]): PlaceSummary {
	const counts = new Map<string, number>();
	for (const code of regionCodes) counts.set(code, (counts.get(code) ?? 0) + 1);
	const regions = [...counts.entries()]
		.map(([regionCode, count]) => ({ regionCode, count }))
		.sort((a, b) => b.count - a.count || codeUnitOrder(a.regionCode, b.regionCode));
	if (regions.length === 0) return { place: null, regions };
	if (regions.length === 1) return { place: { level: 'region', key: regions[0].regionCode }, regions };
	const census = usCensusRegion(regions[0].regionCode);
	if (census && regions.every((r) => usCensusRegion(r.regionCode) === census)) {
		return { place: { level: 'censusRegion', key: census }, regions };
	}
	const country = countryOf(regions[0].regionCode);
	if (regions.every((r) => countryOf(r.regionCode) === country)) {
		return { place: { level: 'country', key: country }, regions };
	}
	return { place: null, regions };
}

/** A map's frame for `fitView`: its size, the room its markers and anything
 *  over it need at each edge, the world's width in pixels at zoom 0 (512 on
 *  MapLibre, 256 on flutter_map), and the zooms the answer is kept between. */
export interface FitFrame {
	width: number;
	height: number;
	padding: { top: number; right: number; bottom: number; left: number };
	tileSize: number;
	minZoom: number;
	maxZoom: number;
}

const MAX_MERCATOR_LAT = 85.0511287798066;

function mercatorX(lng: number): number {
	return (lng + 180) / 360;
}

function mercatorY(lat: number): number {
	const phi = (Math.max(-MAX_MERCATOR_LAT, Math.min(MAX_MERCATOR_LAT, lat)) * Math.PI) / 180;
	return (1 - Math.log(Math.tan(Math.PI / 4 + phi / 2)) / Math.PI) / 2;
}

function latOfMercatorY(y: number): number {
	const v = Math.PI * (1 - 2 * y);
	return (Math.atan((Math.exp(v) - Math.exp(-v)) / 2) * 180) / Math.PI;
}

/**
 * The camera that shows exactly these parks inside the frame's padding: the
 * zoom at which their box fills the padded room, kept between `minZoom` and
 * `maxZoom`, and the centre that puts the box in the middle of that room.
 * A group marker's tap passes one zoom step above the map's as `minZoom`, so
 * the group always comes closer and splits. Null when there is no park or
 * every park is on one point, where no zoom can part them. Points are taken
 * as given, not across the antimeridian.
 */
export function fitView(points: readonly LatLng[], frame: FitFrame): { center: LatLng; zoom: number } | null {
	if (points.length === 0) return null;
	let minX = Infinity;
	let maxX = -Infinity;
	let minY = Infinity;
	let maxY = -Infinity;
	for (const p of points) {
		const x = mercatorX(p.lng);
		const y = mercatorY(p.lat);
		minX = Math.min(minX, x);
		maxX = Math.max(maxX, x);
		minY = Math.min(minY, y);
		maxY = Math.max(maxY, y);
	}
	const dx = maxX - minX;
	const dy = maxY - minY;
	if (dx === 0 && dy === 0) return null;
	const pad = frame.padding;
	const roomX = Math.max(1, frame.width - pad.left - pad.right);
	const roomY = Math.max(1, frame.height - pad.top - pad.bottom);
	const scale = Math.min(dx > 0 ? roomX / dx : Infinity, dy > 0 ? roomY / dy : Infinity);
	const fit = Math.log2(scale / frame.tileSize);
	const zoom = Math.min(frame.maxZoom, Math.max(frame.minZoom, fit));
	const world = frame.tileSize * 2 ** zoom;
	const cx = (minX + maxX) / 2 - (pad.left - pad.right) / 2 / world;
	const cy = (minY + maxY) / 2 - (pad.top - pad.bottom) / 2 / world;
	return { center: { lat: latOfMercatorY(cy), lng: cx * 360 - 180 }, zoom };
}
