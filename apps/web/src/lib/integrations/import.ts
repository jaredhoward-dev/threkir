/**
 * Route file import — parses GPX, KML, KMZ, GeoJSON, and TCX into a
 * common format. Supports files exported from Google Maps, Google
 * Earth, Strava, Garmin, etc.
 *
 * A single file can describe multiple routes (e.g. a Google Earth KML
 * with several `<Placemark>` line segments, or a GPX file with several
 * `<trk>` elements). `parseRouteFile` always returns an array so the
 * caller can surface each one as its own saveable route. The older API
 * flattened every coordinate into one combined polyline, which silently
 * merged distinct routes and showed a phantom "bridge" between them.
 */
import { openZip } from '../core/zip_archive';
import type { TrackPoint } from '../types';
import { haversineMetres } from '../runs/run_stats';
import { computeElevationGain } from '../routes/route_simplify';
import { gpxPosition, isUsableLatLng } from './gpx_position';
import { markersForLines, readWaypoint, type ImportedMarker } from '../routes/route_marker_import';
import { AppError } from '../core/app_error';
import { exportedRunId } from './exported_run_id';
import { repairXml } from './xml_repair';

export interface ImportedRoute {
	name: string;
	waypoints: TrackPoint[];
	distance_m: number;
	elevation_m: number | null;
	/// The file's own cumulative distance (metres) at each waypoint, one entry
	/// per waypoint, NaN where a point carried none; `null` when no point did.
	/// Only TCX carries one (`<DistanceMeters>` on a `<Trackpoint>`): neither
	/// GPX 1.1 nor the trackpoint extensions Garmin and Strava write define a
	/// per-point distance. Not on `waypoints`: a run importer stamps it as
	/// `distM` through `withDeviceDistances`, which validates it; a saved
	/// route never carries it.
	distance_stream: number[] | null;
	/// Course markers read from the file's `<wpt>` points, for a file that also
	/// draws a line. Only a GPX carries any.
	markers: ImportedMarker[];
}

/**
 * Parse a route file. Detects format from filename extension. Always
 * returns an array; files with a single track yield a one-element
 * array, files with multiple tracks yield one entry per track.
 */
export async function parseRouteFile(file: File): Promise<ImportedRoute[]> {
	const ext = file.name.split('.').pop()?.toLowerCase();

	if (ext === 'gpx') {
		const text = await file.text();
		return parseGpx(text);
	}

	if (ext === 'kml') {
		const text = await file.text();
		return parseKml(text);
	}

	if (ext === 'kmz') {
		return parseKmz(file);
	}

	if (ext === 'geojson' || ext === 'json') {
		const text = await file.text();
		return parseGeoJson(text);
	}

	if (ext === 'tcx') {
		const text = await file.text();
		return parseTcx(text);
	}

	throw new AppError('importRoute.unsupportedFormat', {
		message: `Unsupported file format: .${ext}. Use GPX, KML, KMZ, GeoJSON, or TCX.`,
	});
}

/** An activity file read as a recording rather than as a route. */
export interface ActivityFile {
	/** Null when the file is sound but holds no line: recorded without GPS, or with a single fix. */
	route: ImportedRoute | null;
	/** What the file calls the activity; null when it gives no name, where `route.name` is a placeholder. */
	name: string | null;
	/** The GPX `<type>` or TCX `Sport` as written; null when absent. */
	sport: string | null;
	/** Heart rate from every point of a file with no line; empty when `route` is set. */
	hrSeries: { bpm: number; ts?: string }[];
	/** A TCX recorded without GPS: what its laps say. Null otherwise. */
	indoor: TcxIndoorSummary | null;
	/** True when the file held exactly one usable position: no line, yet not a recording without GPS. */
	loneFix: boolean;
	/** The id of the run this app wrote the file from; null for any other file. */
	exportedRunId: string | null;
	/** The tracks this one recording was joined from, when `parseActivities` joined several. */
	parts?: ActivityFile[];
}

/**
 * What an importer with nothing but the file does with one that has no line.
 * `laps`: a TCX activity whose laps total it. `lone_fix`: one position and
 * nothing to total, which is not a run. `empty`: no position at all.
 */
