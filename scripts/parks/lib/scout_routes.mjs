// The scouting tool's route search, pure (issue #1431; method in #1430
// § "How the routes were found" and #1433 § "What worth running means").
//
// For each race distance and lap count, a lap of distance / laps is built from
// the junction graph (`scout_network.mjs`) as one of:
//   - `loop`: the longest no-repeat loop that fits, plus an out-and-back spur
//     that makes up the rest (turning mid-trail if it has to);
//   - `two_loops`: two loops that share no trail, joined by the shortest stem
//     between them (run out and back), plus a spur: a pruned tour of a
//     network one loop cannot cover.
// A lap's backtracking is the share of it that re-runs trail the same lap
// already ran, which is what the go-live gate's `backtrackShare` measures on
// a built course. It rates Build at the gate's `BACKTRACK_MAX` or less, Maybe
// at `MAYBE_MAX` or less, Drop above. The lap counts tried and the long-lap
// floor are the gate's (`MAX_LAPS`, `LONG_LAP_MIN_M`), so a Build pick is one
// the gate's backtrack and lap checks would pass.
//
// Unit tests: scout_routes.test.mjs.

import { RACE_DISTANCES_M } from './course_geometry.mjs';
import { BACKTRACK_MAX, LONG_DISTANCES, LONG_LAP_MIN_M, MAX_LAPS } from './golive_gate.mjs';

/** The backtracking share up to which a lap rates Maybe (#1430); over it, Drop. */
export const MAYBE_MAX = 0.3;
/** The distances a scout plans, in table order. */
export const SCOUT_DISTANCES = Object.freeze(['5k', '10k', 'half', 'marathon']);
/** How many DFS steps the loop search may take per lap length, shared evenly between start nodes, before it settles for the loops found so far. */
export const CYCLE_SEARCH_BUDGET = 20_000_000;
/** Rounding slack in metres: a loop this much over the lap still fits it exactly. */
const LENGTH_EPSILON_M = 0.01;
/** How many of the longest loops are paired up in the two-loop search. */
const PAIR_POOL = 40;

/**
 * @typedef {import('./scout_network.mjs').Network} Network
 * @typedef {import('./scout_network.mjs').Edge} Edge
 * @typedef {{ edges: number[], nodes: number[], m: number }} Cycle
 * @typedef {{ edges: number[], m: number, from: number }} Spur
 * @typedef {{
 *   shape: 'loop' | 'two_loops',
 *   lapM: number,
 *   loopM: number,
 *   repeatM: number,
 *   share: number,
 *   start: number,
 *   loopVia: number[],
 *   edges: number[],
 *   spur: Spur | null,
 * }} Lap
 * @typedef {{ distance: string, laps: number, lap: Lap, rating: 'Build' | 'Maybe' | 'Drop' } | { distance: string, laps: null, lap: null, rating: null, why: string }} Pick
 */

/** @param {number} share */
export function rate(share) {
	if (share <= BACKTRACK_MAX) return 'Build';
	if (share <= MAYBE_MAX) return 'Maybe';
	return 'Drop';
}

/**
 * @param {Network} net
 * @param {number} edgeId
 * @param {number} from
 */
function otherEnd(net, edgeId, from) {
	const e = net.edges[edgeId];
	return e.a === from ? e.b : e.a;
}

/**
 * Every simple loop (no node twice) of `maxM` or less that the search reaches
 * within `budget` steps, longest first. A loop is found from its lowest node
 * only, and pruned as soon as the straight line home cannot fit.
 *
 * @param {Network} net
 * @param {number} maxM
 * @param {{ budget?: number }} [options]
 * @returns {{ cycles: Cycle[], truncated: boolean }}
 */
export function findCycles(net, maxM, { budget = CYCLE_SEARCH_BUDGET } = {}) {
	const core = twoCore(net);
	const order = [...core].sort((x, y) => x - y);
	const perStart = Math.max(1, Math.ceil(budget / Math.max(order.length, 1)));
	/** @type {Map<string, Cycle>} */
	const found = new Map();
	let truncated = false;
	for (const s of order) {
		// The graph distance home is a lower bound on any way back, so a
		// path that cannot get home within the lap stops there.
		const home = shortestFrom(net, [s], new Set());
		let steps = 0;
		let spent = false;
		/** @type {number[]} */
		const pathNodes = [s];
		/** @type {number[]} */
		const pathEdges = [];
		const onPath = new Set([s]);
		const usedEdges = new Set();
		const dfs = (/** @type {number} */ at, /** @type {number} */ m) => {
			for (const eid of net.adj.get(at) ?? []) {
				if (++steps > perStart) {
					spent = true;
					return;
				}
				if (usedEdges.has(eid)) continue;
				const e = net.edges[eid];
				const to = otherEnd(net, eid, at);
				const total = m + e.m;
				if (total > maxM) continue;
				if (to === s) {
					const edges = [...pathEdges, eid];
					const key = [...edges].sort((x, y) => x - y).join(',');
					if (!found.has(key)) found.set(key, { edges, nodes: [...pathNodes, s], m: total });
					continue;
				}
				if (to < s || onPath.has(to) || !core.has(to)) continue;
				if (total + (home.get(to)?.m ?? Infinity) > maxM) continue;
				onPath.add(to);
				usedEdges.add(eid);
				pathNodes.push(to);
				pathEdges.push(eid);
				dfs(to, total);
				pathNodes.pop();
				pathEdges.pop();
				usedEdges.delete(eid);
				onPath.delete(to);
				if (spent) return;
			}
		};
		dfs(s, 0);
		truncated ||= spent;
	}
	return { cycles: [...found.values()].sort((x, y) => y.m - x.m || x.edges.length - y.edges.length), truncated };
}

