/**
 * Where a runner following a planned line is on it: the one model behind "to
 * go", the off-route distance, the turn cues and the lap count. TS twin of
 * `packages/core_models/lib/src/route_follow.dart`, ported one way to Wear OS
 * (`RouteFollower.kt`) and watchOS (`RouteNavigator.swift`). Every copy replays
 * `fixtures/route_follow_cases.json`, so change them together and regenerate it
 * (`pnpm gen:route-follow`).
 *
 * The nearest point on the line is the wrong answer wherever the line passes
 * the same place twice (a loop's start is its finish, an out-and-back's return
 * leg lies on its outbound one), so `RouteFollower` remembers where the runner
 * was and which way they were going, and looks for the next fix around there.
 * When that stops fitting, it asks which stretch of the line the runner's last
 * few tens of metres do fit, and in which direction
 * (docs/features/trail_navigation.md § Where the runner is).
 */

import { lonDeltaDeg, wrapLonDeg } from './geo';

export interface LinePoint {
	lat: number;
	lng: number;
}

/** A point of the line near a fix: how far along it, and how far off it. */
export interface LineMatch {
	alongM: number;
	offM: number;
}

export type RouteDirection = 'forward' | 'reverse' | 'unknown';

/**
 * What to show: `approaching` is not on the route yet (only the way to it
 * means anything), `off_route` has left it, and `complete` has finished it, after
 * which "to go" and every off-route warning are retired.
 */
export type RouteState = 'approaching' | 'following' | 'off_route' | 'complete';

/**
 * How far `remainingM` can be trusted: `matched` from this fix, `estimated`
 * from the last match plus the distance credited since (weak GPS: show it as
 * approximate), or `held` where it last was (off the route, or weak GPS before
 * the direction of travel is known: show it as on hold).
 */
export type ProgressBasis = 'matched' | 'estimated' | 'held';

/** The way back for a runner who is not on the line. */
export interface WayBack {
	/** The point of the line to make for, from its first point. */
	alongM: number;
	/** Line left from that point to the end the runner is heading for. */
	remainingM: number;
	/** Compass bearing to it, degrees clockwise from north. */
	bearingDeg: number;
	/** The same, from the direction of travel: 0 ahead, 90 to the right, -90 to the left, 180 behind. Null until the runner has moved. */
	turnDeg: number | null;
}

export interface RouteProgress {
	/** The runner has reached the line. Nothing below but `offRouteM` means anything until then. */
	joined: boolean;
	/** Distance to the nearest point anywhere on the line. Until joined, the way to the route. */
	offRouteM: number;
	/** Position on the line, from its first point whichever way it is being run. Null until joined. */
	alongM: number | null;
	/** Line left to the end the runner is heading for. Null until joined, zero once complete. */
	remainingM: number | null;
	/** Which way the runner is covering the line; unknown until they have moved along it. */
	direction: RouteDirection;
	/** 1 for the first time round; only a closed line has a second. While `complete`, the lap just finished. */
	lap: number;
	/** The end was reached after covering most of the line. On a closed line it clears again once the next lap is under way. */
	complete: boolean;
	/** Off the line: `alongM` and `remainingM` are where the runner left it. */
	held: boolean;
	state: RouteState;
	basis: ProgressBasis;
	/** Times the end of the line has been reached. "Route complete" is said when it rises. */
	lapsDone: number;
	/** Direction of travel over the ground, degrees clockwise from north. Null until the runner has moved. */
	headingDeg: number | null;
	/** While `approaching` or `off_route`: where the line is, `offRouteM` away. Null otherwise. */
	back: WayBack | null;
}

