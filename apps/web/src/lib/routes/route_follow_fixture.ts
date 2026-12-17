/**
 * Builds `fixtures/route_follow_cases.json`: made-up routes, the runs that
 * follow them, and what `RouteFollower` answers on every fix. The phone
 * recorder, Wear OS and Apple Watch suites replay the same file, so a change to
 * one copy of the model fails the others until it lands there too.
 *
 * `checks` are written from the runner's true position, which the generator
 * knows because it moved them; `route_follow.test.ts` holds the model to them.
 * `answers` are the model's own output and only say that the copies agree.
 */

import { haversineM } from '../geo/haversine';
import {
	RouteFollower,
	RouteLine,
	type LinePoint,
	type RouteProgress,
} from './route_follow';
import { generateTurnCues, type TurnDirection } from './turn_cues';
import { TurnGuide } from './turn_guide';

/** Metres east and north of the origin. */
export type Xy = [number, number];

const ORIGIN = { lat: 10, lng: 20 };
const M_PER_DEG = (6_371_000 * Math.PI) / 180;

export function toPoint([east, north]: Xy): LinePoint {
	return {
		lat: ORIGIN.lat + north / M_PER_DEG,
		lng: ORIGIN.lng + east / (M_PER_DEG * Math.cos((ORIGIN.lat * Math.PI) / 180)),
	};
}

/** What is true of the runner after `ranM` of their path. Distances within `tolM`. */
export interface Check {
	ranM: number;
	joined?: boolean;
	alongM?: number;
	remainingM?: number;
	direction?: RouteProgress['direction'];
	lap?: number;
	complete?: boolean;
	held?: boolean;
	state?: RouteProgress['state'];
	basis?: RouteProgress['basis'];
	lapsDone?: number;
	offRouteM?: number;
	/** The way back: the point of the line to make for, what is left from it, and where it lies from the direction of travel (within 10 degrees). */
	backAlongM?: number;
	backRemainingM?: number;
	backTurnDeg?: number;
	tolM?: number;
}

export interface FollowCase {
	key: string;
	about: string;
	line: Xy[];
	fixes: Xy[];
	/**
	 * Fixes [from, to) the recording counts toward distance but does not trust
	 * for position: each goes to `credit` with its distance from the fix before
	 * it, not to `update`.
	 */
	credit: [number, number][];
	checks: (Check & { fix: number })[];
	/** Per fix: [joined, along, remaining, off route, direction, lap, complete, held]. */
	answers: Answer[];
	/** Per fix: [state, basis, laps done, heading, way back along, way back remaining, way back bearing, way back turn]. */
	more: More[];
	/** The turns of the line, [position, direction], in the order it was drawn. */
	turns: [number, TurnDirection][];
	/** [fix, direction, then, returning, distance, lap] wherever the next turn changes; a null direction is none. */
	next: NextTurn[];
}

export type NextTurn = [
	number,
	TurnDirection | null,
	TurnDirection | null,
	0 | 1,
	number | null,
	number | null,
];

export type Answer = [0 | 1, number | null, number | null, number, 'f' | 'r' | '?', number, 0 | 1, 0 | 1];

/** State is a(pproaching), f(ollowing), o(ff route) or c(omplete); basis m(atched), e(stimated) or h(eld). */
export type More = [
	'a' | 'f' | 'o' | 'c',
	'm' | 'e' | 'h',
	number,
	number | null,
	number | null,
	number | null,
	number | null,
	number | null,
];

/** A repeatable spread of noise, so the file does not change between runs. */
function noise(seed: number): () => number {
	let s = seed;
	const uniform = () => {
		s = (Math.imul(s, 1_103_515_245) + 12_345) & 0x7fffffff;
		return (s + 1) / 0x80000001;
	};
	return () => Math.sqrt(-2 * Math.log(uniform())) * Math.cos(2 * Math.PI * uniform());
}