/**
 * The junctions that can lie on a loop: what is left after dead ends are
 * peeled off, repeatedly.
 *
 * @param {Network} net
 */
function twoCore(net) {
	/** @type {Map<number, number>} */
	const degree = new Map();
	for (const [id, list] of net.adj) degree.set(id, list.reduce((d, eid) => d + (net.edges[eid].a === net.edges[eid].b ? 2 : 1), 0));
	const core = new Set(net.adj.keys());
	const queue = [...core].filter((id) => (degree.get(id) ?? 0) < 2);
	while (queue.length > 0) {
		const id = /** @type {number} */ (queue.pop());
		if (!core.has(id)) continue;
		core.delete(id);
		for (const eid of net.adj.get(id) ?? []) {
			const to = otherEnd(net, eid, id);
			if (!core.has(to)) continue;
			const d = (degree.get(to) ?? 0) - 1;
			degree.set(to, d);
			if (d < 2) queue.push(to);
		}
	}
	return core;
}

/**
 * Multi-source shortest paths over the edges not in `blocked`.
 *
 * @param {Network} net
 * @param {Iterable<number>} sources
 * @param {Set<number>} blocked
 */
function shortestFrom(net, sources, blocked) {
	/** @type {Map<number, { m: number, via: number | null, prev: number | null }>} */
	const best = new Map();
	const open = [];
	for (const s of sources) {
		best.set(s, { m: 0, via: null, prev: null });
		open.push(s);
	}
	const done = new Set();
	while (open.length > 0) {
		open.sort((x, y) => /** @type {any} */ (best.get(x)).m - /** @type {any} */ (best.get(y)).m);
		const u = /** @type {number} */ (open.shift());
		if (done.has(u)) continue;
		done.add(u);
		const mu = /** @type {any} */ (best.get(u)).m;
		for (const eid of net.adj.get(u) ?? []) {
			if (blocked.has(eid)) continue;
			const to = otherEnd(net, eid, u);
			const d = mu + net.edges[eid].m;
			const seen = best.get(to);
			if (!seen || d < seen.m) {
				best.set(to, { m: d, via: eid, prev: u });
				open.push(to);
			}
		}
	}
	return best;
}

/**
 * @param {Map<number, { m: number, via: number | null, prev: number | null }>} tree
 * @param {number} to
 */
function treePath(tree, to) {
	/** @type {number[]} */
	const edges = [];
	let at = to;
	for (;;) {
		const step = /** @type {any} */ (tree.get(at));
		if (step.via === null) return { edges: edges.reverse(), root: at };
		edges.push(step.via);
		at = step.prev;
	}
}

/**
 * An out-and-back of `m` metres (each way) from one of `nodes`, over edges
 * not in `blocked`, or null when none reaches that far. It may turn partway
 * along its last edge; `edges` lists every edge it touches.
 *
 * @param {Network} net
 * @param {Set<number>} nodes
 * @param {Set<number>} blocked
 * @param {number} m
 * @returns {Spur | null}
 */
export function spurFrom(net, nodes, blocked, m) {
	if (m <= 0) return null;
	const tree = shortestFrom(net, nodes, blocked);
	/** @type {{ reach: number, node: number, edge: number } | null} */
	let best = null;
	for (const [u, { m: du, via }] of tree) {
		for (const eid of net.adj.get(u) ?? []) {
			if (blocked.has(eid) || eid === via) continue;
			const reach = du + net.edges[eid].m;
			if (reach >= m - LENGTH_EPSILON_M && (best === null || reach < best.reach || (reach === best.reach && eid < best.edge))) best = { reach, node: u, edge: eid };
		}
	}
	if (best === null) return null;
	const { edges, root } = treePath(tree, best.node);
	/** @type {number[]} */
	const walked = [];
	let run = 0;
	for (const eid of [...edges, best.edge]) {
		walked.push(eid);
		run += net.edges[eid].m;
		if (run >= m - LENGTH_EPSILON_M) break;
	}
	return { edges: walked, m, from: root };
}