/** On the line: the off-route alert threshold. */
export const ON_ROUTE_M = 40;
/** A runner who has been off the route is back on it this close to the line. */
export const BACK_ON_ROUTE_M = 20;
/** The way back prefers the stretch the runner left, when it is no more than this much further off. */
const WAY_BACK_BIAS_PER_M = 0.01;
const WAY_BACK_MAX_BIAS_M = 5;
/** Credited distance changes what is shown from here: less is the ordinary lag between two fixes. */
const CREDIT_SHOWN_M = 20;
/** Ground covered before the runner's last steps are a heading. */
const HEADING_M = 10;
/** A line whose ends are this close can be run round again. */
const CLOSED_GAP_M = 50;
/** How far either side of the last match, beyond the ground just covered, the next is looked for. */
const WINDOW_M = 50;
const AHEAD_BIAS_PER_M = 0.05;
const BEHIND_BIAS_PER_M = 0.5;
const MAX_BIAS_M = 20;
/** Far below anything the geometry can notice: settles two legs over the same ground. */
const SAME_GROUND_PER_M = 1e-6;
/** Near an end: a runner here is starting the route, not finishing it. */
const START_ZONE_M = 200;
const START_ZONE_FRACTION = 0.1;
/** Movement along the line that settles the direction of travel the first time. */
const DIRECTION_M = 30;
/** Movement back along the line that questions it afterwards. */
const TURN_BACK_M = 40;
/** The stretch of the runner's own track a new match must fit: its length, its steps, how direct it is, and how much of it runs along the line. */
const FIT_CHORD_M = 35;
const FIT_STEPS = 3;
const FIT_MAX_WANDER = 1.5;
const FIT_ALONG_RATIO = 0.8;
const FIT_MAX_STRETCH = 3;
/** Cost of believing the runner turned round when another stretch fits without it. */
const REVERSAL_COST_M = 40;
const FIT_MAX_BIAS_M = 15;
/** A match this much further off than the nearest stretch, for this long, is the wrong stretch. */
const WRONG_STRETCH_M = 15;
const WRONG_STRETCH_FOR_M = 30;
/** Two approaches of the line are separate when it moves this much further away between them. */
const PASS_RISE_M = 10;
const END_M = 20;
const COMPLETE_FRACTION = 0.5;
/** A closed line is complete until this much of the next lap is run. */
const NEXT_LAP_M = 100;
const TRAIL_STEP_M = 3;
const TRAIL_POINTS = 64;
/** Segment projections `replay` may spend. */
const REPLAY_BUDGET = 50_000_000;

const RAD_PER_DEG = Math.PI / 180;
const EARTH_M = 6_371_000;
const M_PER_DEG = EARTH_M * RAD_PER_DEG;

export function metresBetween(a: LinePoint, b: LinePoint): number {
	const dLat = (b.lat - a.lat) * RAD_PER_DEG;
	const dLng = (b.lng - a.lng) * RAD_PER_DEG;
	const s1 = Math.sin(dLat / 2);
	const s2 = Math.sin(dLng / 2);
	const h = s1 * s1 + Math.cos(a.lat * RAD_PER_DEG) * Math.cos(b.lat * RAD_PER_DEG) * s2 * s2;
	return 2 * EARTH_M * Math.atan2(Math.sqrt(h), Math.sqrt(1 - h));
}

/** Compass bearing from `a` to `b`, degrees clockwise from north, in [0, 360). */
export function bearingBetween(a: LinePoint, b: LinePoint): number {
	const lat1 = a.lat * RAD_PER_DEG;
	const lat2 = b.lat * RAD_PER_DEG;
	const dLng = lonDeltaDeg(a.lng, b.lng) * RAD_PER_DEG;
	const y = Math.sin(dLng) * Math.cos(lat2);
	const x = Math.cos(lat1) * Math.sin(lat2) - Math.sin(lat1) * Math.cos(lat2) * Math.cos(dLng);
	return (Math.atan2(y, x) / RAD_PER_DEG + 360) % 360;
}

/** `toDeg` as seen from `fromDeg`, in (-180, 180]: positive is to the right. */
export function turnBetween(fromDeg: number, toDeg: number): number {
	const d = (((toDeg - fromDeg) % 360) + 360) % 360;
	return d > 180 ? d - 360 : d;
}

