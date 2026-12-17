/**
 * A route file's `<wpt>` points read as course markers: aid stations,
 * cut-offs, crew access, hazards, notes and climbs.
 *
 * The app's own "GPX + markers" export comes back as it went out: `<type>`
 * names the kind and `<desc>` carries the cut-offs, the services and the note
 * (`route_gpx`). Any other file is read by the words in its `<sym>` and
 * `<type>`, which is all GPX gives, and a point they do not place is a custom
 * marker rather than a guess. A planner's turn instructions are left out: the
 * app works out its own turns, and theirs name the wrong side on a route run
 * in reverse.
 *
 * Reading the XML is each platform's own (`readWaypoint` here,
 * `RouteParser.waypointsFromGpx` on the phone); everything after it is this
 * pair, held to `fixtures/route_marker_import_cases.json`.
 *
 * Twin of `apps/mobile_android/lib/route_marker_import.dart`.
 */

import { gpxPosition } from '../integrations/gpx_position';
import { AID_SERVICES, ROUTE_MARKER_KINDS, type AidService, type RouteMarkerKind } from './route_markers';
import { snapToPolyline } from './route_snap';

/** What a `<wpt>` says, as written. */
export interface GpxWaypoint {
	lat: number;
	lng: number;
	name: string;
	cmt: string;
	desc: string;
	sym: string;
	type: string;
}

export interface ImportedMarker {
	kind: RouteMarkerKind;
	/** Empty when the file names the point nowhere; the saver uses the kind's name. */
	label: string;
	lat: number;
	lng: number;
	meta: { [key: string]: string | number | string[] };
}

/** A file can hold thousands of points (a geocaching export); a course does not. */
export const MAX_IMPORTED_MARKERS = 200;
/** Placing a point walks every line in the file, so this bounds the points placed, kept or not. */
export const MAX_PLACED_POINTS = 1000;
/** `route_markers.label`'s own CHECK. */
const LABEL_MAX = 120;
const NOTE_MAX = 500;

// Patterns and not lists of quoted words: the web icon font carries every quoted
// word that is also an icon's name, drawn or not (decisions § 780).
const TURN_INSTRUCTION =
	/^(?:(?:(?:slight|sharp|turn|keep|bear) )?(?:left|right)|straight|(?:left|right|middle) fork|u ?turn|turn around)$/;

const SERVICE_WORDS: [service: AidService, words: RegExp][] = [
	['water', /\b(?:water|drink|drinking|fountain)\b/],
	['food', /\b(?:food|restaurant|feed|gel|energy)\b/],
	['medical', /\b(?:medical|hospital|first aid)\b/],
	['toilets', /\b(?:toilets?|restrooms?|wc)\b/],
];

const KIND_WORDS: [kind: RouteMarkerKind, words: RegExp][] = [
	['aid_station', /\baid\b/],
	['hazard', /\b(?:danger|hazard|caution|warning|skull)\b/],
	['climb', /\b(?:summit|climb|peak|category)\b/],
	['crew_access', /\b(?:parking|crew)\b/],
	['note', /\b(?:information|info|note)\b/],
];

const CUTOFF_CLOCK = /^Cutoff ((?:[01]\d|2[0-3]):[0-5]\d)$/;
const CUTOFF_ELAPSED = /^Cutoff (\d{1,4})h([0-5]\d)m elapsed$/;
const SERVICES = /^Services: (.+)$/;

/** Words and spaces only, so "First-Aid" and "Danger Area" match by word. */
function plain(text: string): string {
	return text.toLowerCase().replace(/[^a-z0-9]+/g, ' ').trim();
}

function oneLine(text: string, max: number): string {
	return Array.from(text.replace(/\s+/g, ' ').trim()).slice(0, max).join('').trim();
}