const round1 = (v: number) => Math.round(v * 10) / 10 + 0;

interface Walk {
	fixes: Xy[];
	ran: number[];
}

/** One fix every `stepM` along `path`, with `jitterM` of noise and none between the `gaps`. */
export function walk(
	path: Xy[],
	opts: { stepM?: number; jitterM?: number; gaps?: [number, number][]; seed?: number } = {},
): Walk {
	const { stepM = 10, jitterM = 0, gaps = [], seed = 7 } = opts;
	const next = noise(seed);
	const fixes: Xy[] = [];
	const ran: number[] = [];
	let total = 0;
	let due = 0;
	for (let i = 1; i < path.length; i++) {
		const [ax, ay] = path[i - 1];
		const [bx, by] = path[i];
		const len = Math.hypot(bx - ax, by - ay);
		while (due <= total + len + 1e-9) {
			const t = len > 0 ? (due - total) / len : 0;
			if (!gaps.some(([from, to]) => due > from && due < to)) {
				fixes.push([
					round1(ax + (bx - ax) * t + jitterM * next()),
					round1(ay + (by - ay) * t + jitterM * next()),
				]);
				ran.push(due);
			}
			due += stepM;
		}
		total += len;
	}
	return { fixes, ran };
}

export const reversed = (line: Xy[]): Xy[] => [...line].reverse();

/** A line re-sampled every `stepM` with `jitterM` of noise: a recorded run saved as a route. */
export function recorded(line: Xy[], stepM: number, jitterM: number, seed: number): Xy[] {
	return walk(line, { stepM, jitterM, seed }).fixes;
}

/** 5 km square, anticlockwise: east, north, west, south back to the start. */
export const SQUARE: Xy[] = [[0, 0], [1250, 0], [1250, 1250], [0, 1250], [0, 0]];
/** 2.5 km out and the same way back. */
const OUT_AND_BACK: Xy[] = [[0, 0], [2500, 0], [0, 0]];
/** 2.5 km out and back past the start to finish 200 m beyond it. */
export const OUT_AND_BEYOND: Xy[] = [[0, 0], [2500, 0], [-200, 0]];
export const POINT_TO_POINT: Xy[] = [[0, 0], [1000, 0], [1000, 1000], [2000, 1000]];
/** Where `start_away` sets off: 70 m from the loop's first leg and 10 m from its last. */
export const START_AWAY: Xy = [10, 70];
/** A 3 km loop with a 1 km spur run out and back from its far side. */
export const SPUR: Xy[] = [[0, 0], [1000, 0], [1000, 500], [2000, 500], [1000, 500], [0, 500], [0, 0]];
/** Left, left, right, 17 m and 14 m apart, then a doubled-back kilometre each way and home. */
export const TIGHT_TURNS: Xy[] = [
	[0, 0], [900, 0], [900, 17], [886, 17], [886, 1000], [1886, 1000], [886, 1000], [0, 1000], [0, 0],
];

/** Left, then right 60 m on. */
export const STAGGER: Xy[] = [[0, 0], [500, 0], [500, 60], [900, 60]];
/** `STAGGER` run with fixes up to 38 m out from 40 m before the first corner to the second. */
export const STAGGER_DRIFT: Xy[] = [
	[0, 0], [400, 0], [440, -27], [527, -27], [527, 33], [560, 60], [900, 60],
];

interface Spec {
	key: string;
	about: string;
	line: Xy[];
	run: Walk;
	/** Stretches of the run, by distance run, where the fixes are too weak to place the runner. */
	weak?: [number, number][];
	checks: Check[];
}