/** A planned line, measured once so a fix costs arithmetic rather than trigonometry. */
export class RouteLine {
	readonly totalM: number;
	readonly closed: boolean;
	private readonly cum: number[];
	private readonly mPerLng: number[];
	private readonly bx: number[];
	private readonly by: number[];
	private t = 0;

	private constructor(private readonly points: readonly LinePoint[]) {
		const n = points.length - 1;
		this.cum = [0];
		this.mPerLng = [];
		this.bx = [];
		this.by = [];
		for (let i = 0; i < n; i++) {
			const a = points[i];
			const b = points[i + 1];
			this.cum.push(this.cum[i] + metresBetween(a, b));
			const mPerLng = Math.cos(a.lat * RAD_PER_DEG) * M_PER_DEG;
			this.mPerLng.push(mPerLng);
			this.bx.push(lonDeltaDeg(a.lng, b.lng) * mPerLng);
			this.by.push((b.lat - a.lat) * M_PER_DEG);
		}
		this.totalM = this.cum[n];
		const gap = metresBetween(points[0], points[n]);
		this.closed = gap <= CLOSED_GAP_M && this.totalM > 4 * CLOSED_GAP_M;
	}

	/** Null for a line with nothing to follow: under two points, no length, or a non-finite point. */
	static of(points: readonly LinePoint[]): RouteLine | null {
		if (points.length < 2) return null;
		for (const p of points) {
			if (!Number.isFinite(p.lat) || !Number.isFinite(p.lng)) return null;
		}
		const line = new RouteLine(points);
		return line.totalM > 0 && Number.isFinite(line.totalM) ? line : null;
	}

	get segments(): number {
		return this.points.length - 1;
	}

	/** Distance from `p` to segment `i`, with its foot held between `tLo` and `tHi`; leaves the foot in `t`. */
	private offset(i: number, p: LinePoint, tLo = 0, tHi = 1): number {
		const a = this.points[i];
		const px = lonDeltaDeg(a.lng, p.lng) * this.mPerLng[i];
		const py = (p.lat - a.lat) * M_PER_DEG;
		const bx = this.bx[i];
		const by = this.by[i];
		const lenSq = bx * bx + by * by;
		const t = lenSq > 0 ? (px * bx + py * by) / lenSq : 0;
		this.t = Math.min(tHi, Math.max(tLo, t));
		const dx = px - bx * this.t;
		const dy = py - by * this.t;
		return Math.sqrt(dx * dx + dy * dy);
	}

	private segmentAt(alongM: number): number {
		let lo = 0;
		let hi = this.cum.length - 2;
		while (lo < hi) {
			const mid = (lo + hi) >> 1;
			if (this.cum[mid + 1] < alongM) lo = mid + 1;
			else hi = mid;
		}
		return lo;
	}

	/** The nearest point of the whole line; where two legs lie on the same ground, the earlier. */
	nearest(p: LinePoint): LineMatch {
		let alongM = 0;
		let offM = Infinity;
		let bestCost = Infinity;
		for (let i = 0; i < this.bx.length; i++) {
			const d = this.offset(i, p);
			const at = this.cum[i] + this.t * (this.cum[i + 1] - this.cum[i]);
			const cost = d + at * SAME_GROUND_PER_M;
			if (cost < bestCost) {
				bestCost = cost;
				offM = d;
				alongM = at;
			}
		}
		return { alongM, offM };
	}

	/** The nearest point of the whole line, leaning towards `expectedM` where two stretches are about as near. */
	nearestTo(p: LinePoint, expectedM: number): LineMatch {
		let found: LineMatch = { alongM: 0, offM: Infinity };
		let bestCost = Infinity;
		for (let i = 0; i < this.bx.length; i++) {
			const offM = this.offset(i, p);
			const alongM = this.cum[i] + this.t * (this.cum[i + 1] - this.cum[i]);
			const cost =
				offM + Math.min(WAY_BACK_MAX_BIAS_M, this.apartM(alongM, expectedM) * WAY_BACK_BIAS_PER_M);
			if (cost < bestCost) {
				bestCost = cost;
				found = { alongM, offM };
			}
		}
		return found;
	}