/**
 * The best lap of `lapM` the graph offers: the least backtracking over the
 * single-loop and two-loop shapes, or null when no loop fits.
 *
 * @param {Network} net
 * @param {number} lapM
 * @param {{ budget?: number }} [options]
 * @returns {{ lap: Lap | null, truncated: boolean }}
 */
export function bestLap(net, lapM, options = {}) {
	const { cycles, truncated } = findCycles(net, lapM + LENGTH_EPSILON_M, options);
	/** @type {Lap | null} */
	let best = null;
	const consider = (/** @type {Lap} */ lap) => {
		if (best === null || lap.share < best.share - 1e-9 || (Math.abs(lap.share - best.share) < 1e-9 && lap.shape === 'loop' && best.shape !== 'loop')) best = lap;
	};
	// Longest first, so the first loop whose spur fits is the best single loop.
	for (const c of cycles) {
		const rest = lapM - c.m;
		const spur = rest > LENGTH_EPSILON_M ? spurFrom(net, new Set(c.nodes), new Set(c.edges), rest / 2) : null;
		if (rest > LENGTH_EPSILON_M && spur === null) continue;
		const repeatM = rest / 2;
		consider({
			shape: 'loop',
			lapM,
			loopM: c.m,
			repeatM,
			share: repeatM / lapM,
			start: spur?.from ?? c.nodes[0],
			loopVia: c.nodes,
			edges: c.edges,
			spur,
		});
		break;
	}
	const pool = cycles.slice(0, PAIR_POOL);
	for (let i = 0; i < pool.length; i++) {
		for (let j = i + 1; j < pool.length; j++) {
			const [c1, c2] = [pool[i], pool[j]];
			if (c1.m + c2.m > lapM) continue;
			const e1 = new Set(c1.edges);
			if (c2.edges.some((e) => e1.has(e))) continue;
			const blocked = new Set([...c1.edges, ...c2.edges]);
			const n2 = new Set(c2.nodes);
			const tree = shortestFrom(net, new Set(c1.nodes), blocked);
			let stemTo = null;
			let stemM = Infinity;
			for (const n of n2) {
				const t = tree.get(n);
				if (t && t.m < stemM) {
					stemM = t.m;
					stemTo = n;
				}
			}
			if (stemTo === null || c1.m + c2.m + 2 * stemM > lapM) continue;
			const stem = treePath(tree, stemTo);
			const rest = lapM - c1.m - c2.m - 2 * stemM;
			const repeatM = stemM + rest / 2;
			if (best !== null && repeatM / lapM >= best.share) continue;
			const used = new Set([...blocked, ...stem.edges]);
			const spur = rest > LENGTH_EPSILON_M ? spurFrom(net, new Set([...c1.nodes, ...c2.nodes]), used, rest / 2) : null;
			if (rest > LENGTH_EPSILON_M && spur === null) continue;
			consider({
				shape: 'two_loops',
				lapM,
				loopM: c1.m + c2.m,
				repeatM,
				share: repeatM / lapM,
				start: c1.nodes[0],
				loopVia: [...c1.nodes, ...c2.nodes],
				edges: [...c1.edges, ...stem.edges, ...c2.edges],
				spur,
			});
		}
	}
	return { lap: best, truncated };
}

/**
 * The pick for one race distance: the fewest laps (up to the gate's
 * `MAX_LAPS`) whose lap rates Build; failing that, the lap count with the
 * least backtracking.
 *
 * @param {Network} net
 * @param {string} distance a `RACE_DISTANCES_M` key
 * @param {{ budget?: number, cache?: Map<number, { lap: Lap | null, truncated: boolean }> }} [options]
 * @returns {Pick & { truncated: boolean }}
 */
export function planDistance(net, distance, { budget, cache = new Map() } = {}) {
	const totalM = RACE_DISTANCES_M[/** @type {keyof typeof RACE_DISTANCES_M} */ (distance)];
	const maxLaps = MAX_LAPS[/** @type {keyof typeof MAX_LAPS} */ (distance)];
	if (totalM === undefined || maxLaps === undefined) throw new Error(`no race distance or lap limit for ${distance}`);
	/** @type {{ laps: number, lap: Lap } | null} */
	let fallback = null;
	let truncated = false;
	for (let laps = 1; laps <= maxLaps; laps++) {
		const lapM = totalM / laps;
		if (LONG_DISTANCES.includes(distance) && lapM < LONG_LAP_MIN_M) break;
		const key = Math.round(lapM);
		let found = cache.get(key);
		if (!found) {
			found = bestLap(net, lapM, { budget });
			cache.set(key, found);
		}
		truncated ||= found.truncated;
		const lap = found.lap;
		if (!lap) continue;
		if (lap.share <= BACKTRACK_MAX) return { distance, laps, lap, rating: 'Build', truncated };
		if (fallback === null || lap.share < fallback.lap.share - 1e-9) fallback = { laps, lap };
	}
	if (fallback) return { distance, laps: fallback.laps, lap: fallback.lap, rating: rate(fallback.lap.share), truncated };
	return { distance, laps: null, lap: null, rating: null, why: `no loop fits in up to ${maxLaps} lap${maxLaps === 1 ? '' : 's'}`, truncated };
}