function specs(): Spec[] {
	const join = (...parts: Xy[][]): Xy[] => parts.flat();
	return [
		{
			key: 'loop',
			about: 'a closed loop from its start',
			line: SQUARE,
			run: walk(SQUARE),
			checks: [
				{ ranM: 0, joined: true, alongM: 0, remainingM: 5000, direction: 'unknown', lap: 1 },
				{ ranM: 100, alongM: 100, remainingM: 4900, direction: 'forward' },
				{ ranM: 2500, alongM: 2500, remainingM: 2500, complete: false },
				{ ranM: 4950, alongM: 4950, remainingM: 50, complete: false },
				{ ranM: 5000, remainingM: 0, complete: true, held: false },
			],
		},
		{
			key: 'two_laps',
			about: 'the same loop twice round',
			line: SQUARE,
			run: walk(join(SQUARE, SQUARE.slice(1))),
			checks: [
				{ ranM: 4000, alongM: 4000, remainingM: 1000, lap: 1 },
				{ ranM: 5050, lap: 1, complete: true, remainingM: 0 },
				{ ranM: 5200, lap: 2, complete: false, alongM: 200, remainingM: 4800 },
				{ ranM: 7500, lap: 2, alongM: 2500, remainingM: 2500 },
				{ ranM: 10000, lap: 2, complete: true },
			],
		},
		{
			key: 'start_away',
			about: 'starts 70 m from the first leg and 10 m from the last',
			line: SQUARE,
			run: walk([START_AWAY, [10, 0], [1250, 0], [1250, 1250], [0, 1250], [0, 0]]),
			checks: [
				{ ranM: 0, joined: true, alongM: 0, remainingM: 5070 },
				{ ranM: 270, alongM: 210, remainingM: 4790, direction: 'forward', lap: 1 },
				{ ranM: 1270, alongM: 1210, remainingM: 3790 },
				{ ranM: 5060, complete: true },
			],
		},
		{
			key: 'start_off_route',
			about: 'walks 300 m to the start, crossing the middle of the route square on',
			line: [[0, 0], [1000, 0], [1000, 600], [-100, 600], [-100, 200], [-900, 200]],
			run: walk([[500, 900], [500, 100], [0, 0], [1000, 0], [1000, 300]]),
			checks: [
				{ ranM: 0, joined: false, state: 'approaching', offRouteM: 300 },
				{ ranM: 100, joined: false, offRouteM: 200, backAlongM: 2100, backTurnDeg: 0 },
				{ ranM: 300, joined: false },
				{ ranM: 600, joined: false, state: 'approaching' },
				{ ranM: 1400, joined: true, alongM: 90, remainingM: 3810, direction: 'forward', tolM: 15 },
			],
		},
		{
			key: 'start_mid_route',
			about: 'joins the loop 2 km round and carries on past its start',
			line: SQUARE,
			run: walk([[1250, 750], [1250, 1250], [0, 1250], [0, 0], [1250, 0], [1250, 750]]),
			checks: [
				{ ranM: 0, joined: true, alongM: 2000, remainingM: 3000 },
				{ ranM: 1000, alongM: 3000, remainingM: 2000, direction: 'forward' },
				{ ranM: 3000, complete: true },
				{ ranM: 3500, alongM: 500, remainingM: 4500, lap: 2 },
			],
		},
		{
			key: 'loop_reversed',
			about: 'the loop run the other way round',
			line: SQUARE,
			run: walk(reversed(SQUARE)),
			checks: [
				{ ranM: 100, alongM: 4900, remainingM: 4900, direction: 'reverse' },
				{ ranM: 1300, alongM: 3700, remainingM: 3700, direction: 'reverse' },
				{ ranM: 4900, alongM: 100, remainingM: 100, complete: false },
				{ ranM: 5000, complete: true, remainingM: 0 },
			],
		},
		{
			key: 'out_and_back',
			about: 'out, round the far end, and home',
			line: OUT_AND_BACK,
			run: walk(OUT_AND_BACK),
			checks: [
				{ ranM: 1000, alongM: 1000, remainingM: 4000, direction: 'forward' },
				{ ranM: 2600, alongM: 2600, remainingM: 2400, direction: 'forward' },
				{ ranM: 4000, alongM: 4000, remainingM: 1000 },
				{ ranM: 5000, complete: true },
			],
		},
		{
			key: 'turned_early',
			about: 'an out-and-back turned round 700 m short',
			line: OUT_AND_BACK,
			run: walk([[0, 0], [1800, 0], [0, 0]]),
			checks: [
				{ ranM: 1700, alongM: 1700, remainingM: 3300 },
				{ ranM: 1900, alongM: 3300, remainingM: 1700, direction: 'forward' },
				{ ranM: 3000, alongM: 4400, remainingM: 600 },
				{ ranM: 3600, complete: true },
			],
		},
		{
			key: 'spur_reversed',
			about: 'a loop with a doubled-back spur, run the other way round',
			line: SPUR,
			run: walk(reversed(SPUR)),
			checks: [
				{ ranM: 100, alongM: 4900, remainingM: 4900, direction: 'reverse' },
				{ ranM: 2000, alongM: 3000, remainingM: 3000, direction: 'reverse' },
				{ ranM: 3000, alongM: 2000, remainingM: 2000, direction: 'reverse' },
				{ ranM: 4500, alongM: 500, remainingM: 500, direction: 'reverse' },
				{ ranM: 5000, complete: true },
			],
		},
		{
			key: 'turned_back',
			about: 'turns round 1.5 km into the loop and goes home the way they came',
			line: SQUARE,
			run: walk([[0, 0], [1250, 0], [1250, 250], [1250, 0], [0, 0]]),
			checks: [
				{ ranM: 1400, alongM: 1400, remainingM: 3600, direction: 'forward' },
				{ ranM: 1600, alongM: 1400, remainingM: 1400, direction: 'reverse' },
				{ ranM: 2800, alongM: 200, remainingM: 200, direction: 'reverse' },
				{ ranM: 3000, complete: false },
			],
		},
		{
			key: 'missed_turn',
			about: 'runs 200 m past a turn, comes back and takes it',
			line: POINT_TO_POINT,
			run: walk([[0, 0], [1200, 0], [1000, 0], [1000, 1000], [2000, 1000]]),
			checks: [
				{ ranM: 900, alongM: 900, remainingM: 2100 },
				{ ranM: 1150, alongM: 1000, remainingM: 2000, held: true, state: 'off_route', basis: 'held', offRouteM: 150, backAlongM: 1000, backRemainingM: 2000, backTurnDeg: 180 },
				{ ranM: 1300, alongM: 1000, remainingM: 2000, held: true, state: 'off_route', offRouteM: 100, backAlongM: 1000, backRemainingM: 2000, backTurnDeg: 0 },
				{ ranM: 1390, state: 'following', offRouteM: 10 },
				{ ranM: 1500, alongM: 1100, remainingM: 1900, held: false, direction: 'forward', state: 'following', basis: 'matched' },
				{ ranM: 3400, complete: true, state: 'complete', lapsDone: 1 },
			],
		},
		{
			key: 'rejoin_ahead',
			about: 'cuts a corner of the loop and rejoins further on',
			line: SQUARE,
			run: walk([[0, 0], [800, 0], [800, 600], [1250, 600], [1250, 1250], [0, 1250]]),
			checks: [
				{ ranM: 1200, alongM: 800, remainingM: 4200, held: true, tolM: 40 },
				{ ranM: 1200, state: 'off_route', offRouteM: 400, backAlongM: 800, backRemainingM: 4200, backTurnDeg: 180 },
				{ ranM: 1500, state: 'off_route', offRouteM: 350, backAlongM: 1850, backRemainingM: 3150, backTurnDeg: 0 },
				{ ranM: 1920, alongM: 1920, remainingM: 3080, held: false, direction: 'forward', state: 'following' },
			],
		},
		{
			key: 'rejoin_behind',
			about: 'leaves the loop and comes back to a stretch already run',
			line: SQUARE,
			run: walk([[0, 0], [1100, 0], [1100, -300], [500, -300], [500, 0], [1250, 0], [1250, 500]]),
			checks: [
				{ ranM: 1800, alongM: 1100, held: true, tolM: 40 },
				{ ranM: 1800, state: 'off_route', offRouteM: 300, backAlongM: 700, backRemainingM: 4300, backTurnDeg: 90 },
				{ ranM: 2400, alongM: 600, remainingM: 4400, held: false, direction: 'forward' },
				{ ranM: 3300, alongM: 1500, remainingM: 3500 },
			],
		},
		{
			key: 'close_turns',
			about: 'left, left, right 17 m and 14 m apart, then a doubled-back kilometre',
			line: TIGHT_TURNS,
			run: walk(TIGHT_TURNS, { stepM: 5, jitterM: 2 }),
			checks: [
				{ ranM: 860, alongM: 860, remainingM: 4940 },
				{ ranM: 950, alongM: 950, remainingM: 4850, direction: 'forward' },
				{ ranM: 2800, alongM: 2800, remainingM: 3000, direction: 'forward' },
				{ ranM: 5000, alongM: 5000, remainingM: 800 },
			],
		},
		{
			key: 'out_and_back_reversed',
			about: 'an out-and-back that finishes 200 m past its start, run from the finish',
			line: OUT_AND_BEYOND,
			run: walk(reversed(OUT_AND_BEYOND)),
			checks: [
				{ ranM: 0, joined: true, alongM: 5200, remainingM: 5200 },
				{ ranM: 100, alongM: 5100, remainingM: 5100, direction: 'reverse' },
				{ ranM: 2600, alongM: 2600, remainingM: 2600, direction: 'reverse' },
				{ ranM: 3000, alongM: 2200, remainingM: 2200, direction: 'reverse' },
				{ ranM: 5100, alongM: 100, remainingM: 100, complete: false },
				{ ranM: 5200, complete: true, lapsDone: 1 },
			],
		},
		{
			key: 'past_the_end',
			about: 'finishes the route and runs 400 m on',
			line: POINT_TO_POINT,
			run: walk([...POINT_TO_POINT, [2400, 1000]]),
			checks: [
				{ ranM: 2900, state: 'following', remainingM: 100, lapsDone: 0 },
				{ ranM: 3000, state: 'complete', remainingM: 0, lapsDone: 1 },
				{ ranM: 3100, state: 'complete', remainingM: 0, lapsDone: 1, lap: 1, offRouteM: 100 },
				{ ranM: 3400, state: 'complete', remainingM: 0, lapsDone: 1, lap: 1, offRouteM: 400 },
			],
		},
		{
			key: 'home_after_the_loop',
			about: 'finishes the loop and leaves it for home',
			line: SQUARE,
			run: walk([...SQUARE, [-300, 0], [-300, 300]]),
			checks: [
				{ ranM: 5000, state: 'complete', lapsDone: 1 },
				{ ranM: 5200, state: 'complete', lapsDone: 1, lap: 1, remainingM: 0, offRouteM: 200 },
				{ ranM: 5600, state: 'complete', lapsDone: 1, lap: 1, remainingM: 0 },
			],
		},
		{
			key: 'weak_gps',
			about: 'weak fixes for 400 m of a straight and for 300 m round a corner',
			line: SQUARE,
			run: walk(SQUARE),
			weak: [[600, 1000], [1100, 1400]],
			checks: [
				{ ranM: 590, alongM: 590, remainingM: 4410, basis: 'matched' },
				{ ranM: 800, alongM: 800, remainingM: 4200, basis: 'estimated', state: 'following' },
				{ ranM: 990, alongM: 990, remainingM: 4010, basis: 'estimated' },
				{ ranM: 1000, alongM: 1000, remainingM: 4000, basis: 'matched' },
				{ ranM: 1390, alongM: 1390, remainingM: 3610, basis: 'estimated' },
				{ ranM: 1400, alongM: 1400, remainingM: 3600, basis: 'matched', direction: 'forward' },
				{ ranM: 5000, complete: true },
			],
		},
		{
			key: 'weak_gps_at_the_start',
			about: 'weak fixes from the first steps, before the direction of travel is known',
			line: SQUARE,
			run: walk(SQUARE),
			weak: [[5, 300]],
			checks: [
				{ ranM: 0, joined: true, remainingM: 5000, basis: 'matched' },
				{ ranM: 200, alongM: 0, remainingM: 5000, basis: 'held', state: 'following' },
				{ ranM: 300, alongM: 300, remainingM: 4700, basis: 'matched' },
				{ ranM: 400, alongM: 400, remainingM: 4600, direction: 'forward' },
			],
		},
		{
			key: 'noisy_straight',
			about: 'a straight recording, 4 m apart with 2 m of noise, run with 4 m of noise: no turns',
			line: recorded([[0, 0], [1500, 0]], 4, 2, 23),
			run: walk([[0, 0], [1500, 0]], { jitterM: 4, seed: 3 }),
			checks: [
				{ ranM: 100, joined: true, direction: 'forward', state: 'following' },
				{ ranM: 1500, complete: true },
			],
		},
		{
			key: 'noisy_line',
			about: 'a route that is itself a recording, 4 m apart with 2 m of noise, run with 4 m of noise',
			line: recorded([[0, 0], [800, 0], [800, 400]], 4, 2, 11),
			run: walk([[0, 0], [800, 0], [800, 400]], { jitterM: 4 }),
			checks: [
				{ ranM: 100, joined: true, direction: 'forward', held: false },
				{ ranM: 1200, complete: true },
			],
		},
		{
			key: 'drift_at_corners',
			about: 'takes both corners of a stagger with fixes 27 to 38 m off the line, never off the route',
			line: STAGGER,
			run: walk(STAGGER_DRIFT, { stepM: 5 }),
			checks: [
				{ ranM: 470, joined: true, state: 'following', held: false, offRouteM: 27, tolM: 1 },
				{ ranM: 530, state: 'following', held: false },
				{ ranM: 590, state: 'following', held: false },
				{ ranM: 900, state: 'following', direction: 'forward' },
			],
		},
		{
			key: 'gap_in_fixes',
			about: 'no fixes for 600 m round the far end of an out-and-back, then for 400 m of the way home',
			line: OUT_AND_BACK,
			run: walk(OUT_AND_BACK, { gaps: [[2300, 2900], [3500, 3900]] }),
			checks: [
				{ ranM: 2300, alongM: 2300, remainingM: 2700 },
				{ ranM: 3000, alongM: 3000, remainingM: 2000, direction: 'forward' },
				{ ranM: 3950, alongM: 3950, remainingM: 1050 },
				{ ranM: 5000, complete: true },
			],
		},
	];
}

