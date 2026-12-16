/**
 * Pure geometric turn-cue generator for a planned polyline. TS twin of
 * `apps/mobile_android/lib/turn_cues.dart` — keep the two in lockstep
 * (algorithm, edge cases, test counts). Add to the parity-pair list in
 * CLAUDE.md when you grow it.
 *
 * The offline-first turn-by-turn baseline (decisions §169): turns are
 * derived purely from the saved line's geometry — the bearing change at
 * each vertex — with no routing service, no network, and no key. It
 * announces *geometric* bends ("turn left"), not road-name-aware
 * instructions ("turn onto Oak St"); that is the deliberate trade for an
 * always-works offline cue list that the recorder can play back with zero
 * connectivity. An optional external routing engine could later replace
 * the generator with a parsed named-road step list, falling back to this
 * when offline — this file stays the L1 baseline.
 *
 * A turn is the NET direction change accumulated within `mergeWithinM`
 * metres of where the turning starts, reported at the vertex where that
 * turning passes its halfway point. The two knobs then read as one
 * sentence: at least `minTurnAngleDeg` of direction change within
 * `mergeWithinM` metres is a turn; anything slacker is a curve and is not
 * announced. Every bearing is measured on a segment that TOUCHES the
 * vertex it is measured at, never one that spans it: a segment drawn
 * across a corner carries half that corner's angle and none of its
 * position.
 *
 * A route that is itself a recording wobbles a couple of metres from point to
 * point, and between points that close together a wobble reads as a corner.
 * Such a line is smoothed and simplified first, and each turn is mapped back to
 * its distance on the line as given. A clean line is read as it is.
 */

import { haversineMetres } from '../runs/run_stats';
import { lonDeltaDeg, wrapLonDeg } from './geo';
import { simplifyTrack } from './route_simplify';

export interface TurnCueWaypoint {
	lat: number;
	lng: number;
}

export type TurnDirection =
	| 'left'
	| 'right'
	| 'slight_left'
	| 'slight_right'
	| 'straight'
	| 'uturn';

export interface TurnCue {
	/// Distance along the route, in metres from the start, at the turn vertex.
	positionM: number;
	/// Bearing (degrees, 0–360, 0 = north) approaching the turn.
	bearingInDeg: number;
	/// Bearing leaving the turn.
	bearingOutDeg: number;
	direction: TurnDirection;
	/// Alias of positionM kept explicit for the cue-firing consumer.
	distanceFromStartM: number;
}

export interface TurnCueOptions {
	/// Suppress turns whose accumulated direction change is below this — GPS /
	/// drawing noise on a roughly-straight line. Default 30°.
	minTurnAngleDeg?: number;
	/// The window one turn is accumulated over: vertices within this many
	/// metres of where the turning starts belong to the same turn, so a
	/// densely-sampled or rounded corner fires once at its full angle.
	/// Default 15 m.
	mergeWithinM?: number;
}

export const DEFAULT_MIN_TURN_ANGLE_DEG = 30;
const DEFAULT_MERGE_WITHIN_M = 15;
const SLIGHT_MAX_DEG = 45;
const UTURN_MIN_DEG = 150;
/// A leg shorter than this carries no usable bearing, so its far vertex is
/// dropped. Far below any route's vertex resolution, so dropping it cannot
/// move a corner.
const MIN_LEG_M = 0.05;
/// A vertex bending less than this does not open a turn window. A corner
/// built from bends this small would need more vertices inside one window
/// than any drawn or imported route carries.
const TURN_EPSILON_DEG = 0.5;

/// Two opposite corners closer than this are one wiggle.
const STAGGER_MIN_M = 8;
/// A recording wobbles from point to point; a drawn line bends smoothly or not
/// at all. Above the floor a line counts as a recording: each point is averaged
/// with its neighbours, what wobble is left is simplified away, and a turn is
/// summed over the longer stretch the averaging spreads it across.
const WOBBLE_FLOOR_M = 0.5;
const WOBBLE_MAX_LEG_M = 20;
const SMOOTH_REACH_M = 15;
const SIMPLIFY_M = 4;
const WOBBLY_MERGE_WITHIN_M = 30;

interface LinePoint {
	wp: TurnCueWaypoint;
	/// Distance along the line the turns are measured over.
	cumM: number;
	/// Distance along the line as given.
	positionM: number;
}