export function tracklessActivityKind(
	file: Pick<ActivityFile, 'indoor' | 'loneFix'>,
): 'laps' | 'lone_fix' | 'empty' {
	const { indoor, loneFix } = file;
	if (loneFix && (indoor === null || (indoor.durationS <= 0 && indoor.distanceM <= 0))) return 'lone_fix';
	return indoor === null ? 'empty' : 'laps';
}

/** A positionless TCX activity, as its own laps total it. */
export interface TcxIndoorSummary {
	/** The `Sport` attribute (`Running`, `Biking`, `Other`), null when absent. */
	sport: string | null;
	/** The activity's `<Id>`, else its first lap's `StartTime`. */
	startedAt: string | null;
	durationS: number;
	distanceM: number;
}

interface XmlLike {
	localName: string;
	textContent: string | null;
	children?: ArrayLike<XmlLike>;
	getAttribute?(name: string): string | null;
}

const childrenNamed = (node: XmlLike, name: string): XmlLike[] =>
	Array.from(node.children ?? []).filter((c) => c.localName === name);

const childNumber = (node: XmlLike, name: string): number => {
	const text = childrenNamed(node, name)[0]?.textContent?.trim();
	const n = text ? Number(text) : NaN;
	return Number.isFinite(n) && n >= 0 ? n : NaN;
};

/**
 * Totals one TCX `<Activity>` from its laps, for a treadmill run that has no
 * positions to measure. A lap's own `<DistanceMeters>` is its total; a lap
 * without one is measured by the furthest Trackpoint distance in its track.
 */
export function tcxIndoorSummary(activity: XmlLike): TcxIndoorSummary {
	const laps = childrenNamed(activity, 'Lap');
	let durationS = 0;
	let distanceM = 0;
	for (const lap of laps) {
		const t = childNumber(lap, 'TotalTimeSeconds');
		if (Number.isFinite(t)) durationS += t;
		let d = childNumber(lap, 'DistanceMeters');
		if (!Number.isFinite(d)) {
			d = 0;
			for (const track of childrenNamed(lap, 'Track')) {
				for (const tp of childrenNamed(track, 'Trackpoint')) {
					const at = trackpointDistance(tp);
					if (Number.isFinite(at) && at > d) d = at;
				}
			}
		}
		distanceM += d;
	}
	const id = childrenNamed(activity, 'Id')[0]?.textContent?.trim();
	const lapStart = laps[0]?.getAttribute?.('StartTime')?.trim();
	const startedAt = id && Number.isFinite(Date.parse(id)) ? id : lapStart || null;
	return {
		sport: activity.getAttribute?.('Sport')?.trim() || null,
		startedAt,
		durationS: Math.round(durationS),
		distanceM,
	};
}

/**
 * Read the one activity a file stands for, as a row of a Strava export names
 * it: the first recording with a line, else with a position, else the first. Its tracks are
 * joined as `parseActivities` joins them; one that is a recording of its own is
 * left out, because the row's figures do not cover it. Where `parseRouteFile`
 * refuses a file with no positions, because a route needs a line, a treadmill
 * run has none and is still a run. A file that is not readable XML still
 * throws, so a damaged member is never taken for an indoor one.
 */
export async function parseActivityFile(file: File): Promise<ActivityFile> {
	const activities = await parseActivities(file);
	return activities.find((a) => a.route !== null) ?? activities.find((a) => a.loneFix) ?? activities[0];
}

/**
 * Read every activity a file holds: each GPX `<trk>` and each TCX `<Activity>`,
 * in file order, never none. Tracks that are one recording cut in two are
 * joined (`isContinuation`). An activity that cannot be imported is returned
 * like any other, so the importer counts it.
 */
export async function parseActivities(file: File): Promise<ActivityFile[]> {
	const activities = await readActivities(file);
	if (file.name.split('.').pop()?.toLowerCase() !== 'gpx') return activities;
	const groups: ActivityFile[][] = [];
	for (const activity of activities) {
		const group = groups.at(-1);
		if (group && isContinuation(group.at(-1)!, activity)) group.push(activity);
		else groups.push([activity]);
	}
	return groups.map((parts) => (parts.length === 1 ? parts[0] : joinParts(parts)));
}