/** One waypoint as a marker, or null for a turn instruction or no position. */
export function markerFromWaypoint(wpt: GpxWaypoint): ImportedMarker | null {
	if (!Number.isFinite(wpt.lat) || !Number.isFinite(wpt.lng)) return null;
	const type = plain(wpt.type);
	const sym = plain(wpt.sym);
	if (TURN_INSTRUCTION.test(type) || TURN_INSTRUCTION.test(sym)) return null;

	const meta: ImportedMarker['meta'] = {};
	const rest: string[] = [];
	for (const part of wpt.desc.split(' | ')) {
		const text = part.trim();
		const clock = CUTOFF_CLOCK.exec(text);
		const elapsed = CUTOFF_ELAPSED.exec(text);
		const services = SERVICES.exec(text);
		if (clock) meta.cutoff_clock = clock[1];
		else if (elapsed) meta.cutoff_elapsed_s = Number(elapsed[1]) * 3600 + Number(elapsed[2]) * 60;
		else if (services) {
			const named = services[1].split(',').map((s) => s.trim());
			const known = AID_SERVICES.filter((s) => named.includes(s));
			if (known.length > 0) meta.services = known;
		} else if (text) rest.push(text);
	}

	const own = ROUTE_MARKER_KINDS.find((k) => k.kind === wpt.type.trim());
	let kind: RouteMarkerKind;
	if (own) {
		kind = own.kind;
	} else {
		const words = `${sym} ${type}`;
		const services = SERVICE_WORDS.filter(([, w]) => w.test(words)).map(([s]) => s);
		if (services.length > 0) {
			kind = 'aid_station';
			meta.services ??= services;
		} else {
			const cutoff = meta.cutoff_clock !== undefined || meta.cutoff_elapsed_s !== undefined;
			kind =
				KIND_WORDS.find(([, w]) => w.test(words))?.[0] ?? (cutoff ? 'cutoff' : 'custom');
		}
	}

	const label = [wpt.name, wpt.cmt, own ? '' : wpt.sym || wpt.type]
		.map((t) => oneLine(t, LABEL_MAX))
		.find((t) => t !== '') ?? '';
	const note = oneLine(rest.join(' | '), NOTE_MAX);
	if (note && note !== label) meta.note = note;
	return { kind, label, lat: wpt.lat, lng: wpt.lng, meta };
}

/**
 * Each line's markers, in file order. A file with several lines does not say
 * which of them a point belongs to, so a point goes to the line it is nearest;
 * how far off the line it may be is not limited, because crew parking is off
 * the course by nature. A point written twice is one marker. It stops once
 * every line is full or {@link MAX_PLACED_POINTS} points have been placed.
 */
export function markersForLines(
	waypoints: readonly GpxWaypoint[],
	lines: readonly (readonly { lat: number; lng: number }[])[],
): ImportedMarker[][] {
	const out: ImportedMarker[][] = lines.map(() => []);
	const coords = lines.map((line) => line.map((p): [number, number] => [p.lng, p.lat]));
	const seen = new Set<string>();
	let placed = 0;
	for (const wpt of waypoints) {
		if (placed >= MAX_PLACED_POINTS || out.every((m) => m.length >= MAX_IMPORTED_MARKERS)) break;
		const marker = markerFromWaypoint(wpt);
		if (!marker) continue;
		const key = JSON.stringify([marker.kind, marker.label, marker.lat, marker.lng]);
		if (seen.has(key)) continue;
		seen.add(key);
		placed++;
		let nearest = -1;
		let nearestM = Infinity;
		coords.forEach((line, i) => {
			const offM = snapToPolyline(marker, line)?.offsetM ?? Infinity;
			if (offM < nearestM) {
				nearest = i;
				nearestM = offM;
			}
		});
		if (nearest < 0 || out[nearest].length >= MAX_IMPORTED_MARKERS) continue;
		out[nearest].push(marker);
	}
	return out;
}

/** The parts of a DOM element {@link readWaypoint} uses. */
export interface WaypointElement {
	localName: string;
	textContent: string | null;
	children: ArrayLike<{ localName: string; textContent: string | null }>;
	getAttribute(name: string): string | null;
}

/** A `<wpt>` element's fields, or null when its position is not a place on Earth. */
export function readWaypoint(el: WaypointElement): GpxWaypoint | null {
	const at = gpxPosition(el);
	if (!at) return null;
	const text = (tag: string) =>
		Array.from(el.children)
			.find((c) => c.localName === tag)
			?.textContent?.trim() ?? '';
	return {
		...at,
		name: text('name'),
		cmt: text('cmt'),
		desc: text('desc'),
		sym: text('sym'),
		type: text('type'),
	};
}