	/**
	 * The best point between `fromM` and `toM`, ranked by distance off the line
	 * plus `aheadPerM` for every metre past `expectedM` in the direction of
	 * `sense` and `behindPerM` for every metre short of it, capped. On a closed
	 * line the range may run past either end, and the answer with it.
	 */
	bestBetween(
		p: LinePoint,
		fromM: number,
		toM: number,
		expectedM: number,
		sense: number,
		aheadPerM: number,
		behindPerM: number,
	): LineMatch | null {
		let found: LineMatch | null = null;
		let bestCost = Infinity;
		const turns = this.closed ? 1 : 0;
		for (let k = -turns; k <= turns; k++) {
			const shift = k * this.totalM;
			const from = Math.max(0, fromM - shift);
			const to = Math.min(this.totalM, toM - shift);
			if (from > to) continue;
			for (let i = this.segmentAt(from); i < this.bx.length && this.cum[i] <= to; i++) {
				const start = this.cum[i];
				const len = this.cum[i + 1] - start;
				const tLo = len > 0 ? Math.max(0, (from - start) / len) : 0;
				const tHi = len > 0 ? Math.min(1, (to - start) / len) : 0;
				const offM = this.offset(i, p, Math.min(1, tLo), Math.max(0, tHi));
				const alongM = shift + start + this.t * len;
				const gap = (alongM - expectedM) * sense;
				const cost =
					offM + Math.min(MAX_BIAS_M, gap >= 0 ? gap * aheadPerM : -gap * behindPerM);
				if (cost < bestCost) {
					bestCost = cost;
					found = { alongM, offM };
				}
			}
		}
		return found;
	}

	/** Every separate approach of the line to `p` within `ON_ROUTE_M`, at its nearest point. */
	passes(p: LinePoint): LineMatch[] {
		const out: LineMatch[] = [];
		let low: LineMatch | null = null;
		let high = Infinity;
		const visit = (alongM: number, offM: number) => {
			if (low === null) {
				if (offM < high) {
					if (offM <= ON_ROUTE_M && offM <= high - PASS_RISE_M) low = { alongM, offM };
				} else {
					high = offM;
				}
			} else if (offM < low.offM) {
				low = { alongM, offM };
			} else if (offM > low.offM + PASS_RISE_M || offM > ON_ROUTE_M) {
				out.push(low);
				low = null;
				high = offM;
			}
		};
		for (let i = 0; i < this.bx.length; i++) {
			const start = this.cum[i];
			visit(start, this.offset(i, p, 0, 0));
			const offM = this.offset(i, p);
			visit(start + this.t * (this.cum[i + 1] - start), offM);
			visit(this.cum[i + 1], this.offset(i, p, 1, 1));
		}
		if (low !== null) out.push(low);
		return out;
	}

	/** The shorter way between two positions, round the closure when the line is closed. */
	apartM(a: number, b: number): number {
		const d = Math.abs(a - b) % (this.closed ? this.totalM : Infinity);
		return this.closed ? Math.min(d, this.totalM - d) : d;
	}

	pointAt(alongM: number): LinePoint {
		const x = Math.min(this.totalM, Math.max(0, alongM));
		const i = this.segmentAt(x);
		const a = this.points[i];
		const b = this.points[i + 1];
		const len = this.cum[i + 1] - this.cum[i];
		const t = len > 0 ? (x - this.cum[i]) / len : 0;
		return {
			lat: a.lat + (b.lat - a.lat) * t,
			lng: wrapLonDeg(a.lng + lonDeltaDeg(a.lng, b.lng) * t),
		};
	}
}

/**
 * Follows one runner along one line, a fix at a time. Feed it every fix the
 * recording trusts for position, in order; `progress` is the answer after the
 * latest.
 */
