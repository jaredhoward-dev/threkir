// Where a course crosses a railway at grade, so its route guide can say
// "cross the railway: stop, look and listen" and the go-live gate can hold a
// course that crosses a main line where no pedestrian crossing is mapped
// (issue #1545, decisions § 2827). Like `road_crossings.mjs`: the snapshot
// holds only the ways a course walks, so a node it shares with a railway is
// invisible there; `fetch_snapshot.mjs` adds the railways through the course's
// nodes as the snapshot's `rail_crossings`, and this module turns them into
// crossings.
//
// Two halves, both pure:
//   - `parseRailCrossings` checks an Overpass response and keeps, for each
//     course node a running railway passes through, the node's crossing tags
//     and each line's tags and two neighbouring nodes (its arms).
//   - `railCrossingAt` decides whether the course, entering a node from one
//     neighbour and leaving to another, crosses a railway there: the line's
//     arms lie on both sides of the course's path, as for a road.
//
// A railway counts when it is `rail`, `light_rail`, `narrow_gauge` or
// `preserved` (a heritage line that still runs trains) and not on a bridge or
// in a tunnel. A disused or abandoned line is not fetched (its `railway` value
// is not one of those), and a tram line in a street is a road crossing's
// business.

import { isCoordinate, isPositiveInteger, isTagString, MAX_TAG_LENGTH } from './osm_response.mjs';
import { pathSpans } from './road_crossings.mjs';

/** The `railway` values a runner crosses as a train line. */
export const RAIL_CLASSES = Object.freeze(['rail', 'light_rail', 'narrow_gauge', 'preserved']);
/** The Overpass regex for `RAIL_CLASSES`. */
export const RAIL_FETCH_PATTERN = `^(${RAIL_CLASSES.join('|')})$`;
/**
 * The node tags that make a shared node a crossing someone mapped for people
 * to use: `railway=crossing` is a pedestrian crossing of the line, and
 * `railway=level_crossing` the road's, which a trail meeting the road there
 * crosses on.
 */
export const MAPPED_CROSSINGS = Object.freeze(['crossing', 'level_crossing']);

const LINE_TAGS = Object.freeze(['railway', 'name', 'usage', 'service', 'bridge', 'tunnel', 'layer']);
const NODE_TAGS = Object.freeze([
	'railway',
	'crossing',
	'crossing:barrier',
	'crossing:bell',
	'crossing:light',
	'crossing:markings',
	'crossing:signals',
]);

/**
 * @typedef {{ node: number, lat: number, lon: number }} RailArm
 * @typedef {{ id: number, tags: Record<string, string>, arms: RailArm[] }} RailLine
 * @typedef {{ tags: Record<string, string>, lines: RailLine[] }} RailNode
 */

/** @param {string | undefined} v */
const isOn = (v) => v !== undefined && v !== 'no';

/**
 * Whether a railway's tags make it one a runner crosses at grade.
 *
 * @param {Record<string, string>} tags
 */
export function runningRail(tags) {
	return RAIL_CLASSES.includes(tags.railway) && !isOn(tags.bridge) && !isOn(tags.tunnel);
}

/**
 * Whether the gate holds a line to a mapped crossing: a running line that is
 * not a siding, yard or spur (`service=*`) and that OSM does not mark as a
 * branch, industrial, military, tourist or test line. `usage=main` counts, and
 * so does a line with no `usage` at all: OSM leaves most US main lines
 * untagged, and the gate does not let an unknown line through (decisions
 * § 2827).
 *
 * @param {Record<string, string>} tags
 */
export function mainLine(tags) {
	return tags.service === undefined && (tags.usage === undefined || tags.usage === 'main');
}

/**
 * @param {unknown} raw
 * @param {readonly string[]} keep
 * @param {string} what
 * @returns {Record<string, string>}
 */
function checkedTags(raw, keep, what) {
	if (raw === undefined) return {};
	if (typeof raw !== 'object' || raw === null || Array.isArray(raw)) throw new Error(`${what}: tags is not an object`);
	/** @type {Array<[string, string]>} */
	const out = [];
	for (const [key, value] of Object.entries(raw)) {
		if (!isTagString(key) || !isTagString(value)) {
			throw new Error(`${what}: tag ${JSON.stringify(key).slice(0, 40)} is not a 1-${MAX_TAG_LENGTH} character string pair`);
		}
		if (keep.includes(key)) out.push([key, value]);
	}
	out.sort(([a], [b]) => (a < b ? -1 : a > b ? 1 : 0));
	return Object.fromEntries(out);
}

/**
 * The railways through each course node, from an Overpass `[out:json]`
 * response holding the railway ways (`out body`) and their nodes (`out
 * body`). Keyed by node id, in id order; a node no running railway passes
 * through is absent, so a park with no crossing gets `{}`.
 *
 * @param {unknown} body
 * @param {Iterable<number>} courseNodeIds
 * @returns {Record<string, RailNode>}
 */
