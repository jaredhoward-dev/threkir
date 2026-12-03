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
// Where no spur on new trail is long enough, a long loop may take one that
// carries on over its own trail (`mixedSpurFrom`), re-running that part both
// ways; its share is the gate's `backtrackShare` of the walk.
// A lap's backtracking is the share of it that re-runs trail the same lap
// already ran, which is what the go-live gate's `backtrackShare` measures on
// a built course. It rates Build at the gate's `BACKTRACK_MAX` or less, Maybe
// at `MAYBE_MAX` or less, Drop above. The lap counts tried and the long-lap
// floor are the gate's (`MAX_LAPS`, `LONG_LAP_MIN_M`), so a Build pick is one
// the gate's backtrack and lap checks would pass.
//
// Unit tests: scout_routes.test.mjs.

import { RACE_DISTANCES_M, haversineM } from './course_geometry.mjs';
import { BACKTRACK_MAX, LONG_DISTANCES, LONG_LAP_MIN_M, MAX_LAPS, backtrackShare } from './golive_gate.mjs';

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
 *   walk: number[],
 *   walkM: number,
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
 * An out-and-back of `m` metres (each way) for a loop whose own trail
 * (`loopEdges`) must carry part of it, because no spur on new trail alone
 * reaches that far (`spurFrom` gave null). Its out leg runs as much new trail
 * as it can, the shortest way from the loop and on to the far end of one more
 * trail edge, then carries on over any trail but what it just ran, so the
 * lap re-runs that rest twice, not once. Null when nothing reaches `m`.
 * `newM` is the new trail its out leg runs.
 *
 * @param {Network} net
 * @param {Set<number>} loopNodes
 * @param {Set<number>} loopEdges
 * @param {number} m
 * @returns {(Spur & { newM: number }) | null}
 */
export function mixedSpurFrom(net, loopNodes, loopEdges, m) {
	if (m <= 0) return null;
	const tree = shortestFrom(net, loopNodes, loopEdges);
	/** @type {(Spur & { newM: number }) | null} */
	let best = null;
	const tryFrom = (/** @type {number[]} */ newEdges, /** @type {number} */ root, /** @type {number} */ at, /** @type {number} */ newM) => {
		if (best !== null && newM <= best.newM + 1e-9) return;
		const rest = spurFrom(net, new Set([at]), new Set(newEdges), m - newM);
		if (rest !== null) best = { edges: [...newEdges, ...rest.edges], m, from: root, newM };
	};
	for (const [u, { m: du, via }] of tree) {
		const { edges, root } = treePath(tree, u);
		tryFrom(edges, root, u, du);
		for (const eid of net.adj.get(u) ?? []) {
			if (loopEdges.has(eid) || eid === via) continue;
			const reach = du + net.edges[eid].m;
			if (reach < m - LENGTH_EPSILON_M) tryFrom([...edges, eid], root, otherEnd(net, eid, u), reach);
		}
	}
	return best;
}

/** How far apart `loop_via` pins may be along the walk (scripts/parks/README.md § Race courses). */
export const PIN_SPACING_M = 400;

/**
 * The OSM nodes along `edgeId` walked from `from`, without `from` itself.
 *
 * @param {Network} net
 * @param {number} edgeId
 * @param {number} from
 */
function traverse(net, edgeId, from) {
	const e = net.edges[edgeId];
	const path = e.a === from ? e.path : [...e.path].reverse();
	return path.slice(1);
}

/**
 * The node walk once round `cycle`, from and back to `start` (one of its nodes).
 *
 * @param {Network} net
 * @param {Cycle} cycle
 * @param {number} start
 */
function cycleWalk(net, cycle, start) {
	const k = cycle.nodes.indexOf(start);
	if (k < 0) throw new Error(`node ${start} is not on the loop`);
	const n = cycle.edges.length;
	const walk = [start];
	for (let i = 0; i < n; i++) {
		const idx = (k + i) % n;
		walk.push(...traverse(net, cycle.edges[idx], cycle.nodes[idx]));
	}
	return walk;
}

/**
 * The node walk along `edges` in order from `from`, stopping at the first
 * node at least `maxM` along (Infinity: to the end).
 *
 * @param {Network} net
 * @param {number[]} edges
 * @param {number} from
 * @param {number} [maxM]
 */