export class RouteFollower {
	private latest: RouteProgress | null = null;
	private lastFix: LinePoint | null = null;
	private trail: LinePoint[] = [];
	private joined = false;
	// Position along the line. Forward it runs up to `totalM`, in reverse down to
	// 0; a closed line joined just short of its own start sits below 0 (or past
	// `totalM` in reverse), so "to go" counts the whole lap still ahead.
	private at = 0;
	private sense = 1;
	private directionKnown = false;
	private furthest = 0;
	private held = false;
	private heldForM = 0;
	private wrongForM = 0;
	// Ground covered this lap, and the stretch it spans.
	private coveredM = 0;
	private fromM = 0;
	private toM = 0;
	private lap = 1;
	private lapDone = false;
	private offRoute = false;
	// Distance run since the last fix that could be matched.
	private creditedM = 0;

	constructor(readonly line: RouteLine) {}

	get progress(): RouteProgress | null {
		return this.latest;
	}

	reset(): void {
		this.latest = null;
		this.lastFix = null;
		this.trail = [];
		this.joined = false;
		this.startLap(0);
		this.lap = 1;
		this.held = false;
		this.heldForM = 0;
		this.wrongForM = 0;
		this.sense = 1;
		this.directionKnown = false;
		this.offRoute = false;
		this.creditedM = 0;
	}

	/** Rebuilds the state of a run from its recorded line, after the process that held it died. */
	replay(track: readonly LinePoint[]): void {
		const stride = Math.max(
			1,
			Math.ceil((track.length * this.line.segments) / REPLAY_BUDGET),
		);
		for (let i = 0; i < track.length; i += stride) this.update(track[i]);
		if (track.length > 0 && (track.length - 1) % stride !== 0) {
			this.update(track[track.length - 1]);
		}
	}

	/** Null, and no change, for a fix that is not a position. */
	update(p: LinePoint): RouteProgress | null {
		if (!Number.isFinite(p.lat) || !Number.isFinite(p.lng)) return null;
		const first = this.lastFix === null;
		const stepM =
			this.lastFix === null ? 0 : Math.max(metresBetween(this.lastFix, p), this.creditedM);
		this.creditedM = 0;
		this.lastFix = { lat: p.lat, lng: p.lng };
		const tail = this.trail[this.trail.length - 1];
		if (!tail || metresBetween(tail, p) >= TRAIL_STEP_M) {
			this.trail.push(this.lastFix);
			if (this.trail.length > TRAIL_POINTS) this.trail.shift();
		}
		const offRouteM = this.line.nearest(p).offM;
		if (this.joined) this.track(p, stepM, offRouteM);
		else if (offRouteM <= ON_ROUTE_M) this.join(p, first);
		if (!this.joined || offRouteM <= BACK_ON_ROUTE_M) this.offRoute = false;
		else if (offRouteM > ON_ROUTE_M) this.offRoute = true;
		this.latest = this.snapshot(offRouteM);
		return this.latest;
	}

	/**
	 * Distance the recording counted from a fix it does not trust for position
	 * (weak GPS). The place on the line is not moved: once 20 m has been
	 * credited "to go" comes down by the distance and is marked `estimated`, or
	 * stays `held` where nothing says which way along the line the distance went. The next `update` looks for the
	 * runner that much further afield. Null before the first fix.
	 */
	credit(distanceM: number): RouteProgress | null {
		if (this.latest === null || !Number.isFinite(distanceM) || distanceM <= 0) return this.latest;
		this.creditedM += distanceM;
		this.latest = this.snapshot(this.latest.offRouteM);
		return this.latest;
	}

	private get zoneM(): number {
		return Math.min(START_ZONE_M, this.line.totalM * START_ZONE_FRACTION);
	}

	private get nextLapM(): number {
		return Math.min(NEXT_LAP_M, this.line.totalM * START_ZONE_FRACTION);
	}

	private get coveredMost(): boolean {
		return this.coveredM >= this.line.totalM * COMPLETE_FRACTION;
	}