export function parseRailCrossings(body, courseNodeIds) {
	const elements = /** @type {{ elements?: unknown }} */ (body ?? {}).elements;
	if (!Array.isArray(elements)) throw new Error('Overpass response has no elements array');
	/** @type {Map<number, { lat: number, lon: number, tags: Record<string, string> }>} */
	const nodes = new Map();
	/** @type {Array<{ id: number, nodes: number[], tags: Record<string, string> }>} */
	const ways = [];
	for (const raw of elements) {
		if (typeof raw !== 'object' || raw === null) throw new Error('an Overpass element is not an object');
		const el = /** @type {Record<string, unknown>} */ (raw);
		if (!isPositiveInteger(el.id)) throw new Error(`${el.type} id ${JSON.stringify(el.id)} is not a positive integer`);
		if (el.type === 'node') {
			if (!isCoordinate(el.lat, 90) || !isCoordinate(el.lon, 180)) throw new Error(`node ${el.id} has no valid coordinate`);
			nodes.set(el.id, { lat: el.lat, lon: el.lon, tags: checkedTags(el.tags, NODE_TAGS, `node ${el.id}`) });
		} else if (el.type === 'way') {
			if (!Array.isArray(el.nodes) || el.nodes.length < 2 || !el.nodes.every(isPositiveInteger)) {
				throw new Error(`way ${el.id}: its node list is not two or more positive integers`);
			}
			const tags = checkedTags(el.tags, LINE_TAGS, `way ${el.id}`);
			if (!runningRail(tags)) continue;
			ways.push({ id: el.id, nodes: [...el.nodes], tags });
		} else {
			throw new Error(`unexpected Overpass element type ${JSON.stringify(el.type)}`);
		}
	}
	const wanted = new Set(courseNodeIds);
	/** @type {Map<number, RailNode>} */
	const out = new Map();
	for (const way of ways.sort((a, b) => a.id - b.id)) {
		const missing = way.nodes.filter((id) => !nodes.has(id));
		if (missing.length) throw new Error(`way ${way.id}: response omits node(s) ${missing.slice(0, 5).join(', ')}`);
		way.nodes.forEach((id, k) => {
			if (!wanted.has(id)) return;
			/** @type {RailArm[]} */
			const arms = [];
			for (const j of [k - 1, k + 1]) {
				if (j < 0 || j >= way.nodes.length || way.nodes[j] === id) continue;
				const n = /** @type {{ lat: number, lon: number }} */ (nodes.get(way.nodes[j]));
				arms.push({ node: way.nodes[j], lat: n.lat, lon: n.lon });
			}
			if (arms.length === 0) return;
			const node = /** @type {{ tags: Record<string, string> }} */ (nodes.get(id));
			const entry = out.get(id) ?? { tags: node.tags, lines: [] };
			entry.lines.push({ id: way.id, tags: way.tags, arms });
			out.set(id, entry);
		});
	}
	return Object.fromEntries([...out.entries()].sort(([a], [b]) => a - b).map(([id, v]) => [String(id), v]));
}

/** How far past a park's outermost node its railway bounding box reaches, in degrees (about 110 m). */
export const RAIL_BOX_PAD_DEG = 0.001;

/**
 * A snapshot's node bounding box, padded by `RAIL_BOX_PAD_DEG`, as Overpass's
 * `(south,west,north,east)`. Every railway that shares a node with the course
 * has that node inside it.
 *
 * @param {Record<string, { lat: number, lon: number }>} nodes
 * @returns {[number, number, number, number]}
 */
export function railBox(nodes) {
	const all = Object.values(nodes);
	if (all.length === 0) throw new Error('the snapshot has no nodes');
	const lats = all.map((n) => n.lat);
	const lons = all.map((n) => n.lon);
	const r = (/** @type {number} */ x) => Math.round(x * 1e5) / 1e5;
	return [
		r(Math.min(...lats) - RAIL_BOX_PAD_DEG),
		r(Math.min(...lons) - RAIL_BOX_PAD_DEG),
		r(Math.max(...lats) + RAIL_BOX_PAD_DEG),
		r(Math.max(...lons) + RAIL_BOX_PAD_DEG),
	];
}

/**
 * One Overpass query for every running railway in any of `boxes`, with all
 * their nodes, so `parseRailCrossings` can read each park's crossings out of
 * one response: a whole catalogue is one request rather than one a park.
 *
 * @param {Array<[number, number, number, number]>} boxes
 */
export function railBoxQuery(boxes) {
	return [
		'[out:json][timeout:600];',
		'(',
		...boxes.map((b) => `way[railway~"${RAIL_FETCH_PATTERN}"](${b.join(',')});`),
		')->.rails;',
		'.rails out body;',
		'node(w.rails);',
		'out body;',
	].join('\n');
}

/**
 * The railway the course crosses at a node, entering from `prev` and leaving
 * to `next`, or null when it crosses none there. `main` is whether any line
 * crossed is a main line; `mapped` whether the node is a mapped crossing
 * (`MAPPED_CROSSINGS`); `line` the lowest way id crossed, for the gate's
 * detail; `lines` every way id crossed, which tells a second track of the same
 * pass from a re-crossing of the same line.
 *
 * @param {RailNode | undefined} entry the snapshot's `rail_crossings.nodes[id]`
 * @param {{ lat: number, lon: number }} here
 * @param {{ id: number, lat: number, lon: number }} prev
 * @param {{ id: number, lat: number, lon: number }} next
 * @returns {{ main: boolean, mapped: boolean, line: number, lines: number[], name: string | null } | null}
 */
export function railCrossingAt(entry, here, prev, next) {
	if (!entry) return null;
	// A line the course runs along here (on a node of its own track) is not crossed.
	const lines = entry.lines.filter((l) => runningRail(l.tags) && !l.arms.some((a) => a.node === prev.id || a.node === next.id));
	// One line may be split into two ways at the crossing, each with one arm: read them together.
	if (!pathSpans(here, prev, next, lines.flatMap((l) => l.arms))) return null;
	const crossed = [...lines].sort((a, b) => a.id - b.id);
	const first = crossed[0];
	return {
		main: crossed.some((l) => mainLine(l.tags)),
		mapped: MAPPED_CROSSINGS.includes(entry.tags.railway),
		line: first.id,
		lines: crossed.map((l) => l.id),
		name: first.tags.name?.trim() || null,
	};
}