interface Bend {
	cumM: number;
	positionM: number;
	bearingInDeg: number;
	bearingOutDeg: number;
	deltaDeg: number;
}

/**
 * Generate an ordered list of turn cues from `waypoints`. Returns `[]` for a
 * straight line or fewer than 3 waypoints (no interior vertex to turn at).
 */
export function generateTurnCues(
	waypoints: TurnCueWaypoint[],
	options: TurnCueOptions = {},
): TurnCue[] {
	const minAngle = options.minTurnAngleDeg ?? DEFAULT_MIN_TURN_ANGLE_DEG;
	const mergeWithin = options.mergeWithinM ?? DEFAULT_MERGE_WITHIN_M;
	if (waypoints.length < 3) return [];

	const given: LinePoint[] = [{ wp: waypoints[0], cumM: 0, positionM: 0 }];
	let cum = 0;
	for (let i = 1; i < waypoints.length; i++) {
		cum += metres(waypoints[i - 1], waypoints[i]);
		if (cum - given[given.length - 1].cumM < MIN_LEG_M) continue;
		given.push({ wp: waypoints[i], cumM: cum, positionM: cum });
	}
	const pts = withoutWobble(given);
	if (pts.length < 3) return [];
	const within = pts === given ? mergeWithin : Math.max(mergeWithin, WOBBLY_MERGE_WITHIN_M);

	const bends: Bend[] = [];
	for (let i = 1; i < pts.length - 1; i++) {
		const bearingInDeg = bearingDeg(pts[i - 1].wp, pts[i].wp);
		const bearingOutDeg = bearingDeg(pts[i].wp, pts[i + 1].wp);
		bends.push({
			cumM: pts[i].cumM,
			positionM: pts[i].positionM,
			bearingInDeg,
			bearingOutDeg,
			deltaDeg: signedTurn(bearingInDeg, bearingOutDeg),
		});
	}

	const cues: TurnCue[] = [];
	let i = 0;
	while (i < bends.length) {
		if (Math.abs(bends[i].deltaDeg) < TURN_EPSILON_DEG) {
			i++;
			continue;
		}
		let net = 0;
		let swept = 0;
		let end = i;
		while (
			end < bends.length &&
			bends[end].cumM - bends[i].cumM <= within &&
			!(end > i && turnsBack(bends[end - 1], bends[end], net, minAngle))
		) {
			net += bends[end].deltaDeg;
			swept += Math.abs(bends[end].deltaDeg);
			end++;
		}
		if (Math.abs(net) < minAngle) {
			// Not a turn over this window. Slide by one rather than consuming the
			// window, so a corner that starts just inside it still opens its own —
			// but not the second half of a wiggle, which is no more a turn than the
			// first.
			i = wiggleEnd(bends, i, end, minAngle);
			continue;
		}
		let run = 0;
		let positionM = bends[i].positionM;
		for (let k = i; k < end; k++) {
			run += Math.abs(bends[k].deltaDeg);
			if (run * 2 >= swept) {
				positionM = bends[k].positionM;
				break;
			}
		}
		cues.push({
			positionM,
			bearingInDeg: bends[i].bearingInDeg,
			bearingOutDeg: bends[end - 1].bearingOutDeg,
			direction: classifyTurn(net),
			distanceFromStartM: positionM,
		});
		i = end;
	}
	return cues;
}

function metres(a: TurnCueWaypoint, b: TurnCueWaypoint): number {
	return haversineMetres(a.lat, a.lng, b.lat, b.lng);
}

/// Whether the line is a recording. A point's distance from the straight way
/// between its neighbours changes smoothly along a real bend and jumps about
/// along a recorded one; only points close together can say which.
function wobbles(pts: LinePoint[]): boolean {
	const off = pts.map((p, i) => {
		if (i === 0 || i === pts.length - 1) return NaN;
		const prev = pts[i - 1];
		const next = pts[i + 1];
		const back = p.cumM - prev.cumM;
		if (back > WOBBLE_MAX_LEG_M || next.cumM - p.cumM > WOBBLE_MAX_LEG_M) return NaN;
		const deg = signedTurn(bearingDeg(prev.wp, next.wp), bearingDeg(prev.wp, p.wp));
		return back * Math.sin((deg * Math.PI) / 180);
	});
	const jumps: number[] = [];
	let closeM = 0;
	for (let i = 1; i < pts.length - 1; i++) {
		const jump = Math.abs(off[i] - (off[i - 1] + off[i + 1]) / 2);
		if (Number.isNaN(jump)) continue;
		jumps.push(jump);
		closeM += pts[i].cumM - pts[i - 1].cumM;
	}
	if (closeM * 2 < pts[pts.length - 1].cumM) return false;
	jumps.sort((a, b) => a - b);
	return jumps[jumps.length >> 1] > WOBBLE_FLOOR_M;
}