	private get leftM(): number {
		return this.sense > 0 ? this.line.totalM - this.at : this.at;
	}

	private get complete(): boolean {
		return this.lapDone || (this.lap > 1 && this.coveredM < this.nextLapM);
	}

	private snapshot(offRouteM: number): RouteProgress {
		const headingDeg = this.heading();
		if (!this.joined) {
			return {
				joined: false,
				offRouteM,
				alongM: null,
				remainingM: null,
				direction: 'unknown',
				lap: 1,
				complete: false,
				held: false,
				state: 'approaching',
				basis: 'held',
				lapsDone: 0,
				headingDeg,
				back: this.wayBack(0, headingDeg),
			};
		}
		const complete = this.complete;
		const state = complete ? 'complete' : this.offRoute ? 'off_route' : 'following';
		const creditedM = this.creditedM >= CREDIT_SHOWN_M ? this.creditedM : 0;
		const estimated =
			creditedM > 0 && !this.held && !this.offRoute && this.directionKnown && !complete;
		const at = estimated
			? this.at + this.sense * Math.min(creditedM, Math.max(0, this.leftM))
			: this.at;
		return {
			joined: true,
			offRouteM,
			alongM: Math.min(this.line.totalM, Math.max(0, at)),
			remainingM: complete ? 0 : Math.max(0, this.sense > 0 ? this.line.totalM - at : at),
			direction: !this.directionKnown ? 'unknown' : this.sense > 0 ? 'forward' : 'reverse',
			lap: complete && !this.lapDone ? this.lap - 1 : this.lap,
			complete,
			held: this.held,
			state,
			basis: estimated ? 'estimated' : this.held || creditedM > 0 ? 'held' : 'matched',
			lapsDone: this.lapDone ? this.lap : this.lap - 1,
			headingDeg,
			back: state === 'off_route' ? this.wayBack(this.at, headingDeg) : null,
		};
	}

	private heading(): number | null {
		const p = this.lastFix;
		if (p === null) return null;
		for (let i = this.trail.length - 1; i >= 0; i--) {
			if (metresBetween(this.trail[i], p) >= HEADING_M) return bearingBetween(this.trail[i], p);
		}
		return null;
	}

	private wayBack(expectedM: number, headingDeg: number | null): WayBack | null {
		const p = this.lastFix;
		if (p === null) return null;
		const { alongM } = this.line.nearestTo(p, expectedM);
		const bearingDeg = bearingBetween(p, this.line.pointAt(alongM));
		return {
			alongM,
			remainingM: this.sense > 0 ? this.line.totalM - alongM : alongM,
			bearingDeg,
			turnDeg: headingDeg === null ? null : turnBetween(headingDeg, bearingDeg),
		};
	}

	/**
	 * The first fix, or one near an end of the line, joins at once. Anywhere
	 * else the runner has to be moving along the line, or crossing it on the way
	 * to the start would join half way round.
	 */
	private join(p: LinePoint, first: boolean): void {
		const { totalM, closed } = this.line;
		const toStart = (u: number) => (closed ? Math.min(u, totalM - u) : u);
		const toAnEnd = (u: number) => Math.min(u, totalM - u);
		let best: LineMatch | null = null;
		let bestCost = Infinity;
		for (const pass of this.line.passes(p)) {
			if (!first && toAnEnd(pass.alongM) > this.zoneM) continue;
			const cost =
				pass.offM + Math.min(FIT_MAX_BIAS_M, toAnEnd(pass.alongM) * AHEAD_BIAS_PER_M);
			if (cost < bestCost) {
				bestCost = cost;
				best = pass;
			}
		}
		if (best !== null) {
			this.joined = true;
			this.directionKnown = false;
			this.sense = !closed && totalM - best.alongM <= this.zoneM ? -1 : 1;
			this.place(best.alongM);
			this.startLap(this.at);
			return;
		}
		const fit = this.fit(p, toStart);
		if (fit === null) return;
		this.joined = true;
		this.directionKnown = true;
		this.sense = fit.sense;
		this.place(fit.alongM);
		this.startLap(this.at);
	}