const metres = (v: number | null) => (v === null ? null : round1(v));

function moreOf(p: RouteProgress): More {
	return [
		({ approaching: 'a', following: 'f', off_route: 'o', complete: 'c' } as const)[p.state],
		({ matched: 'm', estimated: 'e', held: 'h' } as const)[p.basis],
		p.lapsDone,
		metres(p.headingDeg),
		metres(p.back?.alongM ?? null),
		metres(p.back?.remainingM ?? null),
		metres(p.back?.bearingDeg ?? null),
		metres(p.back?.turnDeg ?? null),
	];
}

function answerOf(p: RouteProgress): Answer {
	const bit = (v: boolean) => (v ? 1 : 0);
	return [
		bit(p.joined),
		metres(p.alongM),
		metres(p.remainingM),
		round1(p.offRouteM),
		p.direction === 'forward' ? 'f' : p.direction === 'reverse' ? 'r' : '?',
		p.lap,
		bit(p.complete),
		bit(p.held),
	];
}

export function buildCases(): FollowCase[] {
	return specs().map(({ key, about, line, run, weak = [], checks }) => {
		const points = line.map(toPoint);
		const route = RouteLine.of(points)!;
		const follower = new RouteFollower(route);
		const turns = generateTurnCues(points);
		const guide = new TurnGuide(route, turns);
		const answers: Answer[] = [];
		const more: More[] = [];
		const next: NextTurn[] = [];
		const isWeak = run.ran.map((r) => weak.some(([from, to]) => r >= from && r < to));
		const credit: [number, number][] = [];
		isWeak.forEach((w, i) => {
			if (!w) return;
			if (isWeak[i - 1]) credit[credit.length - 1][1] = i + 1;
			else credit.push([i, i + 1]);
		});
		let last = '';
		let lastTrusted = 0;
		run.fixes.forEach((f, i) => {
			const at = toPoint(f);
			const progress = isWeak[i]
				? follower.credit(haversineM(toPoint(run.fixes[i - 1]), at))!
				: follower.update(at)!;
			answers.push(answerOf(progress));
			more.push(moreOf(progress));
			const turn = guide.update(progress, isWeak[i] ? toPoint(run.fixes[lastTrusted]) : at);
			if (!isWeak[i]) lastTrusted = i;
			const now = JSON.stringify(
				turn && [turn.positionM, turn.direction, turn.then, turn.returning, turn.lap],
			);
			if (now === last) return;
			last = now;
			next.push(
				turn === null
					? [i, null, null, 0, null, null]
					: [i, turn.direction, turn.then, turn.returning ? 1 : 0, round1(turn.distanceM), turn.lap],
			);
		});
		return {
			key,
			about,
			line,
			fixes: run.fixes,
			credit,
			checks: checks.map((c) => {
				const fix = run.ran.findIndex((r) => r >= c.ranM - 1e-6);
				if (fix < 0) throw new Error(`${key}: no fix at ${c.ranM} m`);
				return { fix, ...c };
			}),
			answers,
			more,
			turns: turns.map((t) => [round1(t.positionM), t.direction]),
			next,
		};
	});
}

