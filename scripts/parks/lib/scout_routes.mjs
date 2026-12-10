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
// the gate's backtrack and lap checks would pass. A lap that needs a
// near-miss join wider than the gate's `JOIN_MAX_M` (only possible when the
// network was built with a wider `nearMissMaxM`) rates Drop, whatever its
// backtracking: the gate can never pass it.
//
// Each lap is planned `LEAD_IN_M` (out and back, shared over the laps) short
// of its share of the distance, and given a lead-in of twice that on trail the
// lap does not walk, so the build's cut puts the start well up the lead-in.
// A lap of exactly the distance leaves the lead-in a zero-length stub: the
// start lands on the loop's own closing edge, and a refetch moving a node by
// a centimetre can refuse the course (#1546, Frick Park). A pick whose start
// the build would refuse or the gate's `lead_in` check hold rates Drop
// (`leadInProblem`).
//
// Unit tests: scout_routes.test.mjs.

import { JOIN_MAX_M, RACE_DISTANCES_M, haversineM } from './course_geometry.mjs';
import { BACKTRACK_MAX, LEAD_IN_MIN_M, LONG_DISTANCES, LONG_LAP_MIN_M, MAX_LAPS, PARKING_MAX_M, backtrackShare } from './golive_gate.mjs';
import { RUNOUT_M, distanceToLineM } from './road_proximity.mjs';

/** The backtracking share up to which a lap rates Maybe (#1430); over it, Drop. */
export const MAYBE_MAX = 0.3;
/** The distances a scout plans, in table order. */
export const SCOUT_DISTANCES = Object.freeze(['5k', '10k', 'half', 'marathon']);
/** How many DFS steps the loop search may take per lap length, shared evenly between start nodes, before it settles for the loops found so far. */
export const CYCLE_SEARCH_BUDGET = 20_000_000;
/**
 * How far from the lap a pick's start sits: each lap is planned short of its
 * share of the distance by twice this over the lap count, and the lead-in runs
 * twice this out on trail the lap does not walk, so the start lands this far
 * up a lead-in with as much again beyond it.
 */
export const LEAD_IN_M = 25;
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
 *   leadIn?: LeadIn | null,
 * }} Lap
 * @typedef {{ edges: number[], from: number, m: number, via: number[], walk: number[] }} LeadIn
 * @typedef {{ distance: string, laps: number, lap: Lap, rating: 'Build' | 'Maybe' | 'Drop', wideJoins?: string[], leadInProblem?: string } | { distance: string, laps: null, lap: null, rating: null, why: string }} Pick
 * @typedef {{ done: number, of: number, steps: number }} SearchProgress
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
 * `onProgress` is told after each start node how many are done and the
 * steps taken so far.
 *
 * @param {Network} net
 * @param {number} maxM
 * @param {{ budget?: number, onProgress?: (p: SearchProgress) => void, through?: number }} [options] `through`: keep only loops through this node
 * @returns {{ cycles: Cycle[], truncated: boolean }}
 */