	private startLap(at: number): void {
		this.at = at;
		this.furthest = at;
		this.coveredM = 0;
		this.fromM = at;
		this.toM = at;
		this.lapDone = false;
	}

	/** Sets `at`, reading a closed line's last stretch as the approach to its start until most of it is run. */
	private place(alongM: number): void {
		const { totalM, closed } = this.line;
		this.at = alongM;
		if (!closed || this.coveredMost) return;
		if (this.sense > 0 && totalM - alongM < this.zoneM) this.at = alongM - totalM;
		if (this.sense < 0 && alongM < this.zoneM) this.at = alongM + totalM;
	}

	private track(p: LinePoint, stepM: number, offRouteM: number): void {
		const reach = stepM + WINDOW_M;
		const near = this.line.bestBetween(
			p,
			this.at - reach,
			this.at + reach,
			this.held ? this.at : this.at + this.sense * stepM,
			this.sense,
			AHEAD_BIAS_PER_M,
			this.directionKnown ? BEHIND_BIAS_PER_M : AHEAD_BIAS_PER_M,
		);
		if (near !== null && near.offM <= ON_ROUTE_M) {
			this.wrongForM = near.offM > offRouteM + WRONG_STRETCH_M ? this.wrongForM + stepM : 0;
			if (this.wrongForM >= WRONG_STRETCH_FOR_M && this.refit(p)) return;
			this.held = false;
			this.heldForM = 0;
			this.moveTo(near.alongM);
			const backM = (this.furthest - this.at) * this.sense;
			if (backM >= (this.directionKnown ? TURN_BACK_M : DIRECTION_M) && !this.refit(p)) {
				this.furthest = this.at;
			}
			return;
		}
		this.heldForM += stepM;
		if (offRouteM <= ON_ROUTE_M && this.refit(p)) return;
		// Leaving a line before moving along it was only passing by.
		if (!this.directionKnown && offRouteM > ON_ROUTE_M) this.joined = false;
		else this.held = true;
	}

	private moveTo(alongM: number): void {
		const { totalM, closed } = this.line;
		this.at = alongM;
		if (alongM > this.toM) {
			this.coveredM += alongM - this.toM;
			this.toM = alongM;
		} else if (alongM < this.fromM) {
			this.coveredM += this.fromM - alongM;
			this.fromM = alongM;
		}
		if ((alongM - this.furthest) * this.sense > 0) this.furthest = alongM;
		if (!this.directionKnown) {
			const start = this.sense > 0 ? this.fromM : this.toM;
			if ((alongM - start) * this.sense >= DIRECTION_M) this.directionKnown = true;
		}
		if (!this.directionKnown) return;
		if (!this.lapDone && this.leftM <= END_M && this.coveredMost) this.lapDone = true;
		if (closed && this.leftM <= 0) {
			const shift = -this.sense * totalM;
			if (this.lapDone) {
				this.lap += 1;
				this.startLap(alongM + shift);
			} else {
				this.at += shift;
				this.furthest += shift;
				this.fromM += shift;
				this.toM += shift;
			}
		}
	}

	/** Looks for the runner over the whole line again. False when nothing fits. */
	private refit(p: LinePoint): boolean {
		const { totalM, closed } = this.line;
		const expected = this.at + this.sense * this.heldForM;
		const fit = this.fit(p, (u) => this.line.apartM(u, expected));
		if (fit === null) return false;
		const turned = fit.sense !== this.sense;
		// Finished: only setting off round the line again brings the route back.
		if (this.complete) {
			const fromStartM = fit.sense > 0 ? fit.alongM : totalM - fit.alongM;
			if (!closed || fromStartM > this.zoneM) return false;
		}
		const jumpM = fit.alongM - this.at;
		const pastTheEnd =
			closed && !turned && jumpM * this.sense < -totalM / 2 && this.coveredMost;
		this.held = false;
		this.heldForM = 0;
		this.wrongForM = 0;
		this.sense = fit.sense;
		this.directionKnown = true;
		if (this.lapDone || pastTheEnd) {
			this.lap += 1;
			this.startLap(fit.alongM);
			return true;
		}
		this.place(fit.alongM);
		const shift = this.at - fit.alongM;
		this.furthest = this.at;
		if (fit.alongM >= this.fromM && fit.alongM <= this.toM) {
			this.fromM += shift;
			this.toM += shift;
		} else {
			this.fromM = this.at;
			this.toM = this.at;
		}
		return true;
	}