/** Longest pause, and furthest move, between two tracks of one recording. */
const CONTINUATION_MAX_GAP_S = 600;
const CONTINUATION_MAX_MOVE_M = 100;

/**
 * Whether GPX track `next` carries on the recording `prev` ends. GPX has
 * `<trkseg>` for a pause, but some devices and converters start a new `<trk>`
 * instead. It has to pick up where the last one stopped, within ten minutes,
 * and say nothing that tells the two apart: another name, another sport, or a
 * run id of ours. A TCX `<Activity>` is one recording by its own definition.
 */
function isContinuation(prev: ActivityFile, next: ActivityFile): boolean {
	if (prev.route === null || next.route === null) return false;
	if (prev.name !== next.name || prev.sport !== next.sport) return false;
	if (prev.exportedRunId !== null || next.exportedRunId !== null) return false;
	const end = prev.route.waypoints.at(-1)!;
	const start = next.route.waypoints[0];
	const gapS = (Date.parse(start.ts ?? '') - Date.parse(end.ts ?? '')) / 1000;
	return (
		gapS >= 0 &&
		gapS <= CONTINUATION_MAX_GAP_S &&
		haversineMetres(end.lat, end.lng, start.lat, start.lng) <= CONTINUATION_MAX_MOVE_M
	);
}

function joinParts(parts: ActivityFile[]): ActivityFile {
	const [first] = parts;
	const waypoints = parts.flatMap((p) => p.route!.waypoints);
	return { ...first, route: buildRoute(first.route!.name, waypoints), parts };
}

async function readActivities(file: File): Promise<ActivityFile[]> {
	const ext = file.name.split('.').pop()?.toLowerCase();
	if (ext !== 'gpx' && ext !== 'tcx') {
		return (await parseRouteFile(file)).map((route) => ({
			route,
			name: null,
			sport: null,
			hrSeries: [],
			indoor: null,
			loneFix: false,
			exportedRunId: null,
		}));
	}
	const doc = parseWholeXml(await file.text(), ext === 'gpx' ? 'GPX' : 'TCX');
	const read = ext === 'gpx' ? gpxRoutes(doc) : tcxRoutes(doc);
	const root = ext === 'gpx' ? 'gpx' : 'TrainingCenterDatabase';
	if (!read.some((r) => r.route.waypoints.length >= 2) && doc.documentElement?.localName !== root) {
		throw new Error(`Malformed ${ext.toUpperCase()} file`);
	}
	const recorded = recordedElements(doc, ext);
	const found: { element: Element | null; route: ImportedRoute | null }[] =
		recorded.length > 0
			? recorded.map((element) => ({ element, route: read.find((r) => r.element === element)?.route ?? null }))
			: read.length > 0
				? read
				: [{ element: doc.querySelector('trk'), route: null }];
	return found.map(({ element, route }) => readActivity(doc, ext, element, route, found.length === 1));
}

/**
 * The elements that are recordings. A `<trk>` with no points in it is not one,
 * nor is a planned `<rte>`, or a `<Course>` beside an `<Activity>`.
 */
function recordedElements(doc: Document, ext: 'gpx' | 'tcx'): Element[] {
	return ext === 'gpx'
		? Array.from(doc.querySelectorAll('trk')).filter((trk) => trk.querySelector('trkpt') !== null)
		: Array.from(doc.querySelectorAll('Activity'));
}

/** `only`: the file holds nothing else, so what it says anywhere is about this activity. */
function readActivity(
	doc: Document,
	ext: 'gpx' | 'tcx',
	element: Element | null,
	route: ImportedRoute | null,
	only: boolean,
): ActivityFile {
	const scope = only || element === null ? doc : element;
	const name = (ext === 'gpx' ? gpxName(doc, element, '') : element && tcxName(element, '')) || null;
	const sport =
		(ext === 'gpx'
			? element && childrenNamed(element, 'type')[0]?.textContent?.trim()
			: element?.getAttribute('Sport')?.trim()) || null;
	const runId = exportedRunId(scope);
	// One fix is not a line: a treadmill session that caught a stray position
	// is still read from its laps and its heart rate.
	if (route !== null && route.waypoints.length >= 2) {
		return { route, name, sport, hrSeries: [], indoor: null, loneFix: false, exportedRunId: runId };
	}
	const hrSeries: ActivityFile['hrSeries'] = [];
	for (const pt of Array.from(scope.querySelectorAll(ext === 'gpx' ? 'trkpt' : 'Trackpoint'))) {
		const bpm = ext === 'gpx' ? gpxBpm(pt) : tcxBpm(pt);
		if (bpm === undefined) continue;
		const ts = pt.querySelector(ext === 'gpx' ? 'time' : 'Time')?.textContent?.trim();
		hrSeries.push(ts ? { bpm, ts } : { bpm });
	}
	return {
		route: null,
		name,
		sport,
		hrSeries,
		indoor: element?.localName === 'Activity' ? tcxIndoorSummary(element) : null,
		loneFix: route !== null,
		exportedRunId: runId,
	};
}