function chainWalk(net, edges, from, maxM = Infinity) {
	const walk = [from];
	let at = from;
	let m = 0;
	const pos = (/** @type {number} */ id) => ({ lat: net.nodes[String(id)].lat, lng: net.nodes[String(id)].lon });
	for (const eid of edges) {
		const e = net.edges[eid];
		for (const id of traverse(net, eid, at)) {
			m += haversineM(pos(walk[walk.length - 1]), pos(id));
			walk.push(id);
			if (m >= maxM - LENGTH_EPSILON_M) return walk;
		}
		at = e.a === at ? e.b : e.a;
	}
	return walk;
}

/**
 * `walk` with an out-and-back along `out` (which starts on a node of `walk`)
 * spliced in where the walk first reaches it.
 *
 * @param {number[]} walk
 * @param {number[]} out
 */
function splice(walk, out) {
	const at = walk.indexOf(out[0]);
	if (at < 0) throw new Error(`node ${out[0]} is not on the walk`);
	return [...walk.slice(0, at), ...out, ...[...out].reverse().slice(1), ...walk.slice(at + 1)];
}

/**
 * @param {Network} net
 * @param {number[]} walk
 */
function walkLengthM(net, walk) {
	let m = 0;
	for (let i = 1; i < walk.length; i++) {
		const [a, b] = [net.nodes[String(walk[i - 1])], net.nodes[String(walk[i])]];
		m += haversineM({ lat: a.lat, lng: a.lon }, { lat: b.lat, lng: b.lon });
	}
	return m;
}

/**
 * `loop_via` pins for a node walk, in the README's form: the start and the
 * node after it, every junction and the node after it, every turn (an out-and-back's far end) and
 * the node after it, a node at least every `PIN_SPACING_M`, and the end.
 * The build traces shortest paths between consecutive pins, so with a pin
 * this dense each hop has only the walk's own way to go.
 *
 * @param {Network} net
 * @param {number[]} walk
 */
export function pinsForWalk(net, walk) {
	const pos = (/** @type {number} */ id) => ({ lat: net.nodes[String(id)].lat, lng: net.nodes[String(id)].lon });
	/** @type {number[]} */
	const pins = [walk[0]];
	const push = (/** @type {number} */ id) => {
		if (pins[pins.length - 1] !== id) pins.push(id);
	};
	// The start is a junction too: pin the node after it, or a hop from the
	// start could take a shorter parallel trail than the walk's.
	if (walk.length > 2) push(walk[1]);
	let sincePin = 0;
	for (let i = 1; i < walk.length - 1; i++) {
		sincePin += haversineM(pos(walk[i - 1]), pos(walk[i]));
		const turn = walk[i - 1] === walk[i + 1];
		if (net.adj.has(walk[i]) || turn) {
			push(walk[i]);
			push(walk[i + 1]);
			sincePin = 0;
		} else if (sincePin >= PIN_SPACING_M) {
			push(walk[i]);
			sincePin = 0;
		}
	}
	push(walk[walk.length - 1]);
	return pins;
}

/**
 * The best lap of `lapM` the graph offers: the least backtracking over the
 * single-loop and two-loop shapes, or null when no loop fits. Its `walk` is
 * the node sequence it runs, from and back to `start`, a spur turning at the
 * first node at or past its length.
 *
 * @param {Network} net
 * @param {number} lapM
 * @param {{ budget?: number }} [options]
 * @returns {{ lap: Lap | null, truncated: boolean }}
 */