	/**
	 * The stretch of line the runner's last few tens of metres fit, and the way
	 * they covered it: both ends of that stretch on the line, with as much
	 * ground between them along it as the runner made. Where two stretches fit,
	 * as on the two legs of an out-and-back, the one that does not need the
	 * runner to have turned round wins, then the nearer to where `awayM` says
	 * they should be.
	 */
	private fit(
		p: LinePoint,
		awayM: (alongM: number) => number,
	): { alongM: number; sense: number } | null {
		let q: LinePoint | null = null;
		let chordM = 0;
		let ranM = 0;
		for (let i = this.trail.length - 1; i >= 0 && q === null; i--) {
			ranM += metresBetween(this.trail[i], this.trail[i + 1] ?? p);
			chordM = metresBetween(this.trail[i], p);
			if (chordM >= FIT_CHORD_M && this.trail.length - i > FIT_STEPS) q = this.trail[i];
		}
		// Wandering about on the spot is not a direction.
		if (q === null || ranM > chordM * FIT_MAX_WANDER) return null;
		let found: { alongM: number; sense: number } | null = null;
		let bestCost = Infinity;
		const reach = chordM * FIT_MAX_STRETCH;
		for (const pass of this.line.passes(p)) {
			const before = this.line.bestBetween(
				q,
				pass.alongM - reach,
				pass.alongM + reach,
				pass.alongM,
				1,
				AHEAD_BIAS_PER_M,
				AHEAD_BIAS_PER_M,
			);
			if (before === null || before.offM > ON_ROUTE_M) continue;
			const alongM = pass.alongM - before.alongM;
			if (Math.abs(alongM) < chordM * FIT_ALONG_RATIO) continue;
			const sense = alongM > 0 ? 1 : -1;
			const cost =
				pass.offM +
				before.offM +
				Math.min(FIT_MAX_BIAS_M, awayM(pass.alongM) * AHEAD_BIAS_PER_M) +
				(sense === this.sense ? 0 : REVERSAL_COST_M);
			if (cost < bestCost) {
				bestCost = cost;
				found = { alongM: pass.alongM, sense };
			}
		}
		return found;
	}
}

/**
 * Where a runner known only by a position and the distance they have run is on
 * the line: the spectator's view, which sees no track. Null off the line.
 */
export function positionAtDistance(
	line: RouteLine,
	p: LinePoint,
	ranM: number,
): number | null {
	if (!Number.isFinite(p.lat) || !Number.isFinite(p.lng)) return null;
	const expected = Number.isFinite(ranM) && ranM > 0 ? ranM : 0;
	let alongM: number | null = null;
	let bestCost = Infinity;
	for (const pass of line.passes(p)) {
		const away = line.apartM(pass.alongM, expected);
		const cost = pass.offM + Math.min(MAX_BIAS_M, away * AHEAD_BIAS_PER_M) + away * SAME_GROUND_PER_M;
		if (cost < bestCost) {
			bestCost = cost;
			alongM = pass.alongM;
		}
	}
	if (alongM === null || !line.closed) return alongM;
	// Either side of the place a closed line starts and ends.
	const half = line.totalM / 2;
	const dueM = expected % line.totalM;
	if (expected < half && alongM - dueM > half) return 0;
	if (dueM - alongM > half) return line.totalM;
	return alongM;
}