/**
 * The text an XML parser can read. A browser's DOMParser refuses a document
 * whose `<?xml ?>` declaration is not its first character, and Strava writes
 * ten spaces ahead of it in its TCX files.
 */
export function xmlSource(text: string): string {
	return text.trimStart();
}

/** The elements a whole file holds as many of as were read, by format. */
const WHOLE_FILE = {
	GPX: { root: 'gpx', parts: ['trkpt', 'rtept', 'wpt'] },
	TCX: { root: 'TrainingCenterDatabase', parts: ['Trackpoint', 'Lap'] },
	KML: { root: 'kml', parts: ['Placemark', 'coordinates'] },
};

/**
 * A document that is read to its end, or an error. Firefox hands back only a
 * `<parsererror>` for one cut off part-way; Chromium puts one beside the
 * elements it had read, which then passed for a short track (decisions § 3373).
 *
 * A text the parser refuses is read again through `repairXml`; one it accepts
 * never is. An error left after that is not damage by itself, because Chromium
 * reports some namespace errors and still reads the whole file: the file is
 * refused when its closing tag is missing or fewer points and laps were read
 * than it holds.
 */
function parseWholeXml(text: string, format: keyof typeof WHOLE_FILE): Document {
	const parse = (xml: string) => new DOMParser().parseFromString(xml, 'text/xml');
	const source = xmlSource(text);
	const doc = parse(source);
	if (!doc.querySelector('parsererror')) return doc;
	const repaired = repairXml(source);
	const again = repaired === source ? doc : parse(repaired);
	if (again.querySelector('parsererror') && !readToItsEnd(again, repaired, format)) {
		throw new AppError('importRoute.fileDamaged', { message: `Malformed ${format} file` });
	}
	return again;
}

function readToItsEnd(doc: Document, source: string, format: keyof typeof WHOLE_FILE): boolean {
	const { root, parts } = WHOLE_FILE[format];
	if (doc.documentElement?.localName !== root) return false;
	const prefix = '(?:[\\w.-]+:)?';
	// Comments and CDATA are matched whole, so a tag written inside one is not counted;
	// one never closed runs to the end, which keeps the scan linear.
	const tokens = new RegExp(
		`<!--[\\s\\S]*?(?:-->|$)|<!\\[CDATA\\[[\\s\\S]*?(?:\\]\\]>|$)|</${prefix}${root}\\s*>|<${prefix}(?:${parts.join('|')})[\\s/>]`,
		'g'
	);
	const blank = (from: number, to?: number) => /^[\s\0]*$/.test(source.slice(from, to));
	let written = 0;
	let closedAt = -1;
	for (const { 0: token, index } of source.matchAll(tokens)) {
		const end = index + token.length;
		if (token.startsWith('</')) closedAt = end;
		else if (!token.startsWith('<!')) written++;
		else if (closedAt >= 0 && blank(closedAt, index)) closedAt = end;
	}
	if (closedAt < 0 || !blank(closedAt)) return false;
	return doc.querySelectorAll(parts.join()).length === written;
}

// --- TCX ---

/**
 * Parse a Garmin Training Center XML (TCX) file. TCX wraps track
 * points in `<Trackpoint>` elements with `<Position>` children; also
 * carries per-point `<AltitudeMeters>` and `<Time>`, which we keep for
 * downstream elevation / timing consumers.
 *
 * Each `<Activity>` (or `<Course>`) becomes its own route.
 */