export function bestLap(net, lapM, options = {}) {
	const fitM = lapM + LENGTH_EPSILON_M;
	const { cycles, truncated } = findCycles(net, fitM, options);
	// A holder, not a `let`: TypeScript does not see a closure reassign a local.
	const pick = { best: /** @type {Lap | null} */ (null) };
	const bestShare = () => pick.best?.share ?? Infinity;
	const consider = (/** @type {Lap} */ lap) => {
		const best = pick.best;
		if (best === null || lap.share < best.share - 1e-9 || (Math.abs(lap.share - best.share) < 1e-9 && lap.shape === 'loop' && best.shape !== 'loop')) pick.best = lap;
	};
	const finish = (/** @type {number[]} */ base, /** @type {Spur | null} */ spur) => {
		const walk = spur ? splice(base, chainWalk(net, spur.edges, spur.from, spur.m)) : base;
		return { walk, walkM: walkLengthM(net, walk), loopVia: pinsForWalk(net, walk) };
	};
	// Longest first, so the first loop whose spur fits on new trail is the
	// best single loop with such a spur. A longer loop before it may still do
	// better with a spur that re-runs some of its own trail (mixedSpurFrom),
	// tried on the `PAIR_POOL` longest loops: the lap re-runs the spur's
	// return, plus its out leg wherever that is not new trail.
	for (const [k, c] of cycles.entries()) {
		const rest = Math.max(0, lapM - c.m);
		// No spur, however it runs, re-runs less than its own return.
		if (rest / 2 / lapM >= bestShare()) break;
		const spur = rest > LENGTH_EPSILON_M ? spurFrom(net, new Set(c.nodes), new Set(c.edges), rest / 2) : null;
		if (rest > LENGTH_EPSILON_M && spur === null) {
			const mixed = k < PAIR_POOL ? mixedSpurFrom(net, new Set(c.nodes), new Set(c.edges), rest / 2) : null;
			if (mixed === null) continue;
			const { newM, ...out } = mixed;
			const done = finish(cycleWalk(net, c, out.from), out);
			const share = backtrackShare(done.walk, net.nodes);
			consider({ shape: 'loop', lapM, loopM: c.m, repeatM: share * lapM, share, start: out.from, ...done, edges: c.edges, spur: out });
			continue;
		}
		const repeatM = rest / 2;
		const start = spur?.from ?? c.nodes[0];
		consider({
			shape: 'loop',
			lapM,
			loopM: c.m,
			repeatM,
			share: repeatM / lapM,
			start,
			...finish(cycleWalk(net, c, start), spur),
			edges: c.edges,
			spur,
		});
		break;
	}
	const pool = cycles.slice(0, PAIR_POOL);
	for (let i = 0; i < pool.length; i++) {
		for (let j = i + 1; j < pool.length; j++) {
			const [c1, c2] = [pool[i], pool[j]];
			if (c1.m + c2.m > fitM) continue;
			const e1 = new Set(c1.edges);
			if (c2.edges.some((e) => e1.has(e))) continue;
			const blocked = new Set([...c1.edges, ...c2.edges]);
			const n2 = new Set(c2.nodes);
			const tree = shortestFrom(net, new Set(c1.nodes), blocked);
			/** @type {number | null} */
			let stemTo = null;
			let stemM = Infinity;
			for (const n of n2) {
				const t = tree.get(n);
				if (t && t.m < stemM) {
					stemM = t.m;
					stemTo = n;
				}
			}
			if (stemTo === null || c1.m + c2.m + 2 * stemM > fitM) continue;
			const stem = treePath(tree, stemTo);
			const rest = Math.max(0, lapM - c1.m - c2.m - 2 * stemM);
			const repeatM = stemM + rest / 2;
			if (repeatM / lapM >= bestShare()) continue;
			const used = new Set([...blocked, ...stem.edges]);
			const spur = rest > LENGTH_EPSILON_M ? spurFrom(net, new Set([...c1.nodes, ...c2.nodes]), used, rest / 2) : null;
			if (rest > LENGTH_EPSILON_M && spur === null) continue;
			// Round loop one from the stem's foot, out the stem, round loop two, back down the stem.
			const out = chainWalk(net, stem.edges, stem.root);
			const loop2 = cycleWalk(net, c2, stemTo);
			const base = [...cycleWalk(net, c1, stem.root), ...out.slice(1), ...loop2.slice(1), ...[...out].reverse().slice(1)];
			consider({
				shape: 'two_loops',
				lapM,
				loopM: c1.m + c2.m,
				repeatM,
				share: repeatM / lapM,
				start: stem.root,
				...finish(base, spur),
				edges: [...c1.edges, ...stem.edges, ...c2.edges],
				spur,
			});
		}
	}
	return { lap: pick.best, truncated };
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
		lines.push(`  - loop_via: ${JSON.stringify(p.lap.loopVia)} (${km(p.lap.walkM)} as walked)`);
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
	const motor = warned.filter((w) => w.motor);
	if (motor.length > 0) {
		lines.push('', 'Pedestrian ways open to motor traffic (the build refuses each as designated):', '');
		for (const w of motor) lines.push(`- way ${w.wayId}: ${w.reason}`);
	}
	const foot = warned.filter((w) => !w.motor);
	if (foot.length > 0) {
		lines.push('', 'Foot access to confirm on the land manager\'s map:', '');
		for (const w of foot) lines.push(`- way ${w.wayId}: ${w.reason}`);
	}
	return lines.join('\n');
}