export function findCycles(net, maxM, { budget = CYCLE_SEARCH_BUDGET, onProgress, through } = {}) {
	if (!(Number.isInteger(budget) && budget > 0)) throw new Error(`the step budget must be a positive whole number, not ${budget}`);
	const core = twoCore(net);
	const order = [...core].sort((x, y) => x - y);
	const perStart = Math.max(1, Math.ceil(budget / Math.max(order.length, 1)));
	/** @type {Map<string, Cycle>} */
	const found = new Map();
	let truncated = false;
	let totalSteps = 0;
	for (const [k, s] of order.entries()) {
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
		totalSteps += Math.min(steps, perStart);
		onProgress?.({ done: k + 1, of: order.length, steps: totalSteps });
	}
	// A search seeded from `through` alone, with the lowest-node prune off,
	// walks every simple path through it and found nothing in 20 M steps at
	// Poor Farm; the pruned search over every start, filtered, is the same
	// set of loops at the usual cost (planFromLot, #1431).
	const cycles = [...found.values()].filter((c) => through === undefined || c.nodes.includes(through));
	return { cycles: cycles.sort((x, y) => y.m - x.m || x.edges.length - y.edges.length), truncated };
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
 * @param {{ budget?: number, onProgress?: (p: SearchProgress) => void, through?: number, blocked?: Set<number> }} [options] `blocked`: edges neither the loop nor its spur may use (a lead-in fixed in advance)
 * @returns {{ lap: Lap | null, truncated: boolean }}
 */
export function bestLap(net, lapM, options = {}) {
	const fitM = lapM + LENGTH_EPSILON_M;
	const { blocked = new Set(), ...search } = options;
	const found = findCycles(net, fitM, search);
	// A loop over a blocked edge would run the fixed lead-in's own trail
	// again: Poor Farm's first lot 5K turned back down its start trail for
	// 170 m at the junction (decisions § 2905).
	const cycles = found.cycles.filter((c) => !c.edges.some((e) => blocked.has(e)));
	const { truncated } = found;
	const keepOut = (/** @type {Iterable<number>} */ edges) => new Set([...blocked, ...edges]);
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
		const spur = rest > LENGTH_EPSILON_M ? spurFrom(net, new Set(c.nodes), keepOut(c.edges), rest / 2) : null;
		if (rest > LENGTH_EPSILON_M && spur === null) {
			const mixed = k < PAIR_POOL ? mixedSpurFrom(net, new Set(c.nodes), keepOut(c.edges), rest / 2) : null;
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
			const pair = keepOut([...c1.edges, ...c2.edges]);
			const n2 = new Set(c2.nodes);
			const tree = shortestFrom(net, new Set(c1.nodes), pair);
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
			const used = new Set([...pair, ...stem.edges]);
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
 * The near-miss joins wider than the gate's `JOIN_MAX_M` that a lap (its
 * loop, spur and lead-in) walks: none unless the network was built with a
 * wider `nearMissMaxM`.
 *
 * @param {Network} net
 * @param {Lap} lap
 */
export function wideJoins(net, lap) {
	const used = new Set(lapEdges(lap).flatMap((eid) => net.edges[eid].checks));
	return net.checks.filter((c) => c.kind === 'join' && c.m > JOIN_MAX_M && used.has(c.id)).map((c) => c.id);
}

/** @param {Lap} lap */
function lapEdges(lap) {
	return [...lap.edges, ...(lap.spur?.edges ?? []), ...(lap.leadIn?.edges ?? [])];
}

/**
 * A lead-in for `lap`: an out-and-back of at least `minM` from a node of its
 * walk over trail the lap does not walk, its `via` pins running from its far
 * end to the lap and its `walk` from the lap out, or null when no such trail
 * reaches that far.
 *
 * @param {Network} net
 * @param {Lap} lap
 * @param {number} minM
 * @returns {LeadIn | null}
 */
export function leadInFor(net, lap, minM) {
	if (minM <= 0) return null;
	const spur = spurFrom(net, new Set(lap.walk), new Set([...lap.edges, ...(lap.spur?.edges ?? [])]), minM);
	if (spur === null) return null;
	const out = chainWalk(net, spur.edges, spur.from, spur.m);
	return { edges: spur.edges, from: spur.from, m: walkLengthM(net, out), via: pinsForWalk(net, [...out].reverse()), walk: out };
}

/**
 * Why the build or the gate would refuse `lap` run `laps` times over
 * `totalM` with its lead-in, or null when neither would. The build's cut
 * puts the start line `runM` = (distance - laps x lap) / 2 up the lead-in,
 * whatever the lead-in's length: past its end the build refuses the course,
 * and under `LEAD_IN_MIN_M` up it, or that near any part of the lap in a
 * straight line, the gate's `lead_in` check holds it.
 *
 * @param {Network} net
 * @param {Lap} lap
 * @param {number} laps
 * @param {number} totalM
 * @returns {string | null}
 */
export function leadInProblem(net, lap, laps, totalM) {
	const runM = (totalM - laps * lap.walkM) / 2;
	if (!lap.leadIn) return 'no lead-in: no trail off the lap reaches far enough';
	if (runM < LEAD_IN_MIN_M) return `the start would sit ${runM.toFixed(1)} m up the lead-in, under the gate's ${LEAD_IN_MIN_M} m`;
	if (runM > lap.leadIn.m) return `the start would sit ${runM.toFixed(1)} m up a ${lap.leadIn.m.toFixed(1)} m lead-in, past its end`;
	const pos = (/** @type {number} */ id) => ({ lat: net.nodes[String(id)].lat, lng: net.nodes[String(id)].lon });
	const start = pointAlong(lap.leadIn.walk.map(pos), runM);
	const offM = distanceToLineM(start, lap.walk.map(pos));
	if (offM < LEAD_IN_MIN_M) return `the start would sit ${offM.toFixed(1)} m from the lap, under the gate's ${LEAD_IN_MIN_M} m`;
	return null;
}

/**
 * The point `m` metres along a polyline (its end when it is shorter).
 *
 * @param {Array<{ lat: number, lng: number }>} line
 * @param {number} m
 */
function pointAlong(line, m) {
	let left = m;
	for (let i = 1; i < line.length; i++) {
		const seg = haversineM(line[i - 1], line[i]);
		if (left <= seg && seg > 0) {
			const t = left / seg;
			return { lat: line[i - 1].lat + t * (line[i].lat - line[i - 1].lat), lng: line[i - 1].lng + t * (line[i].lng - line[i - 1].lng) };
		}
		left -= seg;
	}
	return line[line.length - 1];
}

/**
 * Where the build's cut puts a pick's start: `runM` = (distance - laps x lap) / 2
 * up its lead-in from the lap (null with no lead-in), and how far that is from
 * the nearest public car park the scout saw (`parseOverpass`'s `lots`; null
 * when there are none). A start over the gate's `PARKING_MAX_M` from every lot
 * is one the gate's `parking` check would hold (issue #1431).
 *
 * @param {Network} net
 * @param {Pick} pick
 * @param {import('./scout_network.mjs').Lot[]} lots
 * @returns {{ start: { lat: number, lng: number }, lot: import('./scout_network.mjs').Lot | null, m: number | null, held: boolean } | null}
 */
export function startParking(net, pick, lots) {
	if (!pick.lap?.leadIn || pick.laps === null) return null;
	const runM = (RACE_DISTANCES_M[/** @type {keyof typeof RACE_DISTANCES_M} */ (pick.distance)] - pick.laps * pick.lap.walkM) / 2;
	const line = pick.lap.leadIn.walk.map((id) => ({ lat: net.nodes[String(id)].lat, lng: net.nodes[String(id)].lon }));
	const start = pointAlong(line, runM);
	let best = null;
	for (const lot of lots) {
		const m = haversineM(start, lot);
		if (best === null || m < best.m) best = { lot, m };
	}
	return { start, lot: best?.lot ?? null, m: best === null ? null : Math.round(best.m), held: best === null || best.m > PARKING_MAX_M };
}

/**
 * `lap` with `leadIn` attached and its walk and pins starting where the
 * lead-in meets it.
 *
 * @param {Network} net
 * @param {Lap} lap
 * @param {LeadIn | null} leadIn
 * @returns {Lap}
 */
function withLeadIn(net, lap, leadIn) {
	if (leadIn === null) return { ...lap, leadIn };
	const at = lap.walk.indexOf(leadIn.from);
	const walk = at <= 0 ? lap.walk : [...lap.walk.slice(at), ...lap.walk.slice(1, at + 1)];
	return { ...lap, start: leadIn.from, walk, loopVia: pinsForWalk(net, walk), leadIn };
}

/**
 * The pick for one race distance: the fewest laps (up to the gate's
 * `MAX_LAPS`) whose lap rates Build; failing that, the lap count with the
 * least backtracking. A lap that needs a join wider than the gate's is kept
 * only when no other lap count has a lap at all, rated Drop with the joins
 * named. Each lap is planned `(distance - 2 * leadInM) / laps`, and given a
 * lead-in reaching `leadInM` past where the build's cut puts the start
 * (`leadInFor`); a lap with no such lead-in, or whose start the build or
 * the gate would refuse (`leadInProblem`), is kept only when no other lap
 * count has a usable one, rated Drop with the reason. `leadInM` 0 plans laps
 * of the whole distance with no lead-in and rates backtracking alone: the
 * start then lands on the lap, so every such pick still needs a lead-in
 * before the gate's `lead_in` check passes it.
 *
 * `onSearch` hears each lap length as its search starts and ends (with the
 * time taken and whether the step budget ran out); `onProgress` is
 * `findCycles`'s.
 *
 * @param {Network} net
 * @param {string} distance a `RACE_DISTANCES_M` key
 * @param {{
 *   budget?: number,
 *   leadInM?: number,
 *   cache?: Map<number, { lap: Lap | null, truncated: boolean }>,
 *   onSearch?: (e: { distance: string, laps: number, lapM: number, done: boolean, ms?: number, truncated?: boolean }) => void,
 *   onProgress?: (p: SearchProgress) => void,
 * }} [options]
 * @returns {Pick & { truncated: boolean }}
 */
export function planDistance(net, distance, { budget, leadInM = LEAD_IN_M, cache = new Map(), onSearch, onProgress } = {}) {
	const totalM = RACE_DISTANCES_M[/** @type {keyof typeof RACE_DISTANCES_M} */ (distance)];
	const maxLaps = MAX_LAPS[/** @type {keyof typeof MAX_LAPS} */ (distance)];
	if (totalM === undefined || maxLaps === undefined) throw new Error(`no race distance or lap limit for ${distance}`);
	if (!(Number.isFinite(leadInM) && leadInM >= 0)) throw new Error(`the lead-in must be 0 m or more, not ${leadInM}`);
	/** @type {{ laps: number, lap: Lap } | null} */
	let fallback = null;
	/** @type {{ laps: number, lap: Lap, wide: string[] } | null} */
	let unusable = null;
	/** @type {{ laps: number, lap: Lap, problem: string } | null} */
	let noStart = null;
	let truncated = false;
	for (let laps = 1; laps <= maxLaps; laps++) {
		const lapM = (totalM - 2 * leadInM) / laps;
		if (LONG_DISTANCES.includes(distance) && lapM < LONG_LAP_MIN_M) break;
		const key = Math.round(lapM);
		let found = cache.get(key);
		if (!found) {
			onSearch?.({ distance, laps, lapM, done: false });
			const t0 = Date.now();
			found = bestLap(net, lapM, { budget, onProgress });
			onSearch?.({ distance, laps, lapM, done: true, ms: Date.now() - t0, truncated: found.truncated });
			cache.set(key, found);
		}
		truncated ||= found.truncated;
		if (!found.lap) continue;
		// The start sits (distance - laps x lap) / 2 up the lead-in, so the
		// lead-in must run that far and `leadInM` beyond it.
		const runM = (totalM - laps * found.lap.walkM) / 2;
		const lap = leadInM > 0 ? withLeadIn(net, found.lap, leadInFor(net, found.lap, runM + leadInM)) : found.lap;
		const wide = wideJoins(net, lap);
		if (wide.length > 0) {
			unusable ??= { laps, lap, wide };
			continue;
		}
		const problem = leadInM > 0 ? leadInProblem(net, lap, laps, totalM) : null;
		if (problem !== null) {
			noStart ??= { laps, lap, problem };
			continue;
		}
		if (lap.share <= BACKTRACK_MAX) return { distance, laps, lap, rating: 'Build', truncated };
		if (fallback === null || lap.share < fallback.lap.share - 1e-9) fallback = { laps, lap };
	}
	if (fallback) return { distance, laps: fallback.laps, lap: fallback.lap, rating: rate(fallback.lap.share), truncated };
	if (noStart) return { distance, laps: noStart.laps, lap: noStart.lap, rating: 'Drop', leadInProblem: noStart.problem, truncated };
	if (unusable) return { distance, laps: unusable.laps, lap: unusable.lap, rating: 'Drop', wideJoins: unusable.wide, truncated };
	return { distance, laps: null, lap: null, rating: null, why: `no loop fits in up to ${maxLaps} lap${maxLaps === 1 ? '' : 's'}`, truncated };
}

/**
 * How far in from the lot end of its lead-in a lot start sits, for every lap
 * count: twice the gate's `RUNOUT_M`, so the 30 m behind the start ends 30 m
 * short of the lot and the road that serves it (`end_runout` held Poor Farm's
 * 5K at 25 m in, decisions § 2905). A lead-in too short for that keeps the
 * start the gate's `LEAD_IN_MIN_M` from the junction instead.
 */
export const LOT_START_IN_M = 2 * RUNOUT_M;

/**
 * The pick for one race distance that starts at a car park (issue #1431,
 * decisions § 2899): the lead-in is fixed to the lot's own access, the trail
 * from `lotNode` (the trail node at the lot) to the nearest junction J that
 * can lie on a loop, S metres long; laps are searched through J only, each
 * `(distance - 2 (S - LOT_START_IN_M)) / laps` long, so the build's cut puts
 * the start `LOT_START_IN_M` in from the lot end of the lead-in. Rated as
 * `planDistance` rates: backtracking, wide joins and the lead_in check. Null
 * when `lotNode` is not in the network or reaches no junction.
 *
 * @param {Network} net
 * @param {string} distance
 * @param {{ lotNode: number, junction?: number, budget?: number, onSearch?: (e: { distance: string, laps: number, lapM: number, done: boolean, ms?: number, truncated?: boolean }) => void, onProgress?: (p: SearchProgress) => void }} options `junction`: the loop junction the lead-in runs to, in place of the nearest; null when a loop cannot pass it or the lot does not reach it
 * @returns {(Pick & { truncated: boolean, lotSpurM: number, junction: number }) | null}
 */
export function planFromLot(net, distance, { lotNode, junction: asked, budget, onSearch, onProgress }) {
	const totalM = RACE_DISTANCES_M[/** @type {keyof typeof RACE_DISTANCES_M} */ (distance)];
	const maxLaps = MAX_LAPS[/** @type {keyof typeof MAX_LAPS} */ (distance)];
	if (totalM === undefined || maxLaps === undefined) throw new Error(`no race distance or lap limit for ${distance}`);
	if (!net.adj.has(lotNode)) return null;
	const core = twoCore(net);
	const tree = shortestFrom(net, [lotNode], new Set());
	/** @type {number | null} */
	let junction = null;
	if (asked !== undefined) {
		if (!core.has(asked) || !tree.has(asked)) return null;
		junction = asked;
	} else {
		for (const [n, t] of tree) if (core.has(n) && (junction === null || t.m < /** @type {any} */ (tree.get(junction)).m)) junction = n;
	}
	if (junction === null) return null;
	const toLot = treePath(tree, junction).edges;
	const spurEdges = [...toLot].reverse();
	const walk = chainWalk(net, spurEdges, junction);
	const spurM = walkLengthM(net, walk);
	/** @type {LeadIn} */
	const leadIn = { edges: spurEdges, from: junction, m: spurM, via: pinsForWalk(net, [...walk].reverse()), walk };
	/** @type {{ laps: number, lap: Lap } | null} */
	let fallback = null;
	/** @type {{ laps: number, lap: Lap, wide: string[] } | null} */
	let unusable = null;
	/** @type {{ laps: number, lap: Lap, problem: string } | null} */
	let noStart = null;
	let truncated = false;
	const J = junction;
	const tail = () => ({ truncated, lotSpurM: spurM, junction: J });
	const inM = Math.max(0, Math.min(LOT_START_IN_M, spurM - LEAD_IN_MIN_M));
	for (let laps = 1; laps <= maxLaps; laps++) {
		const lapM = (totalM - 2 * (spurM - inM)) / laps;
		if (lapM <= 0 || (LONG_DISTANCES.includes(distance) && lapM < LONG_LAP_MIN_M)) continue;
		onSearch?.({ distance, laps, lapM, done: false });
		const t0 = Date.now();
		const found = bestLap(net, lapM, { budget, onProgress, through: junction, blocked: new Set(spurEdges) });
		onSearch?.({ distance, laps, lapM, done: true, ms: Date.now() - t0, truncated: found.truncated });
		truncated ||= found.truncated;
		if (!found.lap) continue;
		const lap = withLeadIn(net, found.lap, leadIn);
		const wide = wideJoins(net, lap);
		if (wide.length > 0) {
			unusable ??= { laps, lap, wide };
			continue;
		}
		const problem = leadInProblem(net, lap, laps, totalM);
		if (problem !== null) {
			noStart ??= { laps, lap, problem };
			continue;
		}
		if (lap.share <= BACKTRACK_MAX) return { distance, laps, lap, rating: 'Build', ...tail() };
		if (fallback === null || lap.share < fallback.lap.share - 1e-9) fallback = { laps, lap };
	}
	if (fallback) return { distance, laps: fallback.laps, lap: fallback.lap, rating: rate(fallback.lap.share), ...tail() };
	if (noStart) return { distance, laps: noStart.laps, lap: noStart.lap, rating: 'Drop', leadInProblem: noStart.problem, ...tail() };
	if (unusable) return { distance, laps: unusable.laps, lap: unusable.lap, rating: 'Drop', wideJoins: unusable.wide, ...tail() };
	return { distance, laps: null, lap: null, rating: null, why: `no loop through node ${J} fits in up to ${maxLaps} lap${maxLaps === 1 ? '' : 's'} with the ${Math.round(spurM)} m lead-in from the lot`, ...tail() };
}

/** How many public car parks `planPreferringLot` plans from, nearest their trail first. */
export const LOT_TRIES = 3;
/** A lot whose nearest network node is farther than this has no trail of its own to the network. */
export const LOT_TRAIL_MAX_M = 100;

/**
 * Each public car park with a trail of its own in the network: the network
 * node nearest its centre, within `LOT_TRAIL_MAX_M`, nearest first.
 *
 * @param {Network} net
 * @param {import('./scout_network.mjs').Lot[]} lots
 * @returns {Array<{ lot: import('./scout_network.mjs').Lot, node: number, m: number }>}
 */
export function lotTrailNodes(net, lots) {
	/** @type {Array<{ lot: import('./scout_network.mjs').Lot, node: number, m: number }>} */
	const out = [];
	for (const lot of lots) {
		/** @type {{ node: number, m: number } | null} */
		let best = null;
		for (const id of net.adj.keys()) {
			const n = net.nodes[String(id)];
			const m = haversineM({ lat: n.lat, lng: n.lon }, lot);
			if (best === null || m < best.m) best = { node: id, m };
		}
		if (best !== null && best.m <= LOT_TRAIL_MAX_M) out.push({ lot, ...best });
	}
	return out.sort((a, b) => a.m - b.m);
}

/**
 * @typedef {{
 *   chosen: 'lot' | 'free',
 *   lot: string | null,
 *   tried: Array<{ lot: string, rating: Pick['rating'], why: string | null }>,
 *   free: { rating: Pick['rating'], laps: number | null, lapM: number | null, startM: number | null },
 * }} LotStart
 */

/**
 * The pick for one race distance, preferring a start at a public car park
 * (issue #1431, decisions § 2905): the free search's pick (`planDistance`),
 * unless a lot with a trail of its own (`lotTrailNodes`, the nearest `tries`
 * of them) gives a `planFromLot` pick rated Build, which is taken instead. A
 * lot pick rated Maybe or Drop is not taken over the free pick, whatever that
 * rates: the preference is a start the gate will pass, not a start at any
 * price. The pick's `lotStart` says which was chosen and why.
 *
 * @param {Network} net
 * @param {string} distance
 * @param {import('./scout_network.mjs').Lot[]} lots
 * @param {{
 *   budget?: number,
 *   leadInM?: number,
 *   cache?: Map<number, { lap: Lap | null, truncated: boolean }>,
 *   tries?: number,
 *   onSearch?: (e: { distance: string, laps: number, lapM: number, done: boolean, ms?: number, truncated?: boolean }) => void,
 *   onProgress?: (p: SearchProgress) => void,
 * }} [options]
 * @returns {Pick & { truncated: boolean, lotStart: LotStart }}
 */
export function planPreferringLot(net, distance, lots, { budget, leadInM = LEAD_IN_M, cache = new Map(), tries = LOT_TRIES, onSearch, onProgress } = {}) {
	const free = planDistance(net, distance, { budget, leadInM, cache, onSearch, onProgress });
	const sp = free.lap ? startParking(net, free, lots) : null;
	/** @type {LotStart['free']} */
	const freeNote = { rating: free.rating, laps: free.laps, lapM: free.lap?.lapM ?? null, startM: sp?.m ?? null };
	/** @type {LotStart['tried']} */
	const tried = [];
	for (const { lot, node } of lotTrailNodes(net, lots).slice(0, tries)) {
		const pick = planFromLot(net, distance, { lotNode: node, budget, onSearch, onProgress });
		if (pick === null) {
			tried.push({ lot: lot.id, rating: null, why: `node ${node} reaches no junction a loop can use` });
			continue;
		}
		tried.push({ lot: lot.id, rating: pick.rating, why: 'why' in pick ? pick.why : pick.leadInProblem ?? (pick.wideJoins?.length ? `needs ${pick.wideJoins.join(', ')}` : null) });
		if (pick.rating === 'Build') return { ...pick, lotStart: { chosen: 'lot', lot: lot.id, tried, free: freeNote } };
	}
	return { ...free, lotStart: { chosen: 'free', lot: null, tried, free: freeNote } };
}

/**
 * The OSM ways and check items a lap uses, for seeding a `park.json`.
 *
 * @param {Network} net
 * @param {Lap} lap
 */
export function lapWays(net, lap) {
	const all = lapEdges(lap);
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
	const wide = 'wideJoins' in pick && pick.wideJoins?.length ? `: join over ${JOIN_MAX_M} m` : '';
	const start = 'leadInProblem' in pick && pick.leadInProblem ? ': no start clear of the lap' : '';
	return `${laps}, ${share} (${pick.rating}${wide}${start})`;
}

/**
 * Why a pick starts at a lot, or why the free search's pick was kept.
 *
 * @param {LotStart} ls
 */
export function lotStartLine(ls) {
	const free = ls.free.laps === null ? 'no pick' : `${ls.free.laps === 1 ? `one ${km(/** @type {number} */ (ls.free.lapM))} lap` : `${ls.free.laps} × ${km(/** @type {number} */ (ls.free.lapM))}`} (${ls.free.rating}${ls.free.startM === null ? '' : `, start ${ls.free.startM} m from a lot`})`;
	if (ls.chosen === 'lot') return `start at lot ${ls.lot} (Build) over the free search's ${free}; --no-lot skips the preference.`;
	const tried = ls.tried.length === 0 ? 'no public car park has a trail of its own into the network' : ls.tried.map((t) => `${t.lot}: ${t.rating ?? 'no pick'}${t.why ? `, ${t.why}` : ''}`).join('; ');
	return `free search kept, ${free}: no lot start rates Build (${tried}); --lot way/<id> plans from one anyway.`;
}

/**
 * The scout's report: the table row, then each pick's ways and checks.
 *
 * @param {string} name
 * @param {Network} net
 * @param {Array<Pick & { truncated?: boolean }>} picks
 * @param {number} [leadInM] the `leadInM` the picks were planned with
 * @param {import('./scout_network.mjs').Lot[] | null} [lots] the public car parks the scout saw; null for a response that holds none
 */
export function formatReport(name, net, picks, leadInM = LEAD_IN_M, lots = null) {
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
		lines.push(`- **${p.distance}**: ${shape}${spur}; joins the lap at node ${p.lap.start}.`);
		lines.push(`  - osm_ways: ${JSON.stringify(osmWays)}`);
		const runM = p.laps === null ? 0 : (RACE_DISTANCES_M[/** @type {keyof typeof RACE_DISTANCES_M} */ (p.distance)] - p.laps * p.lap.walkM) / 2;
		if (p.lap.leadIn) {
			lines.push(`  - lead_in_via: ${JSON.stringify(p.lap.leadIn.via)} (${Math.round(p.lap.leadIn.m)} m; the build's cut puts the start about ${Math.round(runM)} m up it)`);
			const sp = lots === null ? null : startParking(net, p, lots);
			if (sp === null) lines.push('  - start to car park: unknown; the response holds no public car park (one saved before the scout asked for them has none).');
			else if (sp.lot === null || sp.m === null) lines.push(`  - no public car park in the scouted area: the gate's parking check holds a start over ${PARKING_MAX_M} m from one.`);
			else lines.push(`  - start ${sp.m} m from public car park ${sp.lot.id}${sp.held ? `, over the gate's ${PARKING_MAX_M} m: the parking check would hold it` : ''}; a race starts at a lot where the trail allows (#1431).`);
		}
		if ('lotStart' in p && p.lotStart) lines.push(`  - ${lotStartLine(/** @type {LotStart} */ (p.lotStart))}`);
		else if (p.lap.leadIn === null) lines.push(`  - no trail off the lap reaches ${Math.round(runM + leadInM)} m for a lead-in: pick a start on a way the lap does not walk, or the start lands on the loop.`);
		if ('leadInProblem' in p && p.leadInProblem) lines.push(`  - Drop: ${p.leadInProblem}; the build would refuse it or the gate hold it (lead_in).`);
		lines.push(`  - loop_via: ${JSON.stringify(p.lap.loopVia)} (${km(p.lap.walkM)} as walked)`);
		if (checks.length > 0) lines.push(`  - uses: ${checks.join(', ')}`);
		if ('wideJoins' in p && p.wideJoins?.length) lines.push(`  - needs ${p.wideJoins.join(', ')}, over the gate's ${JOIN_MAX_M} m join: unusable until the path is mapped in OSM.`);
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