function parseTcx(xml: string): ImportedRoute[] {
	const routes = tcxRoutes(parseWholeXml(xml, 'TCX')).map((r) => r.route);
	if (routes.length === 0) {
		throw new AppError('importRoute.noRouteInFile', { message: 'TCX file contains no track points' });
	}
	return routes;
}

function tcxBpm(tp: Element): number | undefined {
	// TCX `<HeartRateBpm><Value>180</Value></HeartRateBpm>`.
	return usableBpm(tp.querySelector('HeartRateBpm > Value')?.textContent);
}

function usableBpm(text: string | null | undefined): number | undefined {
	const v = text ? parseInt(text, 10) : NaN;
	return Number.isFinite(v) && v >= 30 && v <= 230 ? v : undefined;
}

/** A route beside the element it was read from; null when that was the whole file. */
interface ReadRoute {
	route: ImportedRoute;
	element: Element | null;
}

function tcxRoutes(doc: Document): ReadRoute[] {
	const activities = Array.from(doc.querySelectorAll('Activity, Course'));
	const routes: ReadRoute[] = [];

	// If no explicit Activity/Course wrapper, fall back to one route for
	// the whole file — some exporters emit a bare `<Trackpoint>` list.
	const scopes = activities.length > 0 ? activities : [doc.documentElement];

	for (const scope of scopes) {
		const name = tcxName(scope, DEFAULT_ROUTE_NAME);

		const tps = Array.from(scope.querySelectorAll('Trackpoint'));
		const waypoints: TrackPoint[] = [];
		const distances: number[] = [];
		let anyDistance = false;
		for (const tp of tps) {
			const pos = tp.querySelector('Position');
			if (!pos) continue;
			const latStr = pos.querySelector('LatitudeDegrees')?.textContent;
			const lngStr = pos.querySelector('LongitudeDegrees')?.textContent;
			if (!latStr || !lngStr) continue;
			const lat = parseFloat(latStr);
			const lng = parseFloat(lngStr);
			if (!isUsableLatLng(lat, lng)) continue;
			const eleStr = tp.querySelector('AltitudeMeters')?.textContent;
			const ele = eleStr ? parseFloat(eleStr) : undefined;
			const tsStr = tp.querySelector('Time')?.textContent;
			waypoints.push({
				lat,
				lng,
				ele: Number.isFinite(ele as number) ? (ele as number) : undefined,
				ts: tsStr || undefined,
				bpm: tcxBpm(tp),
			});
			const dist = trackpointDistance(tp);
			if (Number.isFinite(dist)) anyDistance = true;
			distances.push(dist);
		}

		if (waypoints.length > 0) {
			routes.push({ route: buildRoute(name, waypoints, anyDistance ? distances : null), element: scope });
		}
	}

	return routes;
}

/**
 * What a TCX activity or course is called: its own `<Notes>`, else its own
 * `<Name>`, else `fallback`. Never an activity's `<Id>`, which is its start
 * time, nor a `<Name>` further down, which is the watch's. Mirrors
 * `RouteParser.routesFromTcx` in packages/gpx_parser.
 */
export function tcxName(
	scope: { children: ArrayLike<{ localName: string; textContent: string | null }> },
	fallback: string,
): string {
	for (const tag of ['Notes', 'Name']) {
		const text = Array.from(scope.children)
			.find((c) => c.localName === tag)
			?.textContent?.trim();
		if (text) return text;
	}
	return fallback;
}

/**
 * The device's own cumulative distance (metres) on a TCX `<Trackpoint>`, NaN
 * when it carries none or an unreadable one. Read off the Trackpoint's direct
 * `<DistanceMeters>` child only: a Lap's `<DistanceMeters>` is the lap total,
 * not a point's. Mirrors `RouteParser.tcxWithDistances` in packages/gpx_parser.
 */
export function trackpointDistance(tp: {
	children?: ArrayLike<{ localName: string; textContent: string | null }>;
}): number {
	const child = Array.from(tp.children ?? []).find((c) => c.localName === 'DistanceMeters');
	const text = child?.textContent?.trim();
	return text ? Number(text) : NaN;
}

// --- GPX ---