/**
 * The OSM ways and check items a lap uses, for seeding a `park.json`.
 *
 * @param {Network} net
 * @param {Lap} lap
 */
export function lapWays(net, lap) {
	const all = [...lap.edges, ...(lap.spur?.edges ?? [])];
	/** @type {Set<number>} */
	const ways = new Set();
	/** @type {Set<string>} */
	const checks = new Set();
	for (const eid of all) {
		for (const w of net.edges[eid].wayIds) ways.add(w);
		for (const c of net.edges[eid].checks) checks.add(c);
	}
	return { osmWays: [...ways].sort((x, y) => x - y), checks: [...checks].sort() };
}

/** @param {number} m */
function km(m) {
	return `${(m / 1000).toFixed(1)} km`;
}

/**
 * One table cell, in the issues' form: "one 5.0 km lap, 1%" or "2 × 10.6 km, 0%".
 *
 * @param {Pick} pick
 */
export function cell(pick) {
	if (!pick.lap) return '–';
	const share = `${Math.round(pick.lap.share * 100)}%`;
	const laps = pick.laps === 1 ? `one ${km(pick.lap.lapM)} lap` : `${pick.laps} × ${km(pick.lap.lapM)}`;
	return `${laps}, ${share} (${pick.rating})`;
}

/**
 * The scout's report: the table row, then each pick's ways and checks.
 *
 * @param {string} name
 * @param {Network} net
 * @param {Array<Pick & { truncated?: boolean }>} picks
 */
export function formatReport(name, net, picks) {
	const lines = [
		`## ${name}`,
		'',
		`Trail in the network: ${km(net.trailM)}; ${net.edges.length} trail edges between junctions.`,
		'',
		'| Park | 5K | 10K | Half | Marathon |',
		'|---|---|---|---|---|',
		`| ${name} | ${SCOUT_DISTANCES.map((d) => {
			const p = picks.find((x) => x.distance === d);
			return p ? cell(p) : '–';
		}).join(' | ')} |`,
		'',
	];
	const used = new Set();
	for (const p of picks) {
		if (!p.lap) {
			lines.push(`- **${p.distance}**: ${'why' in p ? p.why : 'no loop fits'}.`);
			continue;
		}
		const { osmWays, checks } = lapWays(net, p.lap);
		for (const c of checks) used.add(c);
		const shape = p.lap.shape === 'loop' ? `a ${km(p.lap.loopM)} loop` : `two loops (${km(p.lap.loopM)}) and a stem`;
		const spur = p.lap.spur && p.lap.spur.m >= 1 ? `, ${Math.round(p.lap.spur.m)} m spur from node ${p.lap.spur.from}` : '';
		lines.push(`- **${p.distance}**: ${shape}${spur}; start node ${p.lap.start}.`);
		lines.push(`  - osm_ways: ${JSON.stringify(osmWays)}`);
		lines.push(`  - loop_via (junctions): ${JSON.stringify(p.lap.loopVia)}`);
		if (checks.length > 0) lines.push(`  - uses: ${checks.join(', ')}`);
		if (p.truncated) lines.push('  - the loop search hit its step budget; a longer loop may exist.');
	}
	const checks = net.checks.filter((c) => used.has(c.id));
	if (checks.length > 0) {
		lines.push('', 'Check these (each is a likely OSM fix):', '');
		for (const c of checks) {
			const ways = c.wayIds.length > 0 ? ` (ways ${c.wayIds.join(', ')})` : '';
			lines.push(`- ${c.id}: nodes ${c.nodes.join('-')}${ways}: ${c.note}`);
		}
	}
	const pickedWays = new Set(picks.flatMap((p) => (p.lap ? lapWays(net, p.lap).osmWays : [])));
	const warned = net.warnings.filter((w) => pickedWays.has(w.wayId));
	if (warned.length > 0) {
		lines.push('', 'Foot access to confirm on the land manager\'s map:', '');
		for (const w of warned) lines.push(`- way ${w.wayId}: ${w.reason}`);
	}
	return lines.join('\n');
}