/** The committed file, byte for byte: one row per line, so a diff reads. */
export function fixtureText(): string {
	const rows = (v: unknown[]) => `[\n${v.map((r) => `\t\t\t${JSON.stringify(r)}`).join(',\n')}\n\t\t]`;
	const chunk = <T>(v: T[], n: number): T[][] =>
		Array.from({ length: Math.ceil(v.length / n) }, (_, i) => v.slice(i * n, (i + 1) * n));
	const dense = (v: unknown[]) =>
		`[\n${chunk(v, 12)
			.map((c) => `\t\t\t${JSON.stringify(c).slice(1, -1)}`)
			.join(',\n')}\n\t\t]`;
	const cases = buildCases().map(
		(c) =>
			`\t{\n\t\t"key": ${JSON.stringify(c.key)},\n\t\t"about": ${JSON.stringify(c.about)},\n` +
			`\t\t"line": ${dense(c.line)},\n\t\t"fixes": ${dense(c.fixes)},\n` +
			`\t\t"credit": ${JSON.stringify(c.credit)},\n` +
			`\t\t"checks": ${rows(c.checks)},\n\t\t"answers": ${dense(c.answers)},\n` +
			`\t\t"more": ${dense(c.more)},\n` +
			`\t\t"turns": ${dense(c.turns)},\n\t\t"next": ${dense(c.next)}\n\t}`,
	);
	const [originKey, casesKey] = Object.keys({ origin: ORIGIN, cases });
	return `{\n"${originKey}": ${JSON.stringify(ORIGIN)},\n"${casesKey}": [\n${cases.join(',\n')}\n]\n}\n`;
}