function parseGpx(xml: string): ImportedRoute[] {
	const routes = gpxRoutes(parseWholeXml(xml, 'GPX')).map((r) => r.route);
	if (routes.length === 0) {
		throw new AppError('importRoute.noRouteInFile', { message: 'GPX file contains no track, route, or waypoints' });
	}
	return routes;
}

/** A track's or route's own name, else the file's, else `fallback`. */
function gpxName(doc: Document, element: Element | null, fallback: string): string {
	const metadata = Array.from(doc.documentElement?.children ?? []).find((c) => c.localName === 'metadata');
	const fileName = metadata ? childName(metadata, fallback) : fallback;
	return element ? childName(element, fileName) : fileName;
}

function gpxRoutes(doc: Document): ReadRoute[] {
	const routes: ReadRoute[] = [];
	const add = (waypoints: TrackPoint[], element: Element | null) => {
		if (waypoints.length === 0) return;
		routes.push({ route: buildRoute(gpxName(doc, element, DEFAULT_ROUTE_NAME), waypoints), element });
	};

	// One route per <trk>. A <trk> may contain several <trkseg>s —
	// those are segments of the same track (e.g. split around a pause)
	// so we concatenate them into the single route.
	const tracks = Array.from(doc.querySelectorAll('trk'));
	for (const trk of tracks) {
		add(toWaypoints(Array.from(trk.querySelectorAll('trkpt'))), trk);
	}

	// Separately, one route per <rte> (a planned route, distinct from a
	// recorded track). GPX files typically use one or the other, not both.
	if (routes.length === 0) {
		const rtes = Array.from(doc.querySelectorAll('rte'));
		for (const rte of rtes) {
			add(toWaypoints(Array.from(rte.querySelectorAll('rtept'))), rte);
		}
	}

	// With a line in the file, its <wpt>s are places along it: course markers.
	// With none, they are the line, which keeps older exports working.
	if (routes.length === 0) {
		add(toWaypoints(Array.from(doc.querySelectorAll('wpt'))), null);
	} else {
		const wpts = Array.from(doc.querySelectorAll('wpt')).flatMap((el) => readWaypoint(el) ?? []);
		const byRoute = markersForLines(wpts, routes.map((r) => r.route.waypoints));
		routes.forEach((r, i) => (r.route.markers = byRoute[i]));
	}

	return routes;
}

function gpxBpm(pt: Element): number | undefined {
	// Garmin's `gpxtpx:TrackPointExtension` puts `<hr>` under
	// `<extensions>`; namespace prefixes vary by exporter so match
	// any element with localName === 'hr' (or 'heartrate').
	const ext = pt.getElementsByTagNameNS('*', 'extensions')[0];
	if (!ext) return undefined;
	const node =
		ext.getElementsByTagNameNS('*', 'hr')[0] ?? ext.getElementsByTagNameNS('*', 'heartrate')[0];
	return usableBpm(node?.textContent);
}

function toWaypoints(points: Element[]): TrackPoint[] {
	const out: TrackPoint[] = [];
	for (const pt of points) {
		const coord = gpxPosition(pt);
		if (!coord) continue;
		const ts = pt.querySelector('time')?.textContent?.trim() || undefined;
		out.push({
			lat: coord.lat,
			lng: coord.lng,
			ele: parseEle(pt.querySelector('ele')?.textContent),
			ts,
			bpm: gpxBpm(pt),
		});
	}
	return out;
}

/**
 * Parse an elevation string, preserving a genuine sea-level `0` while
 * mapping a missing / non-numeric value to `undefined`. The naive
 * `parseFloat(x) || undefined` dropped a real `0 m` reading (sea-level
 * waypoint) because `0` is falsy — that conflates "at sea level" with
 * "no elevation recorded", which then fabricates phantom climb in
 * `buildRoute` (it had to coerce the missing value back to 0).
 */
export function parseEle(text: string | null | undefined): number | undefined {
	if (text == null) return undefined;
	const trimmed = text.trim();
	if (trimmed === '') return undefined;
	const v = parseFloat(trimmed);
	return Number.isFinite(v) ? v : undefined;
}

// --- KML ---

