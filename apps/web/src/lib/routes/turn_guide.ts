/**
 * The next turn for a runner following a route: how far, which way as they
 * will meet it, and the one after it when it is close. TS twin of
 * `apps/mobile_android/lib/turn_guide.dart`.
 *
 * `turn_cues` reads the turns off the line once, in the order it was drawn;
 * this reads them for the runner on it, who may be running it the other way
 * round, on a second lap, or on the way back to a turn they missed. The spoken
 * cue and anything drawn on screen both read it, so they cannot disagree.
 */

import { haversineM } from '../geo/haversine';
import type { LinePoint, RouteLine, RouteProgress } from './route_follow';
import {
	DEFAULT_MIN_TURN_ANGLE_DEG,
	bearingDeg,
	classifyTurn,
	signedTurn,
	type TurnCue,
	type TurnDirection,
} from './turn_cues';

export interface UpcomingTurn {
	/** The turn's place on the line, which identifies it. */
	positionM: number;
	direction: TurnDirection;
	distanceM: number;
	/** The turn after it, when the two come as one instruction. */
	then: TurnDirection | null;
	/** How far past this turn that one is. Null with `then`. */
	thenDistanceM: number | null;
	/** Missed, and the runner is coming back to it. */
	returning: boolean;
	/** The lap of the route the turn belongs to: with `positionM`, what a cue already given is remembered by. */
	lap: number;
}

/** Turns this close are one instruction: "turn left, then right". */
export const TURN_PAIR_M = 30;
/** At the turn. Also the only turn worth naming just past a finish. */
export const AT_TURN_M = 25;
/** A turn is behind the runner once they are this far beyond it, so a fix that lands on the corner reads the same in every copy. */
const PASSED_M = 0.5;
/**
 * Off the route with a turn this near: the runner did not take it. Off is the
 * route model's word, never a distance of this file's own: a fix 25 to 40 m out
 * is poor GPS beside a corner that is being taken.
 */
const MISSED_BESIDE_M = 40;
/** This far back towards a missed turn is a runner returning to it. */
const RETURNING_M = 15;
/** On the route and this far along it from the turn: it is no longer missed. */
const CLEAR_OF_TURN_M = 15;
/** Too close to a missed turn for the way to it to be a heading. */
const HEADING_MIN_M = 15;

interface Missed {
	index: number;
	farthestM: number;
	direction: TurnDirection;
	returning: boolean;
}

export class TurnGuide {
	private missed: Missed | null = null;
	private latest: UpcomingTurn | null = null;

	constructor(
		private readonly line: RouteLine,
		private readonly cues: readonly TurnCue[],
	) {}

	get next(): UpcomingTurn | null {
		return this.latest;
	}

	reset(): void {
		this.missed = null;
		this.latest = null;
	}

	/**
	 * How far `turn` is now. A cue that waits its turn to be spoken asks this
	 * when it is, so the distance it says is the one that is true then. Null once
	 * it is no longer the turn ahead: passed, taken, or left behind off the route.
	 */
	distanceTo(turn: UpcomingTurn): number | null {
		const now = this.latest;
		const same =
			now !== null &&
			now.positionM === turn.positionM &&
			now.lap === turn.lap &&
			now.returning === turn.returning;
		return same ? now.distanceM : null;
	}

	/** Feed every progress the follower gives, with the fix it was made from. */
	update(progress: RouteProgress, at: LinePoint): UpcomingTurn | null {
		this.latest = this.read(progress, at);
		return this.latest;
	}

	private read(progress: RouteProgress, at: LinePoint): UpcomingTurn | null {
		const { alongM } = progress;
		if (!progress.joined || alongM === null || (progress.complete && !this.line.closed)) {
			this.missed = null;
			return null;
		}
		const sense = progress.direction === 'reverse' ? -1 : 1;
		this.noteMissed(progress, alongM, sense, at);
		if (this.missed !== null) return this.returningTo(this.missed, sense, at, progress);
		if (progress.held) return null;
		const index = this.firstAhead(alongM, sense);
		if (index === null) return null;
		const distanceM = Math.max(0, (this.cues[index].positionM - alongM) * sense);
		if (progress.complete && distanceM > AT_TURN_M) return null;
		const then = this.after(index, sense);
		return {
			positionM: this.cues[index].positionM,
			direction: asMet(this.cues[index].direction, sense),
			distanceM,
			then: then?.direction ?? null,
			thenDistanceM: then?.gapM ?? null,
			returning: false,
			lap: this.lapOf(index, sense, progress),
		};
	}