function withoutWobble(pts: LinePoint[]): LinePoint[] {
	if (pts.length < 5 || !wobbles(pts)) return pts;
	const totalM = pts[pts.length - 1].cumM;
	const smooth: TurnCueWaypoint[] = [];
	for (let i = 0; i < pts.length; i++) {
		// Shorter towards the ends, which stay where they are.
		const reach = Math.min(SMOOTH_REACH_M, pts[i].cumM, totalM - pts[i].cumM);
		let lo = i;
		let hi = i;
		while (lo > 0 && pts[i].cumM - pts[lo - 1].cumM <= reach) lo--;
		while (hi < pts.length - 1 && pts[hi + 1].cumM - pts[i].cumM <= reach) hi++;
		let lat = 0;
		let lng = 0;
		for (let k = lo; k <= hi; k++) {
			lat += pts[k].wp.lat;
			lng += lonDeltaDeg(pts[i].wp.lng, pts[k].wp.lng);
		}
		const n = hi - lo + 1;
		smooth.push({ lat: lat / n, lng: wrapLonDeg(pts[i].wp.lng + lng / n) });
	}
	const out: LinePoint[] = [];
	let cum = 0;
	let next = 0;
	for (const wp of simplifyTrack(smooth, SIMPLIFY_M)) {
		while (smooth[next] !== wp) next++;
		if (out.length > 0) cum += metres(out[out.length - 1].wp, wp);
		out.push({ wp, cumM: cum, positionM: pts[next].positionM });
		next++;
	}
	return out;
}

/// Whether `bend` is a corner the other way from the turn so far, far enough on
/// to be a second corner: a street crossed at a stagger is a left and then a
/// right, not nothing. Closer together it is a wiggle in the line.
function turnsBack(previous: Bend, bend: Bend, net: number, minAngle: number): boolean {
	return (
		Math.abs(net) >= minAngle &&
		Math.abs(bend.deltaDeg) >= minAngle &&
		Math.abs(bend.deltaDeg) < UTURN_MIN_DEG &&
		net * bend.deltaDeg < 0 &&
		bend.cumM - previous.cumM >= STAGGER_MIN_M
	);
}

/// The bend after the one that undoes a corner opening at `start`, or the next
/// bend when none in the window does.
function wiggleEnd(bends: Bend[], start: number, end: number, minAngle: number): number {
	let net = bends[start].deltaDeg;
	if (Math.abs(net) < minAngle) return start + 1;
	for (let k = start + 1; k < end; k++) {
		net += bends[k].deltaDeg;
		if (Math.abs(net) < minAngle) return k + 1;
	}
	return start + 1;
}

/// Signed turn angle in degrees, (-180, 180]. Positive = right turn
/// (clockwise), negative = left turn — matching compass convention.
export function signedTurn(bearingIn: number, bearingOut: number): number {
	let d = bearingOut - bearingIn;
	while (d > 180) d -= 360;
	while (d <= -180) d += 360;
	return d;
}

export function classifyTurn(delta: number): TurnDirection {
	const a = Math.abs(delta);
	if (a >= UTURN_MIN_DEG) return 'uturn';
	if (delta > 0) return a <= SLIGHT_MAX_DEG ? 'slight_right' : 'right';
	return a <= SLIGHT_MAX_DEG ? 'slight_left' : 'left';
}

export function bearingDeg(a: TurnCueWaypoint, b: TurnCueWaypoint): number {
	const deg = Math.PI / 180;
	const lat1 = a.lat * deg;
	const lat2 = b.lat * deg;
	const dLng = (b.lng - a.lng) * deg;
	const y = Math.sin(dLng) * Math.cos(lat2);
	const x =
		Math.cos(lat1) * Math.sin(lat2) -
		Math.sin(lat1) * Math.cos(lat2) * Math.cos(dLng);
	const brng = Math.atan2(y, x) / deg;
	return (brng + 360) % 360;
}