function parseKml(xml: string): ImportedRoute[] {
	const doc = parseWholeXml(xml, 'KML');
	const kmlDocument = doc.querySelector('Document');
	const defaultName = kmlDocument ? childName(kmlDocument, DEFAULT_ROUTE_NAME) : DEFAULT_ROUTE_NAME;

	const routes: ImportedRoute[] = [];

	// One route per Placemark. Google Earth emits each drawn line as
	// its own Placemark; a document with 2 routes will have 2 Placemarks.
	// Nested LineStrings inside a single Placemark (MultiGeometry) are
	// treated as segments of the same route — flatten into one polyline.
	const placemarks = Array.from(doc.querySelectorAll('Placemark'));
	for (const pm of placemarks) {
		const name = childName(pm, defaultName);
		const coordElements = pm.querySelectorAll('LineString coordinates, LinearRing coordinates');
		const waypoints: TrackPoint[] = [];
		coordElements.forEach((el) => {
			waypoints.push(...parseKmlCoordinates(el.textContent ?? ''));
		});
		// Skip Placemarks that are Points / Polygons / empty — only real
		// line tracks become routes. A single-point Placemark isn't a route.
		if (waypoints.length >= 2) routes.push(buildRoute(name, waypoints));
	}

	// Fallback: some minimal KML exports put raw <coordinates> under the
	// document without Placemarks. Treat the whole file as one route.
	if (routes.length === 0) {
		const coordElements = doc.querySelectorAll('coordinates');
		const waypoints: TrackPoint[] = [];
		coordElements.forEach((el) => {
			waypoints.push(...parseKmlCoordinates(el.textContent ?? ''));
		});
		if (waypoints.length >= 2) routes.push(buildRoute(defaultName, waypoints));
	}

	if (routes.length === 0) {
		throw new AppError('importRoute.noRouteInFile', { message: 'KML file contains no line-based routes' });
	}

	return routes;
}

function parseKmlCoordinates(text: string): TrackPoint[] {
	const out: TrackPoint[] = [];
	// Coordinate tuples are whitespace-separated; within a tuple the
	// order is lng,lat,[ele] and comma-separated. Split permissively
	// (newlines, spaces, tabs) to handle Google Earth's indented output.
	const tokens = text.trim().split(/\s+/).filter((s) => s.includes(','));
	for (const token of tokens) {
		const parts = token.split(',');
		if (parts.length < 2) continue;
		const lng = parseFloat(parts[0]);
		const lat = parseFloat(parts[1]);
		if (!isUsableLatLng(lat, lng)) continue;
		const ele = parts.length >= 3 ? parseEle(parts[2]) : undefined;
		out.push({ lat, lng, ele });
	}
	return out;
}

// --- KMZ ---

async function parseKmz(file: File): Promise<ImportedRoute[]> {
	const zip = await openZip(file);

	// Find the .kml file inside the archive
	const kmlFile = zip.paths.find((name) => name.endsWith('.kml'));
	if (!kmlFile) {
		throw new AppError('importRoute.kmzNoKml', { message: 'KMZ archive does not contain a .kml file' });
	}

	const kmlText = (await zip.text(kmlFile))!;
	return parseKml(kmlText);
}

// --- GeoJSON ---