	/** Past the finish of a closed line the turns of its first half are the next lap's. */
	private lapOf(index: number, sense: number, progress: RouteProgress): number {
		if (!progress.complete) return progress.lap;
		const { positionM } = this.cues[index];
		const fromStartM = sense > 0 ? positionM : this.line.totalM - positionM;
		return fromStartM < this.line.totalM / 2 ? progress.lap + 1 : progress.lap;
	}

	private firstAhead(alongM: number, sense: number): number | null {
		if (sense > 0) {
			const i = this.cues.findIndex((c) => c.positionM > alongM - PASSED_M);
			return i < 0 ? null : i;
		}
		for (let i = this.cues.length - 1; i >= 0; i--) {
			if (this.cues[i].positionM < alongM + PASSED_M) return i;
		}
		return null;
	}

	private after(index: number, sense: number): { direction: TurnDirection; gapM: number } | null {
		const cue = this.cues[index + sense];
		if (!cue) return null;
		const gapM = (cue.positionM - this.cues[index].positionM) * sense;
		return gapM <= TURN_PAIR_M ? { direction: asMet(cue.direction, sense), gapM } : null;
	}

	private noteMissed(
		progress: RouteProgress,
		alongM: number,
		sense: number,
		at: LinePoint,
	): void {
		const missed = this.missed;
		if (missed === null) {
			if (progress.state !== 'off_route') return;
			let index = -1;
			let beside = MISSED_BESIDE_M;
			this.cues.forEach((c, i) => {
				const d = Math.abs(c.positionM - alongM);
				if (d <= beside) {
					beside = d;
					index = i;
				}
			});
			if (index < 0) return;
			this.missed = { index, farthestM: 0, direction: 'straight', returning: false };
		} else {
			const past = (alongM - this.cues[missed.index].positionM) * sense;
			const onRoute = progress.state !== 'off_route' && Math.abs(past) > CLEAR_OF_TURN_M;
			if (onRoute || Math.abs(past) > 2 * MISSED_BESIDE_M) {
				this.missed = null;
				return;
			}
		}
		const now = this.missed!;
		const cue = this.cues[now.index];
		const corner = this.line.pointAt(cue.positionM);
		const awayM = haversineM(at, corner);
		now.farthestM = Math.max(now.farthestM, awayM);
		now.returning = now.farthestM - awayM >= RETURNING_M;
		if (awayM >= HEADING_MIN_M) {
			const out = sense > 0 ? cue.bearingOutDeg : cue.bearingInDeg + 180;
			const delta = signedTurn(bearingDeg(at, corner), out);
			now.direction =
				Math.abs(delta) < DEFAULT_MIN_TURN_ANGLE_DEG ? 'straight' : classifyTurn(delta);
		}
	}

	/** The side is worked out from where they are coming: it is seldom the one they missed. */
	private returningTo(
		missed: Missed,
		sense: number,
		at: LinePoint,
		progress: RouteProgress,
	): UpcomingTurn | null {
		if (!missed.returning || missed.direction === 'straight') return null;
		const { positionM } = this.cues[missed.index];
		const then = this.after(missed.index, sense);
		return {
			positionM,
			direction: missed.direction,
			distanceM: haversineM(at, this.line.pointAt(positionM)),
			then: then?.direction ?? null,
			thenDistanceM: then?.gapM ?? null,
			returning: true,
			lap: progress.lap,
		};
	}
}

/** A turn drawn left is a right for a runner coming the other way. */
function asMet(direction: TurnDirection, sense: number): TurnDirection {
	if (sense > 0) return direction;
	switch (direction) {
		case 'left':
			return 'right';
		case 'right':
			return 'left';
		case 'slight_left':
			return 'slight_right';
		case 'slight_right':
			return 'slight_left';
		default:
			return direction;
	}
}