function parseGeoJson(text: string): ImportedRoute[] {
	const geo = JSON.parse(text);
	const routes: ImportedRoute[] = [];
	if (!geo || typeof geo !== 'object') {
		throw new AppError('importRoute.noRouteInFile', { message: 'GeoJSON file contains no line-based routes' });
	}
	const defaultName = geoJsonName(geo.properties?.name, geoJsonName(geo.name, DEFAULT_ROUTE_NAME));

	function lineStringToWaypoints(coords: number[][]): TrackPoint[] {
		const out: TrackPoint[] = [];
		for (const c of coords) {
			if (!Array.isArray(c) || c.length < 2) continue;
			// Validate lng/lat are finite numbers before storing. A
			// non-conformant export (string or null coordinates) otherwise
			// wrote a string into a TrackPoint's lng/lat, poisoning the
			// haversine sum into NaN distance. Skip the point instead,
			// matching the GPX `validLatLon` discipline and the Dart twin.
			if (typeof c[0] !== 'number' || typeof c[1] !== 'number' || !isUsableLatLng(c[1], c[0]))
				continue;
			const ele = typeof c[2] === 'number' && Number.isFinite(c[2]) ? c[2] : undefined;
			out.push({ lng: c[0], lat: c[1], ele });
		}
		return out;
	}

	function addGeometry(geom: any, name: string) {
		if (!geom) return;
		if (geom.type === 'LineString' && Array.isArray(geom.coordinates)) {
			const wps = lineStringToWaypoints(geom.coordinates);
			if (wps.length >= 2) routes.push(buildRoute(name, wps));
		} else if (geom.type === 'MultiLineString' && Array.isArray(geom.coordinates)) {
			// Each sub-line becomes its own route so a MultiLineString
			// export (common in Google Earth's GeoJSON output) doesn't
			// get stitched end-to-end.
			for (let i = 0; i < geom.coordinates.length; i++) {
				const wps = lineStringToWaypoints(geom.coordinates[i]);
				if (wps.length >= 2) {
					const segName = geom.coordinates.length > 1 ? `${name} (${i + 1})` : name;
					routes.push(buildRoute(segName, wps));
				}
			}
		} else if (geom.type === 'GeometryCollection' && Array.isArray(geom.geometries)) {
			for (const g of geom.geometries) addGeometry(g, name);
		}
	}

	if (geo.type === 'FeatureCollection' && Array.isArray(geo.features)) {
		for (const feature of geo.features) {
			// A null or non-object feature is skipped, not dereferenced: one
			// malformed entry must not abort every route beside it.
			if (!feature || typeof feature !== 'object') continue;
			const name = geoJsonName(feature.properties?.name, defaultName);
			addGeometry(feature.geometry, name);
		}
	} else if (geo.type === 'Feature') {
		const name = geoJsonName(geo.properties?.name, defaultName);
		addGeometry(geo.geometry, name);
	} else if (geo.type) {
		// Bare geometry (e.g. `{ type: 'LineString', coordinates: [...] }`)
		addGeometry(geo, defaultName);
	}

	if (routes.length === 0) {
		throw new AppError('importRoute.noRouteInFile', { message: 'GeoJSON file contains no line-based routes' });
	}

	return routes;
}

// --- Shared ---

const DEFAULT_ROUTE_NAME = 'Imported Route';

/**
 * The text of `el`'s own `<name>` child, trimmed, or `fallback` when it has
 * none or it is blank. Direct children only: `querySelector('name')` searches
 * every descendant, so a `<trk>` with no name of its own took its first
 * `<trkpt>`'s, and an empty `<name/>` (which `??` does not catch) imported a
 * route named "". Mirrors `_elementName` in packages/gpx_parser's
 * route_parser.dart.
 */
export function childName(
	el: { children: ArrayLike<{ localName: string; textContent: string | null }> },
	fallback: string,
): string {
	for (const c of Array.from(el.children)) {
		if (c.localName !== 'name') continue;
		const text = c.textContent?.trim();
		return text ? text : fallback;
	}
	return fallback;
}

/** A GeoJSON `name` property when it is a non-blank string, else `fallback`. */
export function geoJsonName(value: unknown, fallback: string): string {
	return typeof value === 'string' && value.trim() !== '' ? value.trim() : fallback;
}

// A file's climb goes through the same noise band a recorded run's does: a
// DEM-sampled course file (3DEP, SRTM) wobbles a metre or two between points,
// and summing every rise read Honolulu's course as 267 m of climb against
// 139 m (issue #1297). A finite pair can still overflow (`-1e308` then `1e308`
// climbs by Infinity), so an infinite total reads as no climb known. The Dart
// twin is `importedElevationGain` in packages/gpx_parser.
function buildRoute(
	name: string,
	waypoints: TrackPoint[],
	distanceStream: number[] | null = null,
): ImportedRoute {
	let distance = 0;
	for (let i = 1; i < waypoints.length; i++) {
		distance += haversineMetres(
			waypoints[i - 1].lat,
			waypoints[i - 1].lng,
			waypoints[i].lat,
			waypoints[i].lng,
		);
	}
	const gain = computeElevationGain(waypoints);

	return {
		name,
		waypoints,
		distance_m: Math.round(distance * 100) / 100,
		elevation_m: Number.isFinite(gain) && gain > 0 ? Math.round(gain) : null,
		distance_stream: distanceStream,
		markers: [],
	};
}
